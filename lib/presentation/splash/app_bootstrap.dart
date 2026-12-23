import 'dart:async';

import 'package:flutter/material.dart';

import 'package:ethnocount/core/observability/error_reporter.dart';
import 'package:ethnocount/presentation/splash/boot_progress.dart';
import 'package:ethnocount/presentation/splash/brand_splash_view.dart';

/// Корень приложения на время холодного старта.
///
/// 1. Сразу (первым кадром) показывает сплэш — тот же фон и знак, что у
///    нативного сплэша и HTML-лоадера, поэтому стык незаметен, а ошибка
///    конфигурации/сети видна текстом, а не белым экраном.
/// 2. Выполняет [initialize] (выбор сервера, `Supabase.initialize`, DI).
/// 3. Строит приложение ([builder]) **под** сплэшем: роутер и redirect-логика
///    работают как обычно (вход → «Вход», сессия → «Обзор»), а сплэш
///    закрывает экран, пока [BootProgress] не сообщит, что реальные шаги
///    «Сессия → Курсы и филиалы → Остатки» выполнены.
///
/// Без искусственной задержки: решено быстрее 300 мс — сплэш убирается
/// мгновенно, иначе — затухание 200 мс. Через [slowAfter] (8 с) без
/// результата — текст про сеть, «Повторить» и «Продолжить» (открыть
/// приложение с тем, что успело загрузиться).
class AppBootstrap extends StatefulWidget {
  const AppBootstrap({
    super.key,
    required this.progress,
    required this.initialize,
    required this.builder,
    this.slowAfter = const Duration(seconds: 8),
  });

  /// Модель прогресса (её же наполняет [BootBlocObserver]).
  final BootProgress progress;

  /// Подготовка до запуска приложения. Должна быть идемпотентной:
  /// «Повторить» вызывает её снова после ошибки.
  final Future<void> Function() initialize;

  /// Строит приложение после успешной подготовки.
  final WidgetBuilder builder;

  /// Через сколько показывать «Медленное соединение».
  final Duration slowAfter;

  /// Порог «быстрого» старта, при котором сплэш убирается без анимации.
  static const Duration instantThreshold = Duration(milliseconds: 300);

  /// Длительность затухания сплэша.
  static const Duration fadeDuration = Duration(milliseconds: 200);

  @override
  State<AppBootstrap> createState() => _AppBootstrapState();
}

class _AppBootstrapState extends State<AppBootstrap> {
  final Stopwatch _sinceStart = Stopwatch();
  Timer? _slowTimer;
  Timer? _fadeTimer;

  bool _appBuilt = false;
  bool _overlayVisible = true;
  bool _fading = false;
  bool _slow = false;
  bool _initInFlight = false;

  BootProgress get _progress => widget.progress;

  @override
  void initState() {
    super.initState();
    _sinceStart.start();
    _progress.addListener(_onProgress);
    _runInitialize();
  }

  @override
  void dispose() {
    _progress.removeListener(_onProgress);
    _slowTimer?.cancel();
    _fadeTimer?.cancel();
    super.dispose();
  }

  void _restartSlowTimer() {
    _slowTimer?.cancel();
    _slowTimer = Timer(widget.slowAfter, () {
      if (!mounted || !_overlayVisible) return;
      setState(() => _slow = true);
    });
  }

  Future<void> _runInitialize() async {
    if (_initInFlight) return;
    _initInFlight = true;
    _restartSlowTimer();
    _progress.markInitRunning();
    try {
      await widget.initialize();
      if (!mounted) return;
      _progress.markInitDone();
      setState(() => _appBuilt = true);
    } catch (error, stack) {
      ErrorReporter.report(error, stack, context: 'AppBootstrap.initialize');
      if (!mounted) return;
      _slowTimer?.cancel();
      _progress.markInitFailed(error);
      setState(() {});
    } finally {
      _initInFlight = false;
    }
  }

  void _onProgress() {
    if (!mounted || !_overlayVisible || _fading) return;
    if (_appBuilt && _progress.isComplete) {
      _dismiss();
      return;
    }
    if (_progress.issue != BootIssue.none) _slowTimer?.cancel();
    setState(() {});
  }

  void _dismiss() {
    _slowTimer?.cancel();
    _progress.finish();
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reducedMotion || _sinceStart.elapsed < AppBootstrap.instantThreshold) {
      setState(() => _overlayVisible = false);
      return;
    }
    setState(() => _fading = true);
    _fadeTimer = Timer(AppBootstrap.fadeDuration, () {
      if (mounted) setState(() => _overlayVisible = false);
    });
  }

  void _retry() {
    setState(() => _slow = false);
    if (_progress.initPhase == BootInitPhase.failed) {
      _runInitialize();
      return;
    }
    _restartSlowTimer();
    _progress.retry();
  }

  @override
  Widget build(BuildContext context) {
    final overlayActive = _overlayVisible && !_fading;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_appBuilt)
            KeyedSubtree(
              key: const ValueKey<String>('app'),
              child: ExcludeSemantics(
                excluding: overlayActive,
                child: BootProgressScope(
                  progress: _progress,
                  child: Builder(builder: widget.builder),
                ),
              ),
            ),
          if (_overlayVisible)
            KeyedSubtree(
              key: const ValueKey<String>('boot-splash'),
              child: IgnorePointer(
                ignoring: _fading,
                child: AnimatedOpacity(
                  opacity: _fading ? 0 : 1,
                  duration: AppBootstrap.fadeDuration,
                  child: _buildSplash(),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSplash() {
    final issue = _progress.issue;
    String? message;
    var tone = SplashMessageTone.info;
    VoidCallback? onRetry;
    VoidCallback? onContinue;
    var busy = true;

    switch (issue) {
      case BootIssue.config:
        message = describeBootError(_progress.initError);
        tone = SplashMessageTone.error;
        onRetry = _retry;
        busy = _initInFlight;
      case BootIssue.failure:
        message = describeBootError(_progress.initError);
        tone = SplashMessageTone.error;
        onRetry = _retry;
        busy = _initInFlight;
      case BootIssue.network:
        final host = bootServerHint();
        message = 'Нет соединения с сервером'
            '${host.isEmpty ? '' : ' ($host)'}. '
            'Денежные операции без связи недоступны.';
        tone = SplashMessageTone.error;
        onRetry = _retry;
        onContinue = _appBuilt ? _dismiss : null;
        busy = false;
      case BootIssue.none:
        if (_slow) {
          message = 'Медленное соединение — загрузка занимает больше '
              'обычного. Проверьте интернет или нажмите «Повторить».';
          tone = SplashMessageTone.warning;
          onRetry = _retry;
          onContinue = _appBuilt ? _dismiss : null;
        }
    }

    // Сплэш живёт вне MaterialApp: свои Shortcuts/Actions, чтобы кнопки
    // нажимались с клавиатуры (Enter/Space), как в остальном приложении.
    return Shortcuts(
      shortcuts: WidgetsApp.defaultShortcuts,
      child: Actions(
        actions: WidgetsApp.defaultActions,
        child: FocusTraversalGroup(
          child: BrandSplashView(
            steps: _progress.steps,
            message: message,
            messageTone: tone,
            busy: busy,
            onRetry: onRetry,
            onContinue: onContinue,
          ),
        ),
      ),
    );
  }
}
