import 'package:ethnocount/domain/entities/branch.dart';
import 'package:ethnocount/domain/entities/branch_account.dart';
import 'package:ethnocount/domain/entities/enums.dart';
import 'package:ethnocount/presentation/auth/bloc/auth_bloc.dart';
import 'package:ethnocount/presentation/dashboard/bloc/dashboard_bloc.dart';
import 'package:ethnocount/presentation/exchange_rates/bloc/exchange_rate_bloc.dart';
import 'package:ethnocount/presentation/splash/boot_progress.dart';
import 'package:flutter_test/flutter_test.dart';

Branch _branch(String id) => Branch(
      id: id,
      name: 'Филиал $id',
      code: id.toUpperCase(),
      baseCurrency: 'USD',
      createdAt: DateTime(2026),
    );

BranchAccount _account(String id, String branchId) => BranchAccount(
      id: id,
      branchId: branchId,
      name: 'Касса',
      type: AccountType.values.first,
      currency: 'USD',
      createdAt: DateTime(2026),
    );

List<SplashStepStatus> _statuses(BootProgress p) =>
    p.steps.map((s) => s.status).toList();

void main() {
  late BootProgress progress;

  setUp(() {
    progress = BootProgress();
  });

  tearDown(() => progress.dispose());

  test('шаги и подписи по умолчанию', () {
    expect(progress.steps.map((s) => s.label), [
      'Сессия',
      'Курсы и филиалы',
      'Остатки',
    ]);
    expect(_statuses(progress), [
      SplashStepStatus.active,
      SplashStepStatus.pending,
      SplashStepStatus.pending,
    ]);
    expect(progress.isComplete, isFalse);
    expect(progress.issue, BootIssue.none);
  });

  test('без сессии загрузка завершается после шага «Сессия»', () {
    progress
      ..markInitRunning()
      ..markInitDone();
    expect(progress.isComplete, isFalse, reason: 'AuthBloc ещё не решил');
    progress.updateAuth(AuthStatus.unauthenticated);
    expect(progress.isComplete, isTrue);
    expect(progress.steps.first.status, SplashStepStatus.done);
  });

  test('с сессией ждём филиалы, курсы и остатки — без лишнего ожидания', () {
    progress
      ..markInitDone()
      ..updateAuth(AuthStatus.authenticated)
      ..updateDashboard(const DashboardState(status: DashboardStatus.loading));
    expect(_statuses(progress), [
      SplashStepStatus.done,
      SplashStepStatus.active,
      SplashStepStatus.active,
    ]);
    expect(progress.isComplete, isFalse);

    progress.updateRates(const ExchangeRateBlocState(isLoading: true));
    progress.updateDashboard(DashboardState(
      status: DashboardStatus.loaded,
      branches: [_branch('a')],
    ));
    expect(progress.steps[1].status, SplashStepStatus.active,
        reason: 'курсы ещё грузятся');

    progress.updateRates(const ExchangeRateBlocState(isLoading: false));
    expect(progress.steps[1].status, SplashStepStatus.done);
    expect(progress.steps[2].status, SplashStepStatus.active);
    expect(progress.isComplete, isFalse);

    progress.updateDashboard(DashboardState(
      status: DashboardStatus.loaded,
      branches: [_branch('a')],
      accountBalances: const {'acc-1': 0},
    ));
    expect(_statuses(progress), everyElement(SplashStepStatus.done));
    expect(progress.isComplete, isTrue);
  });

  test('блок курсов не создан экраном — его не ждём', () {
    progress
      ..markInitDone()
      ..updateAuth(AuthStatus.authenticated)
      ..updateDashboard(const DashboardState(status: DashboardStatus.loaded));
    expect(progress.isComplete, isTrue, reason: 'нет филиалов — нет остатков');
  });

  test('счета загружены и пусты — остатков не ждём', () {
    progress
      ..markInitDone()
      ..updateAuth(AuthStatus.authenticated)
      ..updateDashboard(DashboardState(
        status: DashboardStatus.loaded,
        branches: [_branch('a')],
      ));
    expect(progress.isComplete, isFalse);

    progress.updateDashboard(DashboardState(
      status: DashboardStatus.loaded,
      branches: [_branch('a')],
      branchAccounts: const {'a': <BranchAccount>[]},
    ));
    expect(progress.isComplete, isTrue);
  });

  test('счета есть, остатки ещё не пришли — ждём', () {
    progress
      ..markInitDone()
      ..updateAuth(AuthStatus.authenticated)
      ..updateDashboard(DashboardState(
        status: DashboardStatus.loaded,
        branches: [_branch('a')],
        branchAccounts: {
          'a': [_account('acc-1', 'a')],
        },
      ));
    expect(progress.isComplete, isFalse);
    expect(progress.steps[2].status, SplashStepStatus.active);
  });

  test('ошибка обзора → сеть, шаги данных помечены ошибкой', () {
    progress
      ..markInitDone()
      ..updateAuth(AuthStatus.authenticated)
      ..updateDashboard(const DashboardState(
        status: DashboardStatus.error,
        errorMessage: 'SocketException',
      ));
    expect(progress.issue, BootIssue.network);
    expect(progress.isComplete, isFalse);
    expect(progress.steps[1].status, SplashStepStatus.failed);
    expect(progress.steps[2].status, SplashStepStatus.failed);
  });

  test('ошибка подготовки: конфигурация (StateError) и прочее', () {
    progress.markInitFailed(StateError('Не задан SUPABASE_ANON_KEY.'));
    expect(progress.issue, BootIssue.config);
    expect(progress.steps.first.status, SplashStepStatus.failed);
    expect(describeBootError(progress.initError),
        contains('SUPABASE_ANON_KEY'));

    progress.markInitFailed(Exception('socket'));
    expect(progress.issue, BootIssue.failure);
    expect(describeBootError(progress.initError), contains('Повторить'));

    progress.markInitRunning();
    expect(progress.issue, BootIssue.none);
    expect(progress.steps.first.status, SplashStepStatus.active);
  });

  test('после finish() изменения блоков игнорируются', () {
    progress
      ..markInitDone()
      ..updateAuth(AuthStatus.authenticated)
      ..finish()
      ..updateDashboard(const DashboardState(status: DashboardStatus.error));
    expect(progress.isFinished, isTrue);
    expect(progress.issue, BootIssue.none);
  });

  test('слушатели уведомляются асинхронно и один раз за пачку изменений',
      () async {
    var calls = 0;
    progress.addListener(() => calls++);
    progress
      ..markInitRunning()
      ..markInitDone()
      ..updateAuth(AuthStatus.unauthenticated);
    expect(calls, 0);
    await Future<void>.delayed(Duration.zero);
    expect(calls, 1);
  });
}
