import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ethnocount/core/di/injection.dart';
import 'package:ethnocount/core/network/connectivity_service.dart';
import 'package:ethnocount/core/theme/dark_theme.dart';
import 'package:ethnocount/core/theme/light_theme.dart';
import 'package:ethnocount/core/theme/semantic_colors.dart';
import 'package:ethnocount/domain/entities/enums.dart';
import 'package:ethnocount/domain/entities/user.dart';
import 'package:ethnocount/presentation/auth/bloc/auth_bloc.dart';
import 'package:ethnocount/presentation/common/widgets/adaptive_scaffold.dart';
import 'package:ethnocount/presentation/dashboard/bloc/dashboard_bloc.dart';

class _MockAuthBloc extends MockBloc<AuthEvent, AuthState>
    implements AuthBloc {}

class _MockDashboardBloc extends MockBloc<DashboardEvent, DashboardState>
    implements DashboardBloc {}

class _OnlineConnectivity implements ConnectivityService {
  @override
  Future<bool> get isConnected async => true;

  @override
  Stream<bool> get onConnectivityChanged => const Stream<bool>.empty();
}

AppUser _user(
  SystemRole role, {
  AccountantPermissions permissions = const AccountantPermissions(),
  List<String> branches = const [],
}) => AppUser(
  id: 'u-${role.name}',
  displayName: 'Тест ${role.name}',
  email: '${role.name}@example.test',
  role: role,
  assignedBranchIds: branches,
  permissions: permissions,
  createdAt: DateTime(2026),
);

final _creator = _user(SystemRole.creator);
final _director = _user(SystemRole.director);
final _accountant = _user(SystemRole.accountant, branches: const ['b1']);
final _restricted = _user(
  SystemRole.accountant,
  permissions: AccountantPermissions.none,
  branches: const ['b1'],
);

/// Все маршруты ShellRoute приложения (как в app_router.dart).
const _shellRoutes = [
  '/',
  '/transfers',
  '/ledger',
  '/bank-import',
  '/clients',
  '/purchases',
  '/branches',
  '/users',
  '/analytics',
  '/exchange-rates',
  '/reports',
  '/notifications',
  '/counterparties',
  '/approvals',
  '/reconciliation',
  '/settings',
];

void main() {
  // ─────────────────────────────────────────────────────────────────────
  // Модель навигации
  // ─────────────────────────────────────────────────────────────────────
  group('ShellNavigation.forUser', () {
    void expectPartition(ShellNavigation nav, ShellNavSplit split) {
      final union = [...split.primary, ...split.overflow];
      expect(union.toSet().length, union.length, reason: 'нет дублей');
      expect(union.toSet(), nav.items.toSet(), reason: 'ничего не пропало');
    }

    test('creator: все 16 разделов, без дублей, каждый маршрут существует', () {
      final nav = ShellNavigation.forUser(_creator);
      final routes = nav.items.map((i) => i.route).toList();
      expect(routes.length, 16);
      expect(routes.toSet().length, routes.length);
      expect(routes.toSet(), _shellRoutes.toSet());
      expect(nav.operations.map((o) => o.route), [
        '/transfers/new',
        '/transfers/topup',
      ]);
    });

    test('порядок групп: Операции → Клиенты и партнёры → Касса и отчёты → '
        'Управление → системное', () {
      final nav = ShellNavigation.forUser(_creator);
      final groups = nav.sections.map((s) => s.$1).toList();
      expect(groups, ShellNavGroup.values);
      expect(
        ShellNavGroup.values.where((g) => g.title != null).map((g) => g.title),
        ['Операции', 'Клиенты и партнёры', 'Касса и отчёты', 'Управление'],
      );
      // Канонический порядок items = порядок секций.
      expect(nav.sections.expand((s) => s.$2).toList(), nav.items);
    });

    test('director: сверка и сотрудники есть, импорт — только с правом', () {
      final nav = ShellNavigation.forUser(_director);
      final routes = nav.items.map((i) => i.route).toSet();
      expect(routes, containsAll(['/reconciliation', '/users', '/branches']));
      expect(routes, isNot(contains('/bank-import')));
      // canBranchTopUp по умолчанию false → только «Новый перевод».
      expect(nav.operations.map((o) => o.route), ['/transfers/new']);
    });

    test('accountant по умолчанию: без сверки и управления сотрудниками', () {
      final routes = ShellNavigation.forUser(
        _accountant,
      ).items.map((i) => i.route).toSet();
      expect(routes, isNot(contains('/reconciliation')));
      expect(routes, isNot(contains('/users')));
      expect(routes, containsAll(['/clients', '/counterparties', '/ledger']));
    });

    test('accountant без прав: только общедоступные, без «+»', () {
      final nav = ShellNavigation.forUser(_restricted);
      expect(nav.items.map((i) => i.route), [
        '/',
        '/approvals',
        '/counterparties',
        '/notifications',
        '/settings',
      ]);
      expect(nav.operations, isEmpty);
      // Без «+» в нижнем баре помещается 4 раздела.
      final split = nav.compactSplit;
      expect(split.primary.length, 4);
      expectPartition(nav, split);
      // 5 пунктов ≤ 7 + 1 → рельс без «Ещё».
      expect(nav.railSplit.overflow, isEmpty);
    });

    test('compact: как раньше — Обзор · Переводы · [+] · Журнал · Ещё', () {
      final nav = ShellNavigation.forUser(_creator);
      final split = nav.compactSplit;
      expect(split.primary.map((i) => i.route), ['/', '/transfers', '/ledger']);
      expect(split.overflow.length, 13);
      expectPartition(nav, split);
      // Клиенты и партнёры достижимы через «Ещё».
      expect(
        split.overflow.map((i) => i.route),
        containsAll(['/clients', '/counterparties']),
      );
    });

    test('rail: 7 приоритетных + «Ещё», разбиение полное', () {
      for (final u in [_creator, _director, _accountant]) {
        final nav = ShellNavigation.forUser(u);
        final split = nav.railSplit;
        expectPartition(nav, split);
        expect(
          split.primary.length,
          lessThanOrEqualTo(ShellNavigation.railMaxItems + 1),
        );
        expect(
          split.primary.map((i) => i.route),
          containsAll(['/', '/transfers', '/clients', '/counterparties']),
        );
      }
    });

    test('matches/indexOfPath/isOperationPath', () {
      final nav = ShellNavigation.forUser(_creator);
      final transfers = nav.items.firstWhere((i) => i.route == '/transfers');
      expect(transfers.matches('/transfers/accepted'), isTrue);
      expect(transfers.matches('/transfersX'), isFalse);
      final home = nav.items.first;
      expect(home.matches('/'), isTrue);
      expect(home.matches('/ledger'), isFalse);
      expect(nav.indexOfPath('/transfers/manage'), 1);
      expect(nav.indexOfPath('/nope'), -1);
      expect(nav.isOperationPath('/transfers/new'), isTrue);
      expect(nav.isOperationPath('/transfers'), isFalse);
    });

    test('hotkeyLabel: Ctrl+1..9, Ctrl+0, дальше — нет', () {
      expect(ShellNavigation.hotkeyLabel(0), 'Ctrl+1');
      expect(ShellNavigation.hotkeyLabel(8), 'Ctrl+9');
      expect(ShellNavigation.hotkeyLabel(9), 'Ctrl+0');
      expect(ShellNavigation.hotkeyLabel(10), isNull);
      expect(ShellNavigation.hotkeyLabel(-1), isNull);
    });
  });

  // ─────────────────────────────────────────────────────────────────────
  // Виджет-тесты оболочки на 360 / 768 / 1024 / 1440
  // ─────────────────────────────────────────────────────────────────────
  group('AdaptiveShell', () {
    late _MockAuthBloc auth;
    late _MockDashboardBloc dashboard;

    setUpAll(() {
      GoogleFonts.config.allowRuntimeFetching = false;
    });

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await sl.reset();
      sl.registerSingleton<ConnectivityService>(_OnlineConnectivity());
      auth = _MockAuthBloc();
      dashboard = _MockDashboardBloc();
      whenListen(
        dashboard,
        const Stream<DashboardState>.empty(),
        initialState: const DashboardState(),
      );
    });

    tearDown(() async {
      await sl.reset();
    });

    Future<GoRouter> pumpShell(
      WidgetTester tester, {
      required Size size,
      required AppUser user,
      String initial = '/',
      Brightness brightness = Brightness.dark,
    }) async {
      whenListen(
        auth,
        const Stream<AuthState>.empty(),
        initialState: AuthState(status: AuthStatus.authenticated, user: user),
      );
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);

      final router = GoRouter(
        initialLocation: initial,
        routes: [
          ShellRoute(
            builder: (context, state, child) => AdaptiveShell(child: child),
            routes: [
              for (final r in _shellRoutes)
                GoRoute(
                  path: r,
                  builder: (_, _) => Center(child: Text('page:$r')),
                  routes: r == '/transfers'
                      ? [
                          for (final sub in ['new', 'topup', 'accepted'])
                            GoRoute(
                              path: sub,
                              builder: (_, _) =>
                                  Center(child: Text('page:/transfers/$sub')),
                            ),
                        ]
                      : const [],
                ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);

      final dark = brightness == Brightness.dark;
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<AuthBloc>.value(value: auth),
            BlocProvider<DashboardBloc>.value(value: dashboard),
          ],
          child: MaterialApp.router(
            theme: ThemeData(
              useMaterial3: true,
              colorScheme: dark
                  ? DarkTheme.colorScheme
                  : LightTheme.colorScheme,
              extensions: dark
                  ? const [MoneyColors.dark, SemanticColors.dark]
                  : const [MoneyColors.light, SemanticColors.light],
            ),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return router;
    }

    /// Каждая подпись из [labels] видна ровно один раз (нет дублей).
    void expectEachOnce(Iterable<String> labels) {
      for (final l in labels) {
        expect(find.text(l), findsOneWidget, reason: '«$l»');
      }
    }

    void expectAbsent(Iterable<String> labels) {
      for (final l in labels) {
        expect(find.text(l), findsNothing, reason: '«$l» не должен быть виден');
      }
    }

    testWidgets('360 (compact): нижний бар, «Ещё» содержит остальное', (
      tester,
    ) async {
      await pumpShell(tester, size: const Size(360, 740), user: _creator);
      expect(tester.takeException(), isNull);

      final nav = ShellNavigation.forUser(_creator);
      final split = nav.compactSplit;
      expectEachOnce(split.primary.map((i) => i.shortLabel));
      expectEachOnce(['Ещё']);
      expect(find.byTooltip('Новая операция'), findsOneWidget);
      // Ни рельса, ни групп сайдбара.
      expectAbsent(['Касса и отчёты', 'Операция']);

      await tester.tap(find.text('Ещё'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // Каждый оставшийся раздел — ровно один раз, бар не дублируется.
      expectEachOnce(split.overflow.map((i) => i.label));
      expectEachOnce(split.primary.map((i) => i.shortLabel));
      expectEachOnce(['Клиенты и партнёры', 'Касса и отчёты', 'Управление']);

      // Переход из листа.
      await tester.tap(find.text('Клиенты'));
      await tester.pumpAndSettle();
      expect(find.text('page:/clients'), findsOneWidget);
    });

    testWidgets('360: «+» открывает выбор операций по правам', (tester) async {
      await pumpShell(tester, size: const Size(360, 740), user: _creator);
      await tester.tap(find.byTooltip('Новая операция'));
      await tester.pumpAndSettle();
      expectEachOnce(['Новый перевод', 'Пополнение кассы']);
      await tester.tap(find.text('Пополнение кассы'));
      await tester.pumpAndSettle();
      expect(find.text('page:/transfers/topup'), findsOneWidget);
    });

    testWidgets('360: одна операция — «+» ведёт сразу на форму', (
      tester,
    ) async {
      await pumpShell(tester, size: const Size(360, 740), user: _director);
      await tester.tap(find.byTooltip('Новая операция'));
      await tester.pumpAndSettle();
      expect(find.text('page:/transfers/new'), findsOneWidget);
    });

    testWidgets('360: без прав на операции «+» не показывается', (
      tester,
    ) async {
      await pumpShell(tester, size: const Size(360, 740), user: _restricted);
      expect(tester.takeException(), isNull);
      expect(find.byTooltip('Новая операция'), findsNothing);
      final split = ShellNavigation.forUser(_restricted).compactSplit;
      expectEachOnce(split.primary.map((i) => i.shortLabel));
    });

    for (final size in const [Size(768, 1024), Size(1024, 768)]) {
      testWidgets('${size.width.toInt()} (rail): 7 разделов + «Ещё»', (
        tester,
      ) async {
        await pumpShell(tester, size: size, user: _creator);
        expect(tester.takeException(), isNull);

        final split = ShellNavigation.forUser(_creator).railSplit;
        expectEachOnce(split.primary.map((i) => i.shortLabel));
        expectEachOnce(['Ещё']);
        expect(find.byTooltip('Новая операция'), findsOneWidget);
        expectAbsent(['Касса и отчёты']);
        // Нижнего бара нет: «Журнал» не на баре, а в «Ещё» не открыт.
        expectAbsent(split.overflow.map((i) => i.label));

        await tester.tap(find.text('Ещё'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expectEachOnce(split.overflow.map((i) => i.label));
      });
    }

    testWidgets('800×360 (телефон альбомно, rail): без переполнения', (
      tester,
    ) async {
      await pumpShell(tester, size: const Size(800, 360), user: _creator);
      expect(tester.takeException(), isNull);
      expect(find.text('Обзор'), findsOneWidget);
    });

    testWidgets('1440 (large): сайдбар 248 с группами, все разделы', (
      tester,
    ) async {
      await pumpShell(tester, size: const Size(1440, 900), user: _creator);
      expect(tester.takeException(), isNull);

      final nav = ShellNavigation.forUser(_creator);
      expectEachOnce([
        'Операции',
        'Клиенты и партнёры',
        'Касса и отчёты',
        'Управление',
      ]);
      // Пункты внизу списка могут быть за пределами вьюпорта скролла, но
      // присутствуют в дереве ровно один раз.
      expectEachOnce(nav.items.map((i) => i.label));
      expect(find.text('Операция'), findsOneWidget);
      expectAbsent(['Ещё']);

      // «+ Операция» с двумя операциями — меню.
      await tester.tap(find.text('Операция'));
      await tester.pumpAndSettle();
      expectEachOnce(['Новый перевод', 'Пополнение кассы']);
      await tester.tap(find.text('Новый перевод'));
      await tester.pumpAndSettle();
      expect(find.text('page:/transfers/new'), findsOneWidget);
    });

    testWidgets('1440: Ctrl+N — разделы по порядку сайдбара', (tester) async {
      await pumpShell(tester, size: const Size(1440, 900), user: _creator);
      final nav = ShellNavigation.forUser(_creator);

      Future<void> ctrl(LogicalKeyboardKey key) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
      }

      await ctrl(LogicalKeyboardKey.digit3);
      expect(find.text('page:${nav.items[2].route}'), findsOneWidget);
      await ctrl(LogicalKeyboardKey.digit0);
      expect(find.text('page:${nav.items[9].route}'), findsOneWidget);
      await ctrl(LogicalKeyboardKey.digit1);
      expect(find.text('page:/'), findsOneWidget);
    });

    testWidgets('1440: хоткей вне списка пользователя ничего не делает', (
      tester,
    ) async {
      await pumpShell(tester, size: const Size(1440, 900), user: _restricted);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit9);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.text('page:/'), findsOneWidget);
    });

    testWidgets('1440: сворачивание сайдбара сохраняется', (tester) async {
      await pumpShell(tester, size: const Size(1440, 900), user: _creator);
      await tester.tap(find.byTooltip('Свернуть меню'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // Свёрнут: заголовков групп нет, подписи в тултипах.
      expectAbsent(['Операции', 'Операция']);
      expect(find.byTooltip('Развернуть меню'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('shell.sidebar_collapsed'), isTrue);
    });

    testWidgets('1440: восстановление свёрнутого состояния', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'shell.sidebar_collapsed': true,
      });
      await pumpShell(tester, size: const Size(1440, 900), user: _creator);
      expect(find.byTooltip('Развернуть меню'), findsOneWidget);
      expectAbsent(['Операции']);
    });

    testWidgets('светлая тема на всех размерах без исключений', (tester) async {
      for (final size in const [
        Size(360, 740),
        Size(768, 1024),
        Size(1024, 768),
        Size(1440, 900),
      ]) {
        await pumpShell(
          tester,
          size: size,
          user: _accountant,
          brightness: Brightness.light,
          initial: '/ledger',
        );
        expect(tester.takeException(), isNull, reason: '$size');
        expect(find.text('page:/ledger'), findsOneWidget);
      }
    });
  });
}
