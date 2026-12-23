import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Supabase configuration.
///
/// Значения берутся из `--dart-define` (в CI/release — из GitHub Secrets
/// `SUPABASE_URL` / `SUPABASE_URLS` / `SUPABASE_ANON_KEY`). Раньше реальные
/// URL и anon-ключ стояли как `defaultValue` и ЗАШИВАЛИСЬ в каждый публичный
/// релизный бинарник, из-за чего ключ невозможно было ротировать без
/// пересборки всех платформ. Теперь:
///   • release-сборки берут значения только из --dart-define;
///   • dev-fallback ниже работает ТОЛЬКО в debug (ветка `kDebugMode`
///     вырезается AOT-компилятором), поэтому в release-бинарник не попадает;
///   • если в release ключ (или адрес на нативных платформах) не задан —
///     быстрый понятный отказ, а не молчаливый ship ключа.
///
/// Адрес сервера (INF-02, ТЗ 9.6):
///   • **Web** — same-origin: API живёт на том же хосте, что и страница
///     (Caddy на origin проксирует `/rest/v1`, `/auth/v1`, `/realtime/v1`…).
///     Включается, если `SUPABASE_URL` не задан (release) или задан как
///     `same-origin`. Тогда один и тот же билд работает и на `app.<домен>`,
///     и на `ru.<домен>` (через RU-релей), без пересборки.
///   • **Нативные платформы** — список эндпоинтов
///     `--dart-define=SUPABASE_URLS=https://ru.<домен>,https://app.<домен>`.
///     На старте все адреса параллельно проверяются `GET /auth/v1/health`
///     (таймаут 3 с) и выбирается первый живой по порядку списка. Если
///     задан только `SUPABASE_URL` — проверка не нужна, берётся он.
///
/// ⚠️ Перед следующим релизом задайте секреты `SUPABASE_URL` (или
/// `SUPABASE_URLS`) и `SUPABASE_ANON_KEY` в GitHub (Settings → Secrets and
/// variables → Actions), иначе release-сборка осознанно покажет ошибку
/// конфигурации на сплэше.
class SupabaseConfig {
  SupabaseConfig._();

  /// Значение `SUPABASE_URL`, включающее same-origin режим в вебе.
  static const String sameOriginToken = 'same-origin';

  /// Таймаут health-probe одного эндпоинта.
  static const Duration probeTimeout = Duration(seconds: 3);

  static const String _envUrl = String.fromEnvironment('SUPABASE_URL');
  static const String _envUrls = String.fromEnvironment('SUPABASE_URLS');
  static const String _envAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  // Dev-only fallback. Используется лишь в debug-сборках; в release ветка
  // kDebugMode мертва и вырезается, поэтому эти строки не зашиваются в
  // публичные бинарники. После ротации ключа обновите значения здесь для
  // локальной разработки (или перейдите на --dart-define-from-file).
  static const String _devUrl = 'https://cunnaewtyosokfkwyujt.supabase.co';
  static const String _devAnonKey =
      'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImN1bm5hZXd0eW9zb2tma3d5dWp0Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3NzU5MTcwMjUsImV4cCI6MjA5MTQ5MzAyNX0.ovMLJf_ZhTYeONwUTpkQEhX513VkFqHaaPz-qz_KiHk';

  static String? _resolvedUrl;

  /// Адрес Supabase.
  ///
  /// После [resolveUrl] — выбранный живой эндпоинт. До него — первый
  /// кандидат (синхронно, без сети), чтобы старые вызовы продолжали работать.
  static String get url => _resolvedUrl ?? candidateUrls.first;

  /// Эндпоинт, выбранный [resolveUrl] (null, если выбор ещё не делался).
  static String? get resolvedUrl => _resolvedUrl;

  /// Your Supabase anon (public) key.
  static String get anonKey => _envAnonKey.isNotEmpty
      ? _envAnonKey
      : (kDebugMode ? _devAnonKey : _missing('SUPABASE_ANON_KEY'));

  /// Ключ хранения сессии, не зависящий от выбранного эндпоинта.
  ///
  /// По умолчанию supabase_flutter строит ключ из хоста URL
  /// (`sb-<первая метка хоста>-auth-token`). При переключении
  /// `ru.<домен>` ↔ `app.<домен>` ключ бы менялся и пользователь терял
  /// сессию. Берём хост первого кандидата: для одного адреса ключ совпадает
  /// с прежним (существующие сессии сохраняются после обновления).
  static String get sessionStorageKey =>
      sessionStorageKeyFor(candidateUrls.first);

  /// Ключ хранения сессии для адреса [url] (формат supabase_flutter).
  @visibleForTesting
  static String sessionStorageKeyFor(String url) =>
      'sb-${Uri.parse(url).host.split('.').first}-auth-token';

  /// Кандидаты в порядке приоритета для текущей платформы и сборки.
  ///
  /// Бросает [StateError] в release, если адрес не задан там, где его
  /// нельзя вывести (нативные платформы).
  static List<String> get candidateUrls => buildCandidates(
        isWeb: kIsWeb,
        isDebug: kDebugMode,
        envUrl: _envUrl,
        envUrls: _envUrls,
        pageOrigin: kIsWeb ? Uri.base.origin : null,
        devUrl: _devUrl,
      );

  /// Выбирает рабочий эндпоинт и запоминает его в [url].
  ///
  /// Один кандидат (web same-origin или только `SUPABASE_URL`) — без сети.
  /// Несколько — параллельный health-probe, первый живой по порядку списка
  /// (см. [SupabaseEndpointSelector]). Ошибки конфигурации пробрасываются
  /// как [StateError].
  static Future<String> resolveUrl({
    http.Client? client,
    Duration timeout = probeTimeout,
  }) async {
    final candidates = candidateUrls;
    if (candidates.length == 1) {
      return _resolvedUrl = candidates.single;
    }
    final ownClient = client == null;
    final httpClient = client ?? http.Client();
    try {
      final selector = SupabaseEndpointSelector(
        client: httpClient,
        anonKey: anonKey,
        timeout: timeout,
      );
      return _resolvedUrl = await selector.select(candidates);
    } finally {
      if (ownClient) httpClient.close();
    }
  }

  /// Сбрасывает выбранный эндпоинт (повторный выбор при «Повторить»).
  @visibleForTesting
  static void resetResolvedUrl() => _resolvedUrl = null;

  /// Чистая логика выбора кандидатов (вынесена для тестов).
  ///
  /// * web: явный `SUPABASE_URL` (кроме [sameOriginToken]) → он; иначе
  ///   same-origin (`pageOrigin`); в debug без define — dev-проект, чтобы
  ///   `flutter run -d chrome` с локального dev-сервера продолжал работать.
  ///   `SUPABASE_URLS` в вебе не используется: веб всегда ходит на свой
  ///   origin (CORS, cookie, RU-релей прозрачен для страницы).
  /// * native: `SUPABASE_URLS` (порядок сохраняется) + `SUPABASE_URL`, если
  ///   его нет в списке; пусто → dev-проект в debug, [StateError] в release.
  @visibleForTesting
  static List<String> buildCandidates({
    required bool isWeb,
    required bool isDebug,
    required String envUrl,
    required String envUrls,
    required String? pageOrigin,
    required String devUrl,
  }) {
    final explicit = envUrl.trim();
    final wantsSameOrigin = explicit == sameOriginToken;

    if (isWeb) {
      if (explicit.isNotEmpty && !wantsSameOrigin) {
        return <String>[normalizeUrl(explicit)];
      }
      if (wantsSameOrigin || !isDebug) {
        if (pageOrigin == null || pageOrigin.isEmpty) {
          throw StateError('Не удалось определить адрес страницы для '
              'same-origin режима Supabase.');
        }
        return <String>[normalizeUrl(pageOrigin)];
      }
      return <String>[devUrl];
    }

    final list = parseUrlList(envUrls);
    if (explicit.isNotEmpty && !wantsSameOrigin) {
      final single = normalizeUrl(explicit);
      if (!list.contains(single)) list.add(single);
    }
    if (list.isNotEmpty) return list;
    if (isDebug) return <String>[devUrl];
    _missing('SUPABASE_URL');
  }

  /// Разбор `SUPABASE_URLS`: через запятую/пробел/перевод строки, без
  /// дублей, только http(s). Порядок сохраняется — он задаёт приоритет.
  @visibleForTesting
  static List<String> parseUrlList(String raw) {
    final result = <String>[];
    for (final part in raw.split(RegExp(r'[\s,;]+'))) {
      final value = part.trim();
      if (value.isEmpty) continue;
      final uri = Uri.tryParse(value);
      if (uri == null ||
          !(uri.scheme == 'https' || uri.scheme == 'http') ||
          uri.host.isEmpty) {
        throw StateError('Некорректный адрес в SUPABASE_URLS: "$value". '
            'Ожидается https://host[:port].');
      }
      final normalized = normalizeUrl(value);
      if (!result.contains(normalized)) result.add(normalized);
    }
    return result;
  }

  /// Убирает завершающие `/`, чтобы `<url>/auth/v1/...` не давал `//`.
  @visibleForTesting
  static String normalizeUrl(String value) {
    var v = value.trim();
    while (v.endsWith('/')) {
      v = v.substring(0, v.length - 1);
    }
    return v;
  }

  static Never _missing(String name) => throw StateError(
        'Не задан $name. Соберите релиз с '
        '--dart-define=$name=... (в CI — из GitHub Secrets).',
      );
}

/// Результат проверки одного эндпоинта.
enum EndpointHealth {
  /// `GET /auth/v1/health` ответил 2xx.
  healthy,

  /// Сервер ответил, но не 2xx (например, 401 от шлюза): хост доступен,
  /// но что-то настроено не так. Используется, если здоровых нет.
  reachable,

  /// Таймаут, сетевая ошибка или 5xx.
  down,
}

/// Выбор первого живого эндпоинта Supabase (INF-02).
///
/// Все кандидаты проверяются параллельно, поэтому общий худший случай —
/// один [timeout], а не сумма. Порядок списка — приоритет: если первый
/// здоров, ответы остальных не ждём.
class SupabaseEndpointSelector {
  SupabaseEndpointSelector({
    required this.client,
    required this.anonKey,
    this.timeout = SupabaseConfig.probeTimeout,
  });

  final http.Client client;
  final String anonKey;
  final Duration timeout;

  /// Первый [EndpointHealth.healthy] по порядку; если таких нет — первый
  /// [EndpointHealth.reachable]; если все недоступны — первый кандидат
  /// (клиент покажет ошибку сети и сможет повторить попытку).
  Future<String> select(List<String> candidates) async {
    if (candidates.isEmpty) {
      throw ArgumentError.value(candidates, 'candidates', 'пустой список');
    }
    if (candidates.length == 1) return candidates.single;

    final probes = <String, Future<EndpointHealth>>{
      for (final c in candidates) c: probe(c),
    };
    final results = <String, EndpointHealth>{};
    for (final c in candidates) {
      final health = await probes[c]!;
      if (health == EndpointHealth.healthy) return c;
      results[c] = health;
    }
    for (final c in candidates) {
      if (results[c] == EndpointHealth.reachable) return c;
    }
    return candidates.first;
  }

  /// `GET <baseUrl>/auth/v1/health` с заголовком `apikey` (шлюз Supabase
  /// без ключа отвечает 401).
  Future<EndpointHealth> probe(String baseUrl) async {
    try {
      final response = await client.get(
        Uri.parse('${SupabaseConfig.normalizeUrl(baseUrl)}/auth/v1/health'),
        headers: <String, String>{'apikey': anonKey},
      ).timeout(timeout);
      final code = response.statusCode;
      if (code >= 200 && code < 300) return EndpointHealth.healthy;
      if (code < 500) return EndpointHealth.reachable;
      return EndpointHealth.down;
    } catch (_) {
      return EndpointHealth.down;
    }
  }
}
