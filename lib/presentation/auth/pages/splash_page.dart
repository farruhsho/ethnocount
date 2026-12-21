import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:ethnocount/presentation/auth/bloc/auth_bloc.dart';
import 'package:ethnocount/presentation/splash/boot_progress.dart';
import 'package:ethnocount/presentation/splash/brand_splash_view.dart';

/// Маршрут `/splash` — начальный экран роутера.
///
/// Выглядит так же, как сплэш холодного старта (`AppBootstrap`): фон-константа
/// `#0A0E17`, знак 96×96 в центре, реальные шаги загрузки. Обычно его
/// закрывает сплэш `AppBootstrap`, но если роутер задержался здесь (сеть,
/// пользователь нажал «Продолжить»), экран остаётся рабочим: статус сессии
/// берётся из [AuthBloc], через 8 с — «Повторить» (`AuthCheckRequested`).
///
/// Навигация после решения о входе — в GoRouter redirect (без изменений),
/// поэтому экран не задерживает пользователя искусственно.
class SplashPage extends StatefulWidget {
  const SplashPage({super.key});

  /// Через сколько предлагать «Повторить».
  static const Duration slowAfter = Duration(seconds: 8);

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage> {
  Timer? _slowTimer;
  bool _slow = false;

  @override
  void initState() {
    super.initState();
    _startTimer();
  }

  void _startTimer() {
    _slowTimer?.cancel();
    _slowTimer = Timer(SplashPage.slowAfter, () {
      if (mounted) setState(() => _slow = true);
    });
  }

  @override
  void dispose() {
    _slowTimer?.cancel();
    super.dispose();
  }

  void _retry() {
    setState(() => _slow = false);
    _startTimer();
    context.read<AuthBloc>().add(const AuthCheckRequested());
    BootProgressScope.maybeOf(context)?.retry();
  }

  @override
  Widget build(BuildContext context) {
    final authStatus = context.select<AuthBloc, AuthStatus>((b) => b.state.status);
    final progress = BootProgressScope.maybeOf(context);
    final steps = _steps(authStatus, progress);
    final failed = authStatus == AuthStatus.error;

    String? message;
    var tone = SplashMessageTone.info;
    if (failed) {
      message = 'Нет соединения с сервером. Проверьте интернет и нажмите '
          '«Повторить».';
      tone = SplashMessageTone.error;
    } else if (_slow) {
      message = 'Медленное соединение — загрузка занимает больше обычного. '
          'Проверьте интернет или нажмите «Повторить».';
      tone = SplashMessageTone.warning;
    }

    return Scaffold(
      body: BrandSplashView(
        steps: steps,
        message: message,
        messageTone: tone,
        busy: !failed,
        onRetry: failed || _slow ? _retry : null,
      ),
    );
  }

  List<SplashStep> _steps(AuthStatus status, BootProgress? progress) {
    final resolved = status == AuthStatus.authenticated ||
        status == AuthStatus.unauthenticated;
    final session = status == AuthStatus.error
        ? SplashStepStatus.failed
        : resolved
            ? SplashStepStatus.done
            : SplashStepStatus.active;
    if (progress != null && session == SplashStepStatus.done) {
      // Шаги данных — из общего прогресса холодного старта.
      final fromBoot = progress.steps;
      return <SplashStep>[
        SplashStep(BootProgress.stepSession, session),
        ...fromBoot.skip(1),
      ];
    }
    return <SplashStep>[
      SplashStep(BootProgress.stepSession, session),
      const SplashStep(
        BootProgress.stepRatesAndBranches,
        SplashStepStatus.pending,
      ),
      const SplashStep(BootProgress.stepBalances, SplashStepStatus.pending),
    ];
  }
}
