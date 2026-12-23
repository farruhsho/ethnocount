import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:ethnocount/core/constants/app_branding.dart';
import 'package:ethnocount/core/constants/app_colors.dart';
import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/extensions/context_x.dart';
import 'package:ethnocount/core/routing/route_names.dart';
import 'package:ethnocount/core/utils/branch_access.dart';
import 'package:ethnocount/domain/entities/branch.dart';
import 'package:ethnocount/domain/entities/branch_account.dart';
import 'package:ethnocount/presentation/auth/bloc/auth_bloc.dart';
import 'package:ethnocount/presentation/dashboard/bloc/dashboard_bloc.dart';
import 'package:ethnocount/presentation/dashboard/widgets/activity_feed_card.dart';
import 'package:ethnocount/presentation/dashboard/widgets/fx_rates_card.dart';
import 'package:ethnocount/presentation/dashboard/widgets/pending_transfers_card.dart';
import 'package:ethnocount/presentation/dashboard/widgets/treasury_overview.dart';
import 'package:ethnocount/presentation/common/widgets/shimmer_loading.dart';
import 'package:ethnocount/core/icons/app_icons.dart';

class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context) {
    final user = context.select<AuthBloc, dynamic>((b) => b.state.user);

    return BlocBuilder<DashboardBloc, DashboardState>(
      builder: (context, state) {
        if (state.status == DashboardStatus.loading &&
            state.branches.isEmpty) {
          return const _LoadingView();
        }

        if (state.status == DashboardStatus.error &&
            state.branches.isEmpty) {
          return _ErrorView(message: state.errorMessage ?? 'Ошибка загрузки');
        }

        final visibleBranches = filterBranchesByAccess(state.branches, user);
        final allowed = accessibleBranchIds(user); // null = creator/director
        // Жёсткий клиентский фильтр: бухгалтер не должен видеть данные чужих
        // филиалов в обзоре (KPI, графики, балансы, ожидающие переводы).
        // RLS на сервере — первый эшелон, это второй на клиенте.
        final filtered = allowed == null
            ? state.copyWith(branches: visibleBranches)
            : _restrictStateToBranches(state, visibleBranches, allowed);
        final hasAllBranchesAccess = user?.role.isAdminOrCreator ?? false;

        return context.isDesktop
            ? _DesktopDashboard(
                state: filtered,
                hasAllBranchesAccess: hasAllBranchesAccess,
              )
            : _MobileDashboard(
                state: filtered,
                hasAllBranchesAccess: hasAllBranchesAccess,
              );
      },
    );
  }
}

// ─── Helpers ───

/// Возвращает копию state, где все списки/мапы обрезаны до [allowed] филиалов.
/// Используется как клиентский фильтр поверх RLS — бухгалтер не должен видеть
/// данные чужих филиалов даже теоретически.
DashboardState _restrictStateToBranches(
  DashboardState s,
  List<Branch> visibleBranches,
  Set<String> allowed,
) {
  final accIds = <String>{};
  final accounts = <String, List<BranchAccount>>{};
  s.branchAccounts.forEach((bId, list) {
    if (!allowed.contains(bId)) return;
    accounts[bId] = list;
    for (final a in list) {
      accIds.add(a.id);
    }
  });
  final balances = {
    for (final e in s.accountBalances.entries)
      if (accIds.contains(e.key)) e.key: e.value
  };
  final pending = s.pendingTransfers
      .where((t) =>
          allowed.contains(t.fromBranchId) || allowed.contains(t.toBranchId))
      .toList();
  return s.copyWith(
    branches: visibleBranches,
    branchAccounts: accounts,
    accountBalances: balances,
    pendingTransfers: pending,
  );
}

const _months = [
  'января', 'февраля', 'марта', 'апреля', 'мая', 'июня',
  'июля', 'августа', 'сентября', 'октября', 'ноября', 'декабря',
];

String _todayLabel() {
  final now = DateTime.now();
  return '${now.day} ${_months[now.month - 1]}';
}

int _accountCount(DashboardState s) =>
    s.branchAccounts.values.fold<int>(0, (acc, l) => acc + l.length);

List<DashboardStat> _stats(BuildContext context, DashboardState s) {
  final active = s.branches.where((b) => b.isActive).length;
  final accounts = _accountCount(s);
  final pending = s.pendingCount;
  return [
    DashboardStat(
      label: 'Ожидают подтверждения',
      value: '$pending',
      hint: pending > 0 ? 'нужно ваше действие' : 'всё подтверждено',
      icon: AppIcons.pending_actions,
      color: pending > 0 ? AppColors.warning : AppColors.success,
      highlight: pending > 0,
      onTap: () => context.go('/transfers'),
    ),
    DashboardStat(
      label: 'Филиалы',
      value: '$active',
      hint: active == s.branches.length
          ? 'все активны'
          : 'из ${s.branches.length}, часть отключена',
      icon: AppIcons.business,
      color: AppColors.secondary,
      onTap: () => context.go('/branches'),
    ),
    DashboardStat(
      label: 'Счета',
      value: '$accounts',
      hint: accounts == 0 ? 'пока не открыты' : 'в ${pluralRu(s.branchAccounts.values.where((l) => l.isNotEmpty).length, 'филиале', 'филиалах', 'филиалах')}',
      icon: AppIcons.credit_card,
      color: AppColors.info,
      onTap: () => context.go('/ledger'),
    ),
  ];
}

void _selectBranch(BuildContext context, Branch b) =>
    context.read<DashboardBloc>().add(DashboardBranchSelected(b.id));

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
// DESKTOP
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

class _DesktopDashboard extends StatelessWidget {
  const _DesktopDashboard({
    required this.state,
    required this.hasAllBranchesAccess,
  });
  final DashboardState state;
  final bool hasAllBranchesAccess;

  @override
  Widget build(BuildContext context) {
    final totals = currencyTotals(state.branchAccounts, state.accountBalances);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.xxl, AppSpacing.xl, AppSpacing.xxl, AppSpacing.xxl),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1440),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Header(state: state, totals: totals),
              const SizedBox(height: AppSpacing.xl),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 17,
                      child: TreasuryHeroCard(
                        totals: totals,
                        onEmptyAction: hasAllBranchesAccess
                            ? () => context.go('/branches')
                            : null,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.lg),
                    Expanded(
                      flex: 10,
                      child: DashboardStatsGroup(
                        vertical: true,
                        stats: _stats(context, state),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 17,
                    child: BranchBalancesCard(
                      branches: state.branches,
                      branchAccounts: state.branchAccounts,
                      balances: state.accountBalances,
                      pendingTransfers: state.pendingTransfers,
                      onBranchTap: (b) => _selectBranch(context, b),
                      onSeeAll: hasAllBranchesAccess
                          ? () => context.go('/branches')
                          : null,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.lg),
                  Expanded(
                    flex: 10,
                    child: PendingTransfersCard(
                      transfers: state.pendingTransfers,
                      branches: state.branches,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.lg),
              const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 17, child: ActivityFeedCard()),
                  SizedBox(width: AppSpacing.lg),
                  Expanded(flex: 10, child: FxRatesCard()),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.state, required this.totals});
  final DashboardState state;
  final List<CurrencyTotal> totals;

  @override
  Widget build(BuildContext context) {
    final secondary = context.isDark
        ? AppColors.darkTextSecondary
        : AppColors.lightTextSecondary;
    final pending = state.pendingCount;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Сегодня, ${_todayLabel()}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.4,
                  color: secondary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Казначейство',
                style: GoogleFonts.inter(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.6,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                pending == 0
                    ? '${pluralRu(state.branches.length, 'филиал', 'филиала', 'филиалов')} · всё подтверждено'
                    : '${pluralRu(state.branches.length, 'филиал', 'филиала', 'филиалов')} · '
                        '${pluralRu(pending, 'перевод ждёт', 'перевода ждут', 'переводов ждут')} подтверждения',
                style: TextStyle(fontSize: 13, color: secondary),
              ),
            ],
          ),
        ),
        OutlinedButton.icon(
          onPressed: totals.isEmpty
              ? null
              : () {
                  final buf = StringBuffer('Сводка · $kAppDisplayName · ${_todayLabel()}\n')
                    ..writeln(
                        '${state.branches.length} филиалов · $pending ожидают подтверждения');
                  for (final t in totals) {
                    buf.writeln('${t.currency}: ${t.amount.toStringAsFixed(2)}');
                  }
                  Clipboard.setData(ClipboardData(text: buf.toString()));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Сводка скопирована в буфер обмена'),
                    ),
                  );
                },
          icon: const Icon(AppIcons.file_download, size: 18),
          label: const Text('Сводка'),
        ),
        const SizedBox(width: 8),
        FilledButton.icon(
          onPressed: () => context.goNamed(RouteNames.createTransfer),
          icon: const Icon(AppIcons.add, size: 18),
          label: const Text('Новый перевод'),
        ),
      ],
    );
  }
}

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
// MOBILE
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

class _MobileDashboard extends StatelessWidget {
  const _MobileDashboard({
    required this.state,
    required this.hasAllBranchesAccess,
  });
  final DashboardState state;
  final bool hasAllBranchesAccess;

  @override
  Widget build(BuildContext context) {
    final totals = currencyTotals(state.branchAccounts, state.accountBalances);
    final isDark = context.isDark;

    return Container(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: const Alignment(-1, -1),
          radius: 1.4,
          colors: [
            AppColors.primary.withValues(alpha: isDark ? 0.10 : 0.05),
            Colors.transparent,
          ],
        ),
      ),
      child: RefreshIndicator(
        onRefresh: () async {
          context.read<DashboardBloc>().add(const DashboardRefreshRequested());
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.xs,
            AppSpacing.md,
            100, // под bottom-bar с FAB
          ),
          children: [
            _MobileHeader(pendingCount: state.pendingCount),
            const SizedBox(height: AppSpacing.md),
            TreasuryHeroCard(
              compact: true,
              totals: totals,
              onEmptyAction:
                  hasAllBranchesAccess ? () => context.go('/branches') : null,
            ),
            const SizedBox(height: AppSpacing.md),
            const _MobileQuickActions(),
            const SizedBox(height: AppSpacing.md),
            DashboardStatsGroup(stats: _stats(context, state)),
            const SizedBox(height: AppSpacing.md),
            BranchBalancesCard(
              branches: state.branches,
              branchAccounts: state.branchAccounts,
              balances: state.accountBalances,
              pendingTransfers: state.pendingTransfers,
              onBranchTap: (b) => _selectBranch(context, b),
              onSeeAll:
                  hasAllBranchesAccess ? () => context.go('/branches') : null,
            ),
            const SizedBox(height: AppSpacing.md),
            PendingTransfersCard(
              transfers: state.pendingTransfers,
              branches: state.branches,
            ),
            const SizedBox(height: AppSpacing.md),
            const FxRatesCard(),
            const SizedBox(height: AppSpacing.md),
            const ActivityFeedCard(),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

// ─── Mobile Header ───

class _MobileHeader extends StatelessWidget {
  const _MobileHeader({required this.pendingCount});
  final int pendingCount;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final secondary = isDark
        ? AppColors.darkTextSecondary
        : AppColors.lightTextSecondary;


    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Сегодня, ${_todayLabel()}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.5,
                  color: secondary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Казначейство',
                style: GoogleFonts.inter(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                ),
              ),
            ],
          ),
        ),
        _HeaderIconButton(
          icon: AppIcons.notifications,
          onTap: () => context.go('/notifications'),
          badge: pendingCount > 0,
        ),
      ],
    );
  }
}

class _HeaderIconButton extends StatelessWidget {
  const _HeaderIconButton({
    required this.icon,
    required this.onTap,
    this.badge = false,
  });

  final IconData icon;
  final VoidCallback onTap;
  final bool badge;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: scheme.outline.withValues(alpha: 0.18),
          width: 0.5,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Stack(
          alignment: Alignment.center,
          children: [
            const SizedBox(width: 38, height: 38),
            Icon(icon, size: 18, color: scheme.onSurface),
            if (badge)
              Positioned(
                right: 9,
                top: 9,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: AppColors.warning,
                    shape: BoxShape.circle,
                    border: Border.all(color: scheme.surface, width: 1.5),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ─── Mobile Quick Actions (4-up row) ───

class _MobileQuickActions extends StatelessWidget {
  const _MobileQuickActions();

  @override
  Widget build(BuildContext context) {
    final canBranchTopUp =
        context.read<AuthBloc>().state.user?.canBranchTopUp ?? false;
    final actions = <_QuickAct>[
      _QuickAct(
        icon: AppIcons.send,
        label: 'Перевод',
        color: AppColors.primary,
        onTap: () => context.goNamed(RouteNames.createTransfer),
      ),
      if (canBranchTopUp)
        _QuickAct(
          icon: AppIcons.add_business,
          label: 'Внести',
          color: AppColors.secondary,
          onTap: () => context.go('/transfers/topup'),
        )
      else
        _QuickAct(
          icon: AppIcons.receipt_long,
          label: 'Журнал',
          color: AppColors.secondary,
          onTap: () => context.go('/ledger'),
        ),
      _QuickAct(
        icon: AppIcons.currency_exchange,
        label: 'Курсы',
        color: AppColors.warning,
        onTap: () => context.go('/exchange-rates'),
      ),
      _QuickAct(
        icon: AppIcons.file_download,
        label: 'Отчёты',
        color: AppColors.info,
        onTap: () => context.go('/reports'),
      ),
    ];

    return Row(
      children: [
        for (var i = 0; i < actions.length; i++) ...[
          Expanded(child: _QuickActionTile(action: actions[i])),
          if (i < actions.length - 1) const SizedBox(width: 8),
        ],
      ],
    );
  }
}

class _QuickAct {
  const _QuickAct({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
}

class _QuickActionTile extends StatelessWidget {
  const _QuickActionTile({required this.action});
  final _QuickAct action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: scheme.outline.withValues(alpha: 0.18),
          width: 0.5,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: action.onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: action.color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(action.icon, color: action.color, size: 17),
              ),
              const SizedBox(height: 6),
              Text(
                action.label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Mobile KPI Tile ───


class _LoadingView extends StatelessWidget {
  const _LoadingView();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        children: List.generate(
          4,
          (i) => Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: ShimmerLoading.card(height: 80),
          ),
        ),
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(AppIcons.error_outline, size: 48, color: AppColors.error),
          const SizedBox(height: AppSpacing.md),
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: AppSpacing.md),
          FilledButton.icon(
            onPressed: () => context
                .read<DashboardBloc>()
                .add(const DashboardRefreshRequested()),
            icon: const Icon(AppIcons.refresh),
            label: const Text('Повторить'),
          ),
        ],
      ),
    );
  }
}

