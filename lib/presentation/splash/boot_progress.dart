import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:ethnocount/core/supabase/supabase_config.dart';
import 'package:ethnocount/presentation/auth/bloc/auth_bloc.dart';
import 'package:ethnocount/presentation/dashboard/bloc/dashboard_bloc.dart';
import 'package:ethnocount/presentation/exchange_rates/bloc/exchange_rate_bloc.dart';

/// Состояние шага загрузки на сплэше.
enum SplashStepStatus { pending, active, done, failed }

/// Шаг загрузки, показываемый на сплэше.
@immutable
class SplashStep {
  const SplashStep(this.label, this.status);

  final String label;
  final SplashStepStatus status;

  @override
  bool operator ==(Object other) =>
      other is SplashStep && other.label == label && other.status == status;

  @override
  int get hashCode => Object.hash(label, status);

  @override
  String toString() => 'SplashStep($label, ${status.name})';
}

/// Почему загрузка не завершилась.
enum BootIssue {
  /// Всё идёт штатно.
  none,

  /// Сервер не ответил / ошибка загрузки данных.
  network,

  /// Сборка без адреса сервера или ключа (`--dart-define`).
  config,

  /// Прочая ошибка инициализации (до запуска приложения).
  failure,
}

/// Фаза подготовки до `runApp` основного приложения.
enum BootInitPhase { pending, running, done, failed }

/// Реальный прогресс холодного старта: «Сессия → Курсы и филиалы → Остатки».
///
/// Источник данных — фактические состояния блоков ([AuthBloc],
/// [DashboardBloc], [ExchangeRateBloc]), которые приходят через
/// [BootBlocObserver]. Никаких искусственных задержек: шаг закрывается,
/// когда данные действительно получены.
///
/// * «Сессия» — подготовка (выбор сервера, `Supabase.initialize`,
///   восстановление сессии, DI) и решение [AuthBloc].
/// * «Курсы и филиалы» — филиалы из [DashboardBloc] и, если блок курсов
///   создан экраном, первая загрузка [ExchangeRateBloc].
/// * «Остатки» — первые остатки счетов (или явное «счетов нет»).
///
/// Без входа (нет сессии) загрузка завершается сразу после шага «Сессия»:
/// следующий экран — «Вход».
class BootProgress extends ChangeNotifier {
  BootProgress();

  static const String stepSession = 'Сессия';
  static const String stepRatesAndBranches = 'Курсы и филиалы';
  static const String stepBalances = 'Остатки';

  BootInitPhase _initPhase = BootInitPhase.pending;
  Object? _initError;

  AuthStatus? _authStatus;
  DashboardState? _dashboard;
  bool _ratesCreated = false;
  bool _ratesSettled = false;
  bool _ratesSawLoading = false;

  AuthBloc? _authBloc;
  DashboardBloc? _dashboardBloc;
  ExchangeRateBloc? _ratesBloc;

  bool _finished = false;
  bool _notifyScheduled = false;

  // ─── Фаза подготовки (вызывает AppBootstrap) ───

  BootInitPhase get initPhase => _initPhase;

  /// Ошибка подготовки (если [initPhase] == failed).
  Object? get initError => _initError;

  void markInitRunning() {
    _initPhase = BootInitPhase.running;
    _initError = null;
    _scheduleNotify();
  }

  void markInitDone() {
    _initPhase = BootInitPhase.done;
    _scheduleNotify();
  }

  void markInitFailed(Object error) {
    _initPhase = BootInitPhase.failed;
    _initError = error;
    _scheduleNotify();
  }

  /// Загрузка завершена (или пользователь нажал «Продолжить»): дальнейшие
  /// изменения блоков сплэш не интересуют.
  void finish() {
    _finished = true;
  }

  bool get isFinished => _finished;

  // ─── Наблюдение за блоками ───

  /// Регистрирует созданный блок (вызывается из [BootBlocObserver.onCreate]).
  void attach(Object bloc) {
    if (_finished) return;
    if (bloc is AuthBloc) {
      _authBloc = bloc;
      _applyAuth(bloc.state.status);
    } else if (bloc is DashboardBloc) {
      _dashboardBloc = bloc;
      _dashboard = bloc.state;
    } else if (bloc is ExchangeRateBloc) {
      _ratesBloc = bloc;
      _ratesCreated = true;
      _applyRates(bloc.state);
    } else {
      return;
    }
    _scheduleNotify();
  }

  /// Блок закрыт — повтор через него больше невозможен.
  void detach(Object bloc) {
    if (identical(bloc, _authBloc)) _authBloc = null;
    if (identical(bloc, _dashboardBloc)) _dashboardBloc = null;
    if (identical(bloc, _ratesBloc)) _ratesBloc = null;
  }

  /// Новое состояние блока (вызывается из [BootBlocObserver.onChange]).
  void observe(Object bloc, Object? state) {
    if (_finished) return;
    if (state is AuthState) {
      _applyAuth(state.status);
    } else if (state is DashboardState) {
      _dashboard = state;
    } else if (state is ExchangeRateBlocState) {
      _ratesCreated = true;
      _applyRates(state);
    } else {
      return;
    }
    _scheduleNotify();
  }

  /// Прямое обновление статуса сессии (тесты, SplashPage без наблюдателя).
  void updateAuth(AuthStatus status) {
    if (_finished) return;
    _applyAuth(status);
    _scheduleNotify();
  }

  /// Прямое обновление состояния обзора (тесты).
  void updateDashboard(DashboardState state) {
    if (_finished) return;
    _dashboard = state;
    _scheduleNotify();
  }

  /// Прямое обновление состояния курсов (тесты).
  void updateRates(ExchangeRateBlocState state) {
    if (_finished) return;
    _ratesCreated = true;
    _applyRates(state);
    _scheduleNotify();
  }

  void _applyAuth(AuthStatus status) {
    _authStatus = status;
  }

  void _applyRates(ExchangeRateBlocState state) {
    if (state.isLoading) {
      _ratesSawLoading = true;
      return;
    }
    if (_ratesSawLoading || state.rates.isNotEmpty) {
      _ratesSettled = true;
    }
  }

  // ─── Производные ───

  bool get _authResolved =>
      _authStatus == AuthStatus.authenticated ||
      _authStatus == AuthStatus.unauthenticated ||
      _authStatus == AuthStatus.error;

  bool get _signedIn => _authStatus == AuthStatus.authenticated;

  bool get _dashboardFailed => _dashboard?.status == DashboardStatus.error;

  bool get _branchesLoaded => _dashboard?.status == DashboardStatus.loaded;

  bool get _ratesDone => !_ratesCreated || _ratesSettled;

  bool get _balancesLoaded {
    final d = _dashboard;
    if (d == null || d.status != DashboardStatus.loaded) return false;
    if (d.branches.isEmpty) return true;
    if (d.accountBalances.isNotEmpty || d.balanceStreamError != null) {
      return true;
    }
    // Счета загружены, но их нет — остатков ждать не нужно.
    return d.branchAccounts.isNotEmpty &&
        d.branchAccounts.values.every((accounts) => accounts.isEmpty);
  }

  /// Шаги для отображения.
  List<SplashStep> get steps {
    final SplashStepStatus session;
    if (_initPhase == BootInitPhase.failed) {
      session = SplashStepStatus.failed;
    } else if (_initPhase == BootInitPhase.done && _authResolved) {
      session = SplashStepStatus.done;
    } else {
      session = SplashStepStatus.active;
    }

    var rates = SplashStepStatus.pending;
    var balances = SplashStepStatus.pending;
    if (session == SplashStepStatus.done && _signedIn) {
      if (_dashboardFailed) {
        rates = _branchesLoaded && _ratesDone
            ? SplashStepStatus.done
            : SplashStepStatus.failed;
        balances = SplashStepStatus.failed;
      } else {
        rates = _branchesLoaded && _ratesDone
            ? SplashStepStatus.done
            : SplashStepStatus.active;
        balances =
            _balancesLoaded ? SplashStepStatus.done : SplashStepStatus.active;
      }
    }
    return <SplashStep>[
      SplashStep(stepSession, session),
      SplashStep(stepRatesAndBranches, rates),
      SplashStep(stepBalances, balances),
    ];
  }

  /// Можно убирать сплэш: вход не нужен/не выполнен или данные загружены.
  bool get isComplete {
    if (_initPhase != BootInitPhase.done || !_authResolved) return false;
    if (!_signedIn) return true;
    return !_dashboardFailed && _branchesLoaded && _ratesDone && _balancesLoaded;
  }

  /// Текущая проблема (для текста на сплэше).
  BootIssue get issue {
    if (_initPhase == BootInitPhase.failed) {
      return _initError is StateError ? BootIssue.config : BootIssue.failure;
    }
    if (_signedIn && _dashboardFailed) return BootIssue.network;
    return BootIssue.none;
  }

  /// Повторяет незавершённые шаги через их блоки.
  ///
  /// Подготовку до `runApp` повторяет AppBootstrap (там нужен повторный
  /// вызов инициализации), здесь — только шаги, принадлежащие блокам.
  void retry() {
    if (_initPhase != BootInitPhase.done) return;
    if (!_authResolved) {
      _authBloc?.add(const AuthCheckRequested());
      return;
    }
    if (!_signedIn) return;
    final dashboard = _dashboardBloc;
    if (dashboard != null && (!_branchesLoaded || !_balancesLoaded)) {
      dashboard.add(const DashboardStarted());
    }
    if (_ratesCreated && !_ratesSettled) {
      _ratesSawLoading = false;
      _ratesBloc?.add(const ExchangeRateLoadRequested());
    }
  }

  // Уведомления приходят из BlocObserver, в том числе во время build
  // (ленивое создание блоков в BlocProvider). Откладываем на микрозадачу,
  // чтобы слушатели не вызывали setState посреди сборки дерева.
  void _scheduleNotify() {
    if (_notifyScheduled) return;
    _notifyScheduled = true;
    scheduleMicrotask(() {
      _notifyScheduled = false;
      if (_disposed) return;
      notifyListeners();
    });
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Текст для пользователя по ошибке подготовки (без технических деталей,
/// кроме ошибок конфигурации сборки — их видит администратор).
String describeBootError(Object? error) {
  if (error is StateError) {
    return 'Приложение собрано без настроек сервера. ${error.message}';
  }
  return 'Не удалось подключиться к серверу. Проверьте интернет и нажмите '
      '«Повторить».';
}

/// [BlocObserver], передающий состояния нужных блоков в [BootProgress].
///
/// Только читает состояния и не меняет поведение блоков. Если в приложении
/// появится свой наблюдатель — объедините их через `MultiBlocObserver`.
class BootBlocObserver extends BlocObserver {
  BootBlocObserver(this.progress);

  final BootProgress progress;

  @override
  void onCreate(BlocBase<dynamic> bloc) {
    super.onCreate(bloc);
    progress.attach(bloc);
  }

  @override
  void onChange(BlocBase<dynamic> bloc, Change<dynamic> change) {
    super.onChange(bloc, change);
    progress.observe(bloc, change.nextState);
  }

  @override
  void onClose(BlocBase<dynamic> bloc) {
    super.onClose(bloc);
    progress.detach(bloc);
  }
}

/// Делает [BootProgress] доступным экранам (например, `SplashPage`).
class BootProgressScope extends InheritedNotifier<BootProgress> {
  const BootProgressScope({
    super.key,
    required BootProgress progress,
    required super.child,
  }) : super(notifier: progress);

  /// Ближайший [BootProgress] с подпиской на изменения, если он есть.
  static BootProgress? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BootProgressScope>()?.notifier;
}

/// Короткое описание выбранного сервера для экрана ошибки (без ключей).
String bootServerHint() {
  try {
    final url = SupabaseConfig.resolvedUrl ?? SupabaseConfig.url;
    return Uri.parse(url).host;
  } catch (_) {
    return '';
  }
}
