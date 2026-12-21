import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/extensions/context_x.dart';
import 'package:ethnocount/core/icons/app_icons.dart';
import 'package:ethnocount/core/theme/semantic_colors.dart';
import 'package:ethnocount/domain/entities/user.dart';
import 'package:ethnocount/presentation/auth/bloc/auth_bloc.dart';
import 'package:ethnocount/presentation/common/widgets/ethno_logo.dart'
    show BrandWordmark;
import 'package:ethnocount/presentation/common/widgets/offline_banner.dart';
import 'package:ethnocount/presentation/dashboard/bloc/dashboard_bloc.dart';

/// Переход к пункту навигации по горячей клавише Ctrl+1..9, Ctrl+0.
/// [index] — позиция в [ShellNavigation.items] (тот же порядок, что в
/// сайдбаре, и уже отфильтрованный правами пользователя).
class NavigationIntent extends Intent {
  final int index;
  const NavigationIntent(this.index);
}

// ═══════════════════════════════════════════════════════════════════════════
// Модель навигации (одна для всех размеров окна)
// ═══════════════════════════════════════════════════════════════════════════

/// Группа разделов. Порядок enum = порядок в сайдбаре.
enum ShellNavGroup {
  operations('Операции'),
  clientsPartners('Клиенты и партнёры'),
  cashReports('Касса и отчёты'),
  management('Управление'),

  /// Уведомления и настройки — в конце списка, без заголовка группы.
  system(null);

  const ShellNavGroup(this.title);

  /// Заголовок группы в сайдбаре и в листе «Ещё»; `null` — без заголовка.
  final String? title;
}

/// Пункт навигации оболочки.
@immutable
class ShellNavItem {
  const ShellNavItem({
    required this.route,
    required this.icon,
    required this.label,
    required this.group,
    String? shortLabel,
  }) : shortLabel = shortLabel ?? label;

  /// Маршрут go_router (верхний уровень ShellRoute).
  final String route;
  final IconData icon;

  /// Полная подпись (сайдбар, лист «Ещё», тултипы).
  final String label;

  /// Короткая подпись для узких мест: NavigationRail 80 и нижний бар.
  final String shortLabel;
  final ShellNavGroup group;

  /// Принадлежит ли [path] этому разделу (`/transfers/accepted` → Переводы).
  bool matches(String path) {
    if (route == '/') return path == '/';
    return path == route || path.startsWith('$route/');
  }

  @override
  String toString() => 'ShellNavItem($route)';
}

/// Денежная операция для кнопки «+ Операция» / центрального «+».
@immutable
class ShellOperation {
  const ShellOperation({
    required this.route,
    required this.icon,
    required this.label,
    required this.description,
  });

  final String route;
  final IconData icon;
  final String label;
  final String description;
}

/// Разбиение пунктов на видимые в баре/рельсе и уходящие в «Ещё».
/// Пересечения нет, объединение = все пункты [ShellNavigation.items].
@immutable
class ShellNavSplit {
  const ShellNavSplit({required this.primary, required this.overflow});

  final List<ShellNavItem> primary;
  final List<ShellNavItem> overflow;
}

/// Навигация оболочки для конкретного пользователя.
///
/// Пункты фильтруются теми же правами, что и redirect в `app_router.dart`
/// (иначе пункт «молча» возвращал бы на `/`). Все режимы оболочки (нижний
/// бар, рельс, сайдбар) и горячие клавиши строятся из одного [items].
@immutable
class ShellNavigation {
  const ShellNavigation._({required this.items, required this.operations});

  /// Пункты в каноническом порядке (по группам [ShellNavGroup]).
  final List<ShellNavItem> items;

  /// Доступные пользователю денежные операции (может быть пусто).
  final List<ShellOperation> operations;

  /// Сколько пунктов помещается в NavigationRail до кнопки «Ещё».
  static const int railMaxItems = 7;

  /// Приоритет пунктов для нижнего бара compact (как раньше: Обзор,
  /// Переводы, Журнал; если чего-то нет по правам — следующие).
  static const List<String> compactPreferred = [
    '/',
    '/transfers',
    '/ledger',
    '/clients',
    '/counterparties',
    '/approvals',
  ];

  /// Приоритет пунктов для NavigationRail (medium/expanded).
  static const List<String> railPreferred = [
    '/',
    '/transfers',
    '/clients',
    '/counterparties',
    '/ledger',
    '/approvals',
    '/exchange-rates',
  ];

  /// Маршруты операций (ведут внутрь `/transfers/*`, но в нижнем баре
  /// подсвечивается центральный «+», а не «Переводы»).
  static const String newTransferRoute = '/transfers/new';
  static const String branchTopUpRoute = '/transfers/topup';

  factory ShellNavigation.forUser(AppUser? user) {
    final isCreator = user?.role.isCreator ?? false;
    final isDirector = user?.role.isDirector ?? false;
    final perms = user?.permissions ?? AccountantPermissions.all;
    final canManageUsers = user?.role.canManageUsers ?? false;
    // user.canBankImport/canBranchTopUp уже учитывают роль (creator).
    final canBankImport = user?.canBankImport ?? perms.canBankImport;
    final canBranchTopUp = user?.canBranchTopUp ?? perms.canBranchTopUp;
    final canTransfers = isCreator || perms.canTransfers;

    bool allowed(String route) => switch (route) {
      '/' => true,
      '/transfers' => canTransfers,
      '/ledger' => isCreator || perms.canLedger,
      '/clients' => isCreator || perms.canClients,
      // «Партнёры» видит и бухгалтер: справочник общий, данные режет RLS.
      '/counterparties' => true,
      '/purchases' => isCreator || perms.canPurchases,
      '/analytics' => isCreator || perms.canAnalytics,
      '/exchange-rates' => isCreator || perms.canExchangeRates,
      '/reports' => isCreator || perms.canReports,
      // Сверка — только creator/director.
      '/reconciliation' => isCreator || isDirector,
      '/bank-import' => canBankImport,
      '/branches' => isCreator || perms.canBranchesView,
      '/users' => canManageUsers,
      // Согласования: creator/director одобряют, бухгалтер видит свои
      // заявки (скоуп через RLS) — пункт виден всем.
      '/approvals' => true,
      '/notifications' => true,
      '/settings' => true,
      _ => false,
    };

    final items = [
      for (final item in _catalog)
        if (allowed(item.route)) item,
    ];

    final operations = <ShellOperation>[
      if (canTransfers)
        const ShellOperation(
          route: newTransferRoute,
          icon: AppIcons.send,
          label: 'Новый перевод',
          description: 'Перевод между филиалами',
        ),
      if (canBranchTopUp)
        const ShellOperation(
          route: branchTopUpRoute,
          icon: AppIcons.add_business,
          label: 'Пополнение кассы',
          description: 'Внесение средств на счёт филиала',
        ),
    ];

    return ShellNavigation._(items: items, operations: operations);
  }

  /// Полный каталог разделов в каноническом порядке.
  static const List<ShellNavItem> _catalog = [
    // ── Операции ──
    ShellNavItem(
      route: '/',
      icon: AppIcons.dashboard,
      label: 'Обзор',
      group: ShellNavGroup.operations,
    ),
    ShellNavItem(
      route: '/transfers',
      icon: AppIcons.swap_horiz,
      label: 'Переводы',
      group: ShellNavGroup.operations,
    ),
    ShellNavItem(
      route: '/approvals',
      icon: AppIcons.task_alt,
      label: 'Согласования',
      group: ShellNavGroup.operations,
    ),
    ShellNavItem(
      route: '/exchange-rates',
      // currency_exchange и swap_horiz в Lucide — одна и та же стрелка;
      // у «Курсов» своя иконка, чтобы не путать с «Переводами».
      icon: AppIcons.show_chart,
      label: 'Курсы',
      group: ShellNavGroup.operations,
    ),
    ShellNavItem(
      route: '/purchases',
      icon: AppIcons.shopping_cart,
      label: 'Покупки',
      group: ShellNavGroup.operations,
    ),
    // ── Клиенты и партнёры ──
    ShellNavItem(
      route: '/clients',
      icon: AppIcons.people_outline,
      label: 'Клиенты',
      group: ShellNavGroup.clientsPartners,
    ),
    ShellNavItem(
      route: '/counterparties',
      icon: AppIcons.account_tree,
      label: 'Партнёры',
      group: ShellNavGroup.clientsPartners,
    ),
    // ── Касса и отчёты ──
    ShellNavItem(
      route: '/ledger',
      icon: AppIcons.receipt_long,
      label: 'Журнал',
      group: ShellNavGroup.cashReports,
    ),
    ShellNavItem(
      route: '/reconciliation',
      icon: AppIcons.fact_check,
      label: 'Сверка',
      group: ShellNavGroup.cashReports,
    ),
    ShellNavItem(
      route: '/bank-import',
      icon: AppIcons.upload_file,
      label: 'Импорт выписок',
      shortLabel: 'Импорт',
      group: ShellNavGroup.cashReports,
    ),
    ShellNavItem(
      route: '/reports',
      icon: AppIcons.file_download,
      label: 'Отчёты',
      group: ShellNavGroup.cashReports,
    ),
    ShellNavItem(
      route: '/analytics',
      icon: AppIcons.analytics,
      label: 'Аналитика',
      group: ShellNavGroup.cashReports,
    ),
    // ── Управление ──
    ShellNavItem(
      route: '/branches',
      icon: AppIcons.business,
      label: 'Филиалы и счета',
      shortLabel: 'Филиалы',
      group: ShellNavGroup.management,
    ),
    ShellNavItem(
      route: '/users',
      icon: AppIcons.admin_panel_settings,
      label: 'Сотрудники и права',
      shortLabel: 'Сотрудники',
      group: ShellNavGroup.management,
    ),
    // ── Системное (без заголовка) ──
    ShellNavItem(
      route: '/notifications',
      icon: AppIcons.notifications,
      label: 'Уведомления',
      group: ShellNavGroup.system,
    ),
    ShellNavItem(
      route: '/settings',
      icon: AppIcons.settings,
      label: 'Настройки',
      group: ShellNavGroup.system,
    ),
  ];

  /// Непустые группы в каноническом порядке.
  List<(ShellNavGroup, List<ShellNavItem>)> get sections => groupItems(items);

  /// Группирует [subset] по [ShellNavGroup] (порядок групп — канонический).
  static List<(ShellNavGroup, List<ShellNavItem>)> groupItems(
    List<ShellNavItem> subset,
  ) {
    return [
      for (final g in ShellNavGroup.values)
        if (subset.any((i) => i.group == g))
          (g, subset.where((i) => i.group == g).toList()),
    ];
  }

  /// Индекс пункта для [path] в [items] или −1.
  int indexOfPath(String path) {
    for (var i = 0; i < items.length; i++) {
      if (items[i].matches(path)) return i;
    }
    return -1;
  }

  /// Путь — экран денежной операции (центральный «+»)?
  bool isOperationPath(String path) => operations.any(
    (op) => path == op.route || path.startsWith('${op.route}/'),
  );

  /// До [max] пунктов по приоритету [preferred] (недостающие добираются по
  /// каноническому порядку). Возвращаются в каноническом порядке.
  List<ShellNavItem> pick({required List<String> preferred, required int max}) {
    final chosen = <ShellNavItem>{};
    for (final route in preferred) {
      if (chosen.length >= max) break;
      for (final item in items) {
        if (item.route == route) chosen.add(item);
      }
    }
    for (final item in items) {
      if (chosen.length >= max) break;
      chosen.add(item);
    }
    return [
      for (final item in items)
        if (chosen.contains(item)) item,
    ];
  }

  /// Нижний бар compact: до 3 пунктов, если есть центральный «+» (итого 5
  /// слотов с «Ещё»), иначе до 4. Остальное — в лист «Ещё».
  ShellNavSplit get compactSplit {
    final max = operations.isNotEmpty ? 3 : 4;
    return _split(pick(preferred: compactPreferred, max: max));
  }

  /// NavigationRail: до [railMaxItems] пунктов + «Ещё». Если всего пунктов
  /// не больше railMaxItems + 1, «Ещё» не нужно — показываем все.
  ShellNavSplit get railSplit {
    if (items.length <= railMaxItems + 1) {
      return ShellNavSplit(primary: items, overflow: const []);
    }
    return _split(pick(preferred: railPreferred, max: railMaxItems));
  }

  ShellNavSplit _split(List<ShellNavItem> primary) => ShellNavSplit(
    primary: primary,
    overflow: [
      for (final item in items)
        if (!primary.contains(item)) item,
    ],
  );

  /// Подпись горячей клавиши для пункта с индексом [index] в [items].
  static String? hotkeyLabel(int index) {
    if (index < 0 || index > 9) return null;
    return 'Ctrl+${(index + 1) % 10}';
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Оболочка
// ═══════════════════════════════════════════════════════════════════════════

/// Адаптивная оболочка приложения (ShellRoute).
///
/// * compact (< 600) — нижний бар: до 3 разделов + центральный «+» + «Ещё»;
/// * medium / expanded (600–1199) — NavigationRail 80 с подписями
///   (до 7 разделов + «Ещё»);
/// * large / xlarge (≥ 1200) — сайдбар 248 с группами разделов, кнопкой
///   «+ Операция» и карточкой пользователя; сворачивается до 80, состояние
///   сохраняется.
///
/// Во всех режимах доступен каждый разрешённый раздел ровно один раз
/// (в баре/рельсе или в «Ещё»). Ctrl+1..9, Ctrl+0 — разделы по порядку
/// сайдбара.
class AdaptiveShell extends StatelessWidget {
  const AdaptiveShell({super.key, required this.child});

  final Widget child;

  static final Map<ShortcutActivator, Intent> _shortcuts =
      <ShortcutActivator, Intent>{
        for (var i = 0; i < 10; i++)
          SingleActivator(_digitKeys[i], control: true): NavigationIntent(i),
      };

  static const List<LogicalKeyboardKey> _digitKeys = [
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5,
    LogicalKeyboardKey.digit6,
    LogicalKeyboardKey.digit7,
    LogicalKeyboardKey.digit8,
    LogicalKeyboardKey.digit9,
    LogicalKeyboardKey.digit0,
  ];

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<AuthBloc, AuthState>(
      buildWhen: (prev, curr) => prev.user != curr.user,
      builder: (context, authState) {
        final user = authState.user;
        final nav = ShellNavigation.forUser(user);
        final size = context.windowSize;

        Widget shell;
        if (size.usesBottomBar) {
          shell = _CompactShell(nav: nav, user: user, child: child);
        } else if (size.usesNavRail) {
          shell = _RailShell(nav: nav, user: user, child: child);
        } else {
          shell = _SidebarShell(nav: nav, user: user, child: child);
        }

        shell = Column(
          children: [
            const OfflineBanner(),
            Expanded(child: shell),
          ],
        );

        return Shortcuts(
          shortcuts: _shortcuts,
          child: Actions(
            actions: <Type, Action<Intent>>{
              NavigationIntent: CallbackAction<NavigationIntent>(
                onInvoke: (intent) {
                  if (intent.index >= 0 && intent.index < nav.items.length) {
                    context.go(nav.items[intent.index].route);
                  }
                  return null;
                },
              ),
            },
            child: Focus(autofocus: true, child: shell),
          ),
        );
      },
    );
  }
}

String _currentPath(BuildContext context) => GoRouterState.of(context).uri.path;

/// Бейдж для пункта (сейчас — ожидающие переводы на «Переводах»).
int? _badgeFor(ShellNavItem item, int pendingCount) =>
    item.route == '/transfers' && pendingCount > 0 ? pendingCount : null;

/// Цвет выбранного пункта: primary как ТЕКСТ (в светлой теме #007F63).
Color _accentText(BuildContext context) =>
    SemanticColors.of(context).accentText;

/// Открывает операцию: одна — сразу переход, несколько — лист выбора.
void _openOperationsSheet(BuildContext context, ShellNavigation nav) {
  final ops = nav.operations;
  if (ops.isEmpty) return;
  if (ops.length == 1) {
    context.go(ops.first.route);
    return;
  }
  unawaited(
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 640),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.sm,
            0,
            AppSpacing.sm,
            AppSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: AppSpacing.xs,
                ),
                child: Text(
                  'Новая операция',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
              ),
              for (final op in ops)
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: scheme.primaryContainer,
                    foregroundColor: scheme.onPrimaryContainer,
                    child: Icon(op.icon, size: 20),
                  ),
                  title: Text(op.label),
                  subtitle: Text(op.description),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    context.go(op.route);
                  },
                ),
            ],
          ),
        );
      },
    ),
  );
}

// ─── compact: нижний бар ─────────────────────────────────────────────────

class _CompactShell extends StatelessWidget {
  const _CompactShell({
    required this.nav,
    required this.user,
    required this.child,
  });

  final ShellNavigation nav;
  final AppUser? user;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final split = nav.compactSplit;
    final path = _currentPath(context);
    final onOperation = nav.isOperationPath(path);
    final selected = onOperation
        ? -1
        : split.primary.indexWhere((item) => item.matches(path));
    final moreSelected =
        !onOperation &&
        selected < 0 &&
        split.overflow.any((item) => item.matches(path));

    return Scaffold(
      extendBody: true,
      body: SafeArea(top: true, bottom: false, child: child),
      bottomNavigationBar: BlocSelector<DashboardBloc, DashboardState, int>(
        selector: (state) => state.pendingCount,
        builder: (context, pendingCount) => _BottomBar(
          items: split.primary,
          selectedIndex: selected,
          pendingCount: pendingCount,
          showFab: nav.operations.isNotEmpty,
          onFab: () => _openOperationsSheet(context, nav),
          showMore: split.overflow.isNotEmpty,
          moreSelected: moreSelected,
          onMore: () => _showMoreSheet(
            context,
            items: split.overflow,
            user: user,
            pendingCount: pendingCount,
          ),
        ),
      ),
    );
  }
}

/// Нижний бар: [слоты разделов] с центральным «+» после второго слота и
/// «Ещё» в конце. Для полного набора прав: Обзор · Переводы · [+] ·
/// Журнал · Ещё (как было).
class _BottomBar extends StatelessWidget {
  const _BottomBar({
    required this.items,
    required this.selectedIndex,
    required this.pendingCount,
    required this.showFab,
    required this.onFab,
    required this.showMore,
    required this.moreSelected,
    required this.onMore,
  });

  final List<ShellNavItem> items;
  final int selectedIndex;
  final int pendingCount;
  final bool showFab;
  final VoidCallback onFab;
  final bool showMore;
  final bool moreSelected;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final slots = <Widget>[
      for (var i = 0; i < items.length; i++)
        Expanded(
          child: _NavSlot(
            icon: items[i].icon,
            label: items[i].shortLabel,
            selected: i == selectedIndex,
            badgeCount: _badgeFor(items[i], pendingCount),
            onTap: () => context.go(items[i].route),
          ),
        ),
    ];
    if (showFab) {
      slots.insert(
        slots.length < 2 ? slots.length : 2,
        SizedBox(
          width: 70,
          child: Center(child: _CenterFab(onTap: onFab)),
        ),
      );
    }
    if (showMore) {
      slots.add(
        Expanded(
          child: _NavSlot(
            icon: AppIcons.menu,
            label: 'Ещё',
            selected: moreSelected,
            onTap: onMore,
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: isDark ? 0.95 : 0.98),
        border: Border(
          top: BorderSide(color: scheme.outlineVariant, width: 0.5),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.06),
            blurRadius: 16,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        // Высота бара фиксирована → ограничиваем масштаб шрифта ОС, чтобы
        // подписи не переполняли слот (12 px × 1.3 ≈ 16 px помещается).
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: SizedBox(
            height: AppSpacing.bottomBarHeight,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: slots,
            ),
          ),
        ),
      ),
    );
  }
}

class _NavSlot extends StatelessWidget {
  const _NavSlot({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badgeCount,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? badgeCount;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = selected ? _accentText(context) : scheme.onSurfaceVariant;
    return MergeSemantics(
      child: Semantics(
        button: true,
        selected: selected,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              vertical: 6,
              horizontal: AppSpacing.xxs,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _IconWithBadge(
                  icon: icon,
                  size: 22,
                  color: color,
                  badgeCount: badgeCount,
                ),
                const SizedBox(height: 3),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: color,
                      height: 1.0,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Иконка с числовым бейджем (минимум 11 px текста).
class _IconWithBadge extends StatelessWidget {
  const _IconWithBadge({
    required this.icon,
    required this.size,
    required this.color,
    this.badgeCount,
  });

  final IconData icon;
  final double size;
  final Color color;
  final int? badgeCount;

  @override
  Widget build(BuildContext context) {
    final count = badgeCount;
    final iconWidget = Icon(icon, size: size, color: color);
    if (count == null || count <= 0) return iconWidget;
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        iconWidget,
        Positioned(
          right: -9,
          top: -5,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: BoxDecoration(
              color: scheme.error,
              borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
              border: Border.all(color: scheme.surface, width: 1.5),
            ),
            constraints: const BoxConstraints(minWidth: 17),
            child: Text(
              count > 99 ? '99+' : '$count',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: scheme.onError,
                fontSize: 11,
                fontWeight: FontWeight.w800,
                height: 1.1,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CenterFab extends StatelessWidget {
  const _CenterFab({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Transform.translate(
      offset: const Offset(0, -14),
      child: Tooltip(
        message: 'Новая операция',
        child: Material(
          elevation: 2,
          shadowColor: Colors.black.withValues(alpha: 0.18),
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          color: Colors.transparent,
          child: Ink(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: scheme.primary,
              border: Border.all(color: scheme.surface, width: 4),
            ),
            child: InkWell(
              onTap: onTap,
              customBorder: const CircleBorder(),
              child: SizedBox(
                width: 56,
                height: 56,
                child: Icon(AppIcons.add, color: scheme.onPrimary, size: 30),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ─── Лист «Ещё» (compact и rail) ─────────────────────────────────────────

Future<void> _showMoreSheet(
  BuildContext context, {
  required List<ShellNavItem> items,
  required AppUser? user,
  required int pendingCount,
}) {
  // «Клиенты и партнёры» — первой секцией: на телефоне это основные
  // сущности оператора (раньше они были недостижимы с мобилы), остальные
  // группы — в порядке сайдбара.
  final sections = ShellNavigation.groupItems(items)
    ..sort((a, b) {
      int rank(ShellNavGroup g) =>
          g == ShellNavGroup.clientsPartners ? -1 : g.index;
      return rank(a.$1).compareTo(rank(b.$1));
    });

  final userName = user?.displayName.trim() ?? '';
  final userEmail = user?.email.trim() ?? '';
  final roleLabel = user?.role.displayNameRu ?? '';

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 640),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final scheme = theme.colorScheme;
      final hasAccount = userEmail.isNotEmpty || userName.isNotEmpty;
      final initial =
          (userName.isNotEmpty
                  ? userName
                  : (userEmail.isNotEmpty ? userEmail : '?'))
              .characters
              .first
              .toUpperCase();

      return SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.xl,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Карточка аккаунта — видно, под кем работаем.
              if (hasAccount) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 20,
                        backgroundColor: scheme.primary,
                        child: Text(
                          initial,
                          style: TextStyle(
                            color: scheme.onPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              userName.isNotEmpty ? userName : userEmail,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: scheme.onSurface,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              roleLabel.isEmpty
                                  ? userEmail
                                  : (userName.isNotEmpty
                                        ? '$roleLabel • $userEmail'
                                        : roleLabel),
                              style: theme.textTheme.bodySmall,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
              ],
              Row(
                children: [
                  const BrandWordmark(height: 22, monogramOnly: true),
                  const SizedBox(width: AppSpacing.sm),
                  Text(
                    'Разделы',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              for (final (group, groupItems) in sections) ...[
                const SizedBox(height: AppSpacing.md),
                if (group.title != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                    child: Text(
                      group.title!,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 120,
                    crossAxisSpacing: AppSpacing.sm,
                    mainAxisSpacing: AppSpacing.sm,
                    childAspectRatio: 1.0,
                  ),
                  itemCount: groupItems.length,
                  itemBuilder: (_, i) {
                    final item = groupItems[i];
                    return _MoreTile(
                      icon: item.icon,
                      label: item.label,
                      badgeCount: _badgeFor(item, pendingCount),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        context.go(item.route);
                      },
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      );
    },
  );
}

class _MoreTile extends StatelessWidget {
  const _MoreTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.badgeCount,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final int? badgeCount;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
      borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.sm),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _IconWithBadge(
                icon: icon,
                size: 28,
                color: _accentText(context),
                badgeCount: badgeCount,
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: scheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── medium / expanded: NavigationRail 80 ────────────────────────────────

class _RailShell extends StatelessWidget {
  const _RailShell({
    required this.nav,
    required this.user,
    required this.child,
  });

  final ShellNavigation nav;
  final AppUser? user;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final split = nav.railSplit;
    final path = _currentPath(context);
    final selected = split.primary.indexWhere((item) => item.matches(path));
    final moreSelected =
        selected < 0 && split.overflow.any((item) => item.matches(path));

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Row(
          children: [
            BlocSelector<DashboardBloc, DashboardState, int>(
              selector: (state) => state.pendingCount,
              builder: (context, pendingCount) => _NavRail(
                nav: nav,
                items: split.primary,
                selectedIndex: selected,
                pendingCount: pendingCount,
                showMore: split.overflow.isNotEmpty,
                moreSelected: moreSelected,
                onMore: () => _showMoreSheet(
                  context,
                  items: split.overflow,
                  user: user,
                  pendingCount: pendingCount,
                ),
                user: user,
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}

/// Рельс 80 px: монограмма, «+», разделы с подписями (скроллятся, если не
/// помещаются по высоте — например, телефон в альбомной ориентации), «Ещё»,
/// аватар пользователя.
class _NavRail extends StatelessWidget {
  const _NavRail({
    required this.nav,
    required this.items,
    required this.selectedIndex,
    required this.pendingCount,
    required this.showMore,
    required this.moreSelected,
    required this.onMore,
    required this.user,
  });

  final ShellNavigation nav;
  final List<ShellNavItem> items;
  final int selectedIndex;
  final int pendingCount;
  final bool showMore;
  final bool moreSelected;
  final VoidCallback onMore;
  final AppUser? user;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: AppSpacing.navRailWidth,
      child: Material(
        color: scheme.surface,
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: Column(
            children: [
              const Padding(
                padding: EdgeInsets.only(
                  top: AppSpacing.md,
                  bottom: AppSpacing.sm,
                ),
                child: BrandWordmark(height: 32, monogramOnly: true),
              ),
              if (nav.operations.isNotEmpty) ...[
                _NewOperationButton(nav: nav, extended: false),
                const SizedBox(height: AppSpacing.sm),
              ],
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                  child: Column(
                    children: [
                      for (var i = 0; i < items.length; i++)
                        _RailDestination(
                          icon: items[i].icon,
                          label: items[i].shortLabel,
                          tooltip: _tooltipFor(items[i]),
                          selected: i == selectedIndex,
                          badgeCount: _badgeFor(items[i], pendingCount),
                          onTap: () => context.go(items[i].route),
                        ),
                      if (showMore)
                        _RailDestination(
                          icon: AppIcons.menu,
                          label: 'Ещё',
                          tooltip: 'Остальные разделы',
                          selected: moreSelected,
                          onTap: onMore,
                        ),
                    ],
                  ),
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.only(
                    top: AppSpacing.sm,
                    bottom: AppSpacing.md,
                  ),
                  child: _RailUserPill(user: user, extended: false),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _tooltipFor(ShellNavItem item) {
    final hotkey = ShellNavigation.hotkeyLabel(nav.items.indexOf(item));
    return hotkey == null ? item.label : '${item.label} ($hotkey)';
  }
}

/// Пункт рельса по M3: пилюля-индикатор 56×32 вокруг иконки, подпись снизу.
class _RailDestination extends StatelessWidget {
  const _RailDestination({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.selected,
    required this.onTap,
    this.badgeCount,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;
  final int? badgeCount;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = _accentText(context);
    final fg = selected ? accent : scheme.onSurfaceVariant;
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 600),
      child: MergeSemantics(
        child: Semantics(
          button: true,
          selected: selected,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.xxs,
                vertical: 6,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 56,
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected
                          ? scheme.primary.withValues(alpha: 0.14)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: _IconWithBadge(
                      icon: icon,
                      size: 22,
                      color: fg,
                      badgeCount: badgeCount,
                    ),
                  ),
                  const SizedBox(height: 4),
                  SizedBox(
                    width: AppSpacing.navRailWidth - AppSpacing.xs,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        label,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: fg,
                          height: 1.2,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Кнопка «+ Операция»: одна операция — сразу переход, несколько — меню.
/// [extended] — полноширинная кнопка с подписью (сайдбар), иначе квадратная
/// 56×56 (рельс, свёрнутый сайдбар).
class _NewOperationButton extends StatelessWidget {
  const _NewOperationButton({required this.nav, required this.extended});

  final ShellNavigation nav;
  final bool extended;

  @override
  Widget build(BuildContext context) {
    final ops = nav.operations;
    if (ops.isEmpty) return const SizedBox.shrink();
    if (ops.length == 1) {
      return _visual(context, onPressed: () => context.go(ops.first.route));
    }
    return MenuAnchor(
      alignmentOffset: extended ? const Offset(0, 4) : const Offset(8, 0),
      menuChildren: [
        for (final op in ops)
          MenuItemButton(
            leadingIcon: Icon(op.icon, size: 20),
            onPressed: () => context.go(op.route),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(op.label),
                  Text(
                    op.description,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
      ],
      builder: (context, controller, _) => _visual(
        context,
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }

  Widget _visual(BuildContext context, {required VoidCallback onPressed}) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
    );
    if (extended) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        child: SizedBox(
          width: double.infinity,
          height: 44,
          child: FilledButton.icon(
            onPressed: onPressed,
            style: FilledButton.styleFrom(shape: shape),
            icon: const Icon(AppIcons.add, size: 20),
            label: const Text('Операция'),
          ),
        ),
      );
    }
    return Tooltip(
      message: 'Новая операция',
      child: SizedBox(
        width: 56,
        height: 56,
        child: FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(shape: shape, padding: EdgeInsets.zero),
          child: const Icon(AppIcons.add, size: 26),
        ),
      ),
    );
  }
}

// ─── large / xlarge: сайдбар 248 с группами ──────────────────────────────

class _SidebarShell extends StatefulWidget {
  const _SidebarShell({
    required this.nav,
    required this.user,
    required this.child,
  });

  final ShellNavigation nav;
  final AppUser? user;
  final Widget child;

  @override
  State<_SidebarShell> createState() => _SidebarShellState();
}

class _SidebarShellState extends State<_SidebarShell> {
  static const _prefsKey = 'shell.sidebar_collapsed';
  bool _collapsed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_restore());
  }

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getBool(_prefsKey) ?? false;
      if (mounted && saved != _collapsed) setState(() => _collapsed = saved);
    } catch (_) {
      // Хранилище недоступно — остаёмся в развёрнутом виде.
    }
  }

  void _toggle() {
    setState(() => _collapsed = !_collapsed);
    final value = _collapsed;
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_prefsKey, value);
      } catch (_) {
        /* не критично: состояние живёт до перезапуска */
      }
    }());
  }

  @override
  Widget build(BuildContext context) {
    final path = _currentPath(context);
    final selected = widget.nav.indexOfPath(path);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Row(
          children: [
            BlocSelector<DashboardBloc, DashboardState, int>(
              selector: (state) => state.pendingCount,
              builder: (context, pendingCount) => _Sidebar(
                nav: widget.nav,
                user: widget.user,
                extended: !_collapsed,
                selectedIndex: selected,
                pendingCount: pendingCount,
                onToggle: _toggle,
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(child: widget.child),
          ],
        ),
      ),
    );
  }
}

/// Сайдбар: бренд и кнопка сворачивания · «+ Операция» · группы разделов
/// (скроллятся) · карточка пользователя. Свёрнутый — 80 px, только иконки
/// с тултипами, группы разделены линиями.
class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.nav,
    required this.user,
    required this.extended,
    required this.selectedIndex,
    required this.pendingCount,
    required this.onToggle,
  });

  final ShellNavigation nav;
  final AppUser? user;
  final bool extended;
  final int selectedIndex;
  final int pendingCount;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final sections = nav.sections;

    final list = <Widget>[];
    for (var s = 0; s < sections.length; s++) {
      final (group, items) = sections[s];
      if (extended && group.title != null) {
        list.add(
          Padding(
            padding: EdgeInsets.fromLTRB(
              AppSpacing.xl,
              s == 0 ? AppSpacing.xs : AppSpacing.lg,
              AppSpacing.lg,
              AppSpacing.xs,
            ),
            child: Text(
              group.title!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.labelMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.4,
              ),
            ),
          ),
        );
      } else if (s > 0) {
        list.add(
          Padding(
            padding: EdgeInsets.symmetric(
              vertical: AppSpacing.sm,
              horizontal: extended ? AppSpacing.lg : AppSpacing.xl,
            ),
            child: Divider(height: 1, color: scheme.outlineVariant),
          ),
        );
      }
      for (final item in items) {
        final index = nav.items.indexOf(item);
        final hotkey = ShellNavigation.hotkeyLabel(index);
        list.add(
          _SidebarItem(
            icon: item.icon,
            label: item.label,
            tooltip: hotkey == null ? item.label : '${item.label} ($hotkey)',
            selected: index == selectedIndex,
            extended: extended,
            badgeCount: _badgeFor(item, pendingCount),
            onTap: () => context.go(item.route),
          ),
        );
      }
    }

    return SizedBox(
      width: extended ? AppSpacing.sidebarWidth : AppSpacing.navRailWidth,
      child: Material(
        color: scheme.surface,
        child: Column(
          children: [
            // ── Бренд + сворачивание ──
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.lg),
              child: BrandWordmark(height: 36, monogramOnly: !extended),
            ),
            IconButton(
              icon: Icon(
                extended ? AppIcons.chevron_left : AppIcons.chevron_right,
                size: 20,
              ),
              onPressed: onToggle,
              tooltip: extended ? 'Свернуть меню' : 'Развернуть меню',
            ),
            if (nav.operations.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.xs),
              _NewOperationButton(nav: nav, extended: extended),
            ],
            const SizedBox(height: AppSpacing.sm),
            // ── Разделы ──
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: list,
                ),
              ),
            ),
            // ── Пользователь ──
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.only(
                  top: AppSpacing.sm,
                  bottom: AppSpacing.md,
                ),
                child: _RailUserPill(user: user, extended: extended),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.selected,
    required this.extended,
    required this.onTap,
    this.badgeCount,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final bool selected;
  final bool extended;
  final VoidCallback onTap;
  final int? badgeCount;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = selected ? _accentText(context) : scheme.onSurfaceVariant;
    final bg = selected
        ? scheme.primary.withValues(alpha: 0.12)
        : Colors.transparent;

    if (!extended) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
        child: Tooltip(
          message: tooltip,
          child: MergeSemantics(
            child: Semantics(
              button: true,
              selected: selected,
              child: Material(
                color: bg,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  onTap: onTap,
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox(
                    height: 40,
                    child: Center(
                      child: _IconWithBadge(
                        icon: icon,
                        size: 22,
                        color: fg,
                        badgeCount: badgeCount,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final count = badgeCount;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: 1,
      ),
      child: MergeSemantics(
        child: Semantics(
          button: true,
          selected: selected,
          child: Material(
            color: bg,
            borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Icon(icon, size: 20, color: fg),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: fg,
                        ),
                      ),
                    ),
                    if (count != null && count > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.error,
                          borderRadius: BorderRadius.circular(
                            AppSpacing.radiusSm,
                          ),
                        ),
                        child: Text(
                          count > 99 ? '99+' : '$count',
                          style: TextStyle(
                            color: scheme.onError,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ─── Карточка пользователя (сайдбар, рельс) ──────────────────────────────

/// Карточка пользователя в подвале сайдбара/рельса.
///
/// Показывает: аватар-инициалы, имя, роль и (для бухгалтера) название
/// прикреплённого филиала. По тапу — меню «Настройки / Выйти». Свёрнутая —
/// только аватар с тултипом, на котором собрано всё.
class _RailUserPill extends StatelessWidget {
  const _RailUserPill({required this.user, required this.extended});

  final AppUser? user;
  final bool extended;

  Future<void> _openMenu(BuildContext ctx, String email) async {
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null) return;
    final overlay = Overlay.of(ctx).context.findRenderObject() as RenderBox;
    final target = box.localToGlobal(Offset.zero, ancestor: overlay);
    final errorColor = Theme.of(ctx).colorScheme.error;
    final selected = await showMenu<String>(
      context: ctx,
      position: RelativeRect.fromLTRB(
        target.dx + box.size.width,
        target.dy - 60,
        target.dx + box.size.width + 260,
        target.dy + 60,
      ),
      items: [
        PopupMenuItem(
          value: 'settings',
          child: ListTile(
            dense: true,
            leading: const Icon(AppIcons.settings, size: 18),
            title: const Text('Настройки'),
            subtitle: email.isEmpty ? null : Text(email),
            contentPadding: EdgeInsets.zero,
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'logout',
          child: ListTile(
            dense: true,
            leading: Icon(AppIcons.logout, size: 18, color: errorColor),
            title: Text('Выйти', style: TextStyle(color: errorColor)),
            contentPadding: EdgeInsets.zero,
          ),
        ),
      ],
    );
    if (!ctx.mounted) return;
    switch (selected) {
      case 'settings':
        ctx.go('/settings');
        break;
      case 'logout':
        ctx.read<AuthBloc>().add(const AuthSignOutRequested());
        break;
    }
  }

  Widget _avatar(BuildContext context, String initial, {double size = 40}) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [scheme.primary, scheme.primary.withValues(alpha: 0.7)],
        ),
        boxShadow: [
          BoxShadow(
            color: scheme.primary.withValues(alpha: 0.25),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(
          color: scheme.onPrimary,
          fontWeight: FontWeight.w800,
          fontSize: size * 0.42,
          letterSpacing: 0.3,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = user?.displayName.trim() ?? '';
    final email = user?.email.trim() ?? '';
    final role = user?.role.displayNameRu ?? '';

    final initial = (name.isNotEmpty ? name : (email.isNotEmpty ? email : '?'))
        .characters
        .first
        .toUpperCase();

    if (!extended) {
      return Builder(
        builder: (ctx) => Tooltip(
          message: name.isNotEmpty
              ? '$name${role.isEmpty ? '' : ' · $role'}'
                    '${email.isEmpty ? '' : '\n$email'}'
              : email,
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () => _openMenu(ctx, email),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: _avatar(context, initial),
            ),
          ),
        ),
      );
    }

    return BlocBuilder<DashboardBloc, DashboardState>(
      buildWhen: (a, b) => a.branches != b.branches,
      builder: (ctx, _) {
        final branchLabel = _branchLabel(ctx, user);
        final roleLabel = role;
        final primary = name.isNotEmpty
            ? name
            : (email.isNotEmpty ? email : 'Без имени');
        final showEmailLine = name.isNotEmpty && email.isNotEmpty;

        return InkWell(
          borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
          onTap: () => _openMenu(ctx, email),
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            padding: const EdgeInsets.all(AppSpacing.sm),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  scheme.surfaceContainerHigh.withValues(alpha: 0.85),
                  scheme.surfaceContainerHighest.withValues(alpha: 0.55),
                ],
              ),
              borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
              border: Border.all(color: scheme.outlineVariant, width: 0.6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _avatar(context, initial, size: 38),
                const SizedBox(width: AppSpacing.sm),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        primary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.1,
                          height: 1.15,
                          color: scheme.onSurface,
                        ),
                      ),
                      if (roleLabel.isNotEmpty || branchLabel.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Роль и филиал делят ширину: длинная роль
                            // («Создатель (Creator)») сжимается с «…».
                            if (roleLabel.isNotEmpty)
                              Flexible(
                                child: _RoleBadge(
                                  label: roleLabel,
                                  color: _accentText(ctx),
                                ),
                              ),
                            if (roleLabel.isNotEmpty && branchLabel.isNotEmpty)
                              const SizedBox(width: 4),
                            if (branchLabel.isNotEmpty)
                              Flexible(
                                child: Text(
                                  branchLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                      if (showEmailLine) ...[
                        const SizedBox(height: 2),
                        Text(
                          email,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Icon(AppIcons.menu, size: 14, color: scheme.onSurfaceVariant),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Только имя филиала (без роли) — роль показываем как отдельный badge.
  String _branchLabel(BuildContext context, AppUser? u) {
    if (u == null) return '';
    if (u.role.isCreator || u.role.isDirector) return 'все филиалы';
    if (u.assignedBranchIds.isEmpty) return 'без филиала';
    final all = context.read<DashboardBloc>().state.branches;
    final byId = {for (final b in all) b.id: b};
    final names = u.assignedBranchIds
        .map((id) => byId[id]?.name)
        .whereType<String>()
        .toList();
    if (names.isEmpty) return 'филиал не загружен';
    return names.length > 2
        ? '${names.take(2).join(', ')} +${names.length - 2}'
        : names.join(', ');
  }
}

class _RoleBadge extends StatelessWidget {
  const _RoleBadge({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.3,
          color: color,
        ),
      ),
    );
  }
}
