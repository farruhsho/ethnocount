import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:ethnocount/core/supabase/supabase_config.dart';
import 'package:ethnocount/core/di/injection.dart';
import 'package:ethnocount/core/observability/error_reporter.dart';
import 'package:ethnocount/core/routing/route_persistence.dart';
import 'package:ethnocount/presentation/splash/app_bootstrap.dart';
import 'package:ethnocount/presentation/splash/boot_progress.dart';
import 'package:ethnocount/app.dart';

void main() {
  // Единая зона перехвата необработанных ошибок. Без неё (как было раньше)
  // упавшая денежная операция уходила в тишину — в проде нет способа узнать,
  // что у бухгалтера падает выдача/конвертация. Теперь все ошибки —
  // framework (FlutterError), платформенные (PlatformDispatcher) и из async
  // зон — сходятся в ErrorReporter (лог сейчас, Sentry/Crashlytics при DSN).
  runZonedGuarded(() {
    WidgetsFlutterBinding.ensureInitialized();

    FlutterError.onError = (FlutterErrorDetails details) {
      FlutterError.presentError(details);
      ErrorReporter.report(
        details.exception,
        details.stack,
        context: 'FlutterError',
      );
    };
    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      ErrorReporter.report(error, stack, context: 'PlatformDispatcher');
      return true;
    };

    // Шрифты только из бандла (assets/google_fonts, OFL): fonts.gstatic.com
    // недоступен при блокировках в РФ/КНР и в режиме «белых списков».
    GoogleFonts.config.allowRuntimeFetching = false;
    LicenseRegistry.addLicense(_bundledFontLicenses);

    // Реальный прогресс старта для сплэша: наблюдатель только читает
    // состояния AuthBloc / DashboardBloc / ExchangeRateBloc.
    final progress = BootProgress();
    Bloc.observer = BootBlocObserver(progress);

    // Сплэш — первым кадром (тот же фон и знак, что у нативного сплэша и
    // HTML-лоадера). Подготовка идёт под ним; ошибка конфигурации или сети
    // показывается текстом с «Повторить», а не белым экраном.
    runApp(AppBootstrap(
      progress: progress,
      initialize: _initialize,
      builder: (_) => const EthnoCountApp(),
    ));
  }, (Object error, StackTrace stack) {
    ErrorReporter.report(error, stack, context: 'runZonedGuarded');
  });
}

bool _localeReady = false;
bool _supabaseReady = false;
bool _dependenciesReady = false;

/// Подготовка до запуска приложения. Идемпотентна: «Повторить» на сплэше
/// вызывает её снова и выполняет только незавершённые шаги.
Future<void> _initialize() async {
  if (!_localeReady) {
    // Russian-locale month/day names for DateFormat.
    await initializeDateFormatting('ru');
    final prefs = await SharedPreferences.getInstance();
    RoutePersistence.prime(prefs);
    _localeReady = true;
  }

  if (!_supabaseReady) {
    // Web — same-origin; desktop/Android — первый живой из SUPABASE_URLS
    // (health-probe 3 с). В release без адреса/ключа — StateError, который
    // сплэш покажет как ошибку конфигурации.
    final url = await SupabaseConfig.resolveUrl();
    await Supabase.initialize(
      url: url,
      anonKey: SupabaseConfig.anonKey,
      authOptions: FlutterAuthClientOptions(
        // Ключ сессии не зависит от выбранного эндпоинта (ru ↔ app).
        localStorage: SharedPreferencesLocalStorage(
          persistSessionKey: SupabaseConfig.sessionStorageKey,
        ),
      ),
    );
    _supabaseReady = true;
  }

  if (!_dependenciesReady) {
    try {
      await initDependencies();
    } catch (_) {
      // Частичная регистрация не даст повторить попытку (get_it запрещает
      // дубли) — очищаем контейнер перед следующим «Повторить».
      await sl.reset();
      rethrow;
    }
    _dependenciesReady = true;
  }
}

/// Лицензии встроенных шрифтов (Inter, JetBrains Mono — SIL OFL 1.1) для
/// экрана «Лицензии».
Stream<LicenseEntry> _bundledFontLicenses() async* {
  final text = await rootBundle.loadString('assets/google_fonts/OFL.txt');
  yield LicenseEntryWithLineBreaks(
    const <String>['Inter', 'JetBrains Mono'],
    text,
  );
}
