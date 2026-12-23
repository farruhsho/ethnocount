import 'package:ethnocount/presentation/auth/bloc/auth_bloc.dart';
import 'package:ethnocount/presentation/dashboard/bloc/dashboard_bloc.dart';
import 'package:ethnocount/presentation/splash/app_bootstrap.dart';
import 'package:ethnocount/presentation/splash/boot_progress.dart';
import 'package:ethnocount/presentation/splash/brand_splash_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

const _appKey = Key('the-app');

Widget _app(BuildContext context) => const Directionality(
      textDirection: TextDirection.ltr,
      child: Text('app', key: _appKey),
    );

void main() {
  setUpAll(() {
    // Шрифты — только из бандла (как в main.dart): без сетевых запросов.
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  late BootProgress progress;
  setUp(() => progress = BootProgress());
  tearDown(() => progress.dispose());

  testWidgets('сплэш — первый кадр; приложение строится под ним и '
      'открывается, когда шаги выполнены', (tester) async {
    var calls = 0;
    await tester.pumpWidget(AppBootstrap(
      progress: progress,
      initialize: () async => calls++,
      builder: _app,
    ));
    expect(find.byType(BrandSplashView), findsOneWidget);
    expect(find.text('Сессия'), findsOneWidget);

    await tester.pump();
    expect(calls, 1);
    expect(find.byKey(_appKey), findsOneWidget, reason: 'строится под сплэшем');
    expect(find.byType(BrandSplashView), findsOneWidget,
        reason: 'сессия ещё не проверена');

    progress.updateAuth(AuthStatus.authenticated);
    progress.updateDashboard(const DashboardState(status: DashboardStatus.loaded));
    await tester.pump();
    await tester.pump(AppBootstrap.fadeDuration);
    await tester.pump();
    expect(find.byType(BrandSplashView), findsNothing);
    expect(find.byKey(_appKey), findsOneWidget);
  });

  testWidgets('ошибка подготовки: текст и «Повторить» повторяет initialize',
      (tester) async {
    var attempt = 0;
    await tester.pumpWidget(AppBootstrap(
      progress: progress,
      initialize: () async {
        attempt++;
        if (attempt == 1) throw StateError('Не задан SUPABASE_ANON_KEY.');
      },
      builder: _app,
    ));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('SUPABASE_ANON_KEY'), findsOneWidget);
    expect(find.byKey(_appKey), findsNothing);

    await tester.tap(find.text('Повторить'));
    await tester.pump();
    await tester.pump();
    expect(attempt, 2);
    expect(find.byKey(_appKey), findsOneWidget);
    expect(find.textContaining('SUPABASE_ANON_KEY'), findsNothing);
  });

  testWidgets('через 8 с без результата — про сеть, «Повторить» и '
      '«Продолжить»', (tester) async {
    await tester.pumpWidget(AppBootstrap(
      progress: progress,
      initialize: () async {},
      builder: _app,
    ));
    await tester.pump();
    progress.updateAuth(AuthStatus.authenticated);
    await tester.pump();
    expect(find.text('Повторить'), findsNothing);

    await tester.pump(const Duration(seconds: 8));
    expect(find.textContaining('Медленное соединение'), findsOneWidget);
    expect(find.text('Повторить'), findsOneWidget);

    await tester.tap(find.text('Продолжить'));
    await tester.pump();
    await tester.pump(AppBootstrap.fadeDuration);
    await tester.pump();
    expect(find.byType(BrandSplashView), findsNothing);
    expect(progress.isFinished, isTrue);
  });

  testWidgets('ошибка загрузки данных — сообщение о сети без ожидания 8 с',
      (tester) async {
    await tester.pumpWidget(AppBootstrap(
      progress: progress,
      initialize: () async {},
      builder: _app,
    ));
    await tester.pump();
    progress
      ..updateAuth(AuthStatus.authenticated)
      ..updateDashboard(const DashboardState(status: DashboardStatus.error));
    await tester.pump();
    expect(find.textContaining('Нет соединения с сервером'), findsOneWidget);
    expect(find.text('Повторить'), findsOneWidget);
    expect(find.text('Продолжить'), findsOneWidget);
  });
}
