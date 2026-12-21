import 'package:ethnocount/core/supabase/supabase_config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _dev = 'https://dev-project.supabase.co';

void main() {
  group('SupabaseConfig.buildCandidates — web', () {
    test('release без SUPABASE_URL → same-origin', () {
      expect(
        SupabaseConfig.buildCandidates(
          isWeb: true,
          isDebug: false,
          envUrl: '',
          envUrls: '',
          pageOrigin: 'https://app.ethno.kg',
          devUrl: _dev,
        ),
        ['https://app.ethno.kg'],
      );
    });

    test('SUPABASE_URL=same-origin работает и в debug', () {
      expect(
        SupabaseConfig.buildCandidates(
          isWeb: true,
          isDebug: true,
          envUrl: 'same-origin',
          envUrls: '',
          pageOrigin: 'https://ru.ethno.kg',
          devUrl: _dev,
        ),
        ['https://ru.ethno.kg'],
      );
    });

    test('явный SUPABASE_URL важнее same-origin, хвостовой / убирается', () {
      expect(
        SupabaseConfig.buildCandidates(
          isWeb: true,
          isDebug: false,
          envUrl: 'https://api.ethno.kg/',
          envUrls: 'https://a.ethno.kg',
          pageOrigin: 'https://app.ethno.kg',
          devUrl: _dev,
        ),
        ['https://api.ethno.kg'],
      );
    });

    test('debug без define → dev-проект (flutter run -d chrome)', () {
      expect(
        SupabaseConfig.buildCandidates(
          isWeb: true,
          isDebug: true,
          envUrl: '',
          envUrls: '',
          pageOrigin: 'http://localhost:5000',
          devUrl: _dev,
        ),
        [_dev],
      );
    });
  });

  group('SupabaseConfig.buildCandidates — native', () {
    test('SUPABASE_URLS: порядок сохраняется, дубли убираются', () {
      expect(
        SupabaseConfig.buildCandidates(
          isWeb: false,
          isDebug: false,
          envUrl: '',
          envUrls: 'https://ru.ethno.kg, https://app.ethno.kg/,https://ru.ethno.kg',
          pageOrigin: null,
          devUrl: _dev,
        ),
        ['https://ru.ethno.kg', 'https://app.ethno.kg'],
      );
    });

    test('SUPABASE_URL добавляется в конец списка, если его там нет', () {
      expect(
        SupabaseConfig.buildCandidates(
          isWeb: false,
          isDebug: false,
          envUrl: 'https://app.ethno.kg',
          envUrls: 'https://ru.ethno.kg',
          pageOrigin: null,
          devUrl: _dev,
        ),
        ['https://ru.ethno.kg', 'https://app.ethno.kg'],
      );
    });

    test('release без адреса → StateError (fail-fast)', () {
      expect(
        () => SupabaseConfig.buildCandidates(
          isWeb: false,
          isDebug: false,
          envUrl: '',
          envUrls: '',
          pageOrigin: null,
          devUrl: _dev,
        ),
        throwsStateError,
      );
    });

    test('same-origin на нативной платформе не подходит → StateError', () {
      expect(
        () => SupabaseConfig.buildCandidates(
          isWeb: false,
          isDebug: false,
          envUrl: 'same-origin',
          envUrls: '',
          pageOrigin: null,
          devUrl: _dev,
        ),
        throwsStateError,
      );
    });

    test('debug без адреса → dev-проект', () {
      expect(
        SupabaseConfig.buildCandidates(
          isWeb: false,
          isDebug: true,
          envUrl: '',
          envUrls: '',
          pageOrigin: null,
          devUrl: _dev,
        ),
        [_dev],
      );
    });

    test('некорректный адрес в списке → StateError', () {
      expect(
        () => SupabaseConfig.parseUrlList('ru.ethno.kg'),
        throwsStateError,
      );
      expect(
        () => SupabaseConfig.parseUrlList('ftp://ru.ethno.kg'),
        throwsStateError,
      );
    });
  });

  test('ключ сессии не зависит от выбранного эндпоинта и совместим со старым',
      () {
    expect(
      SupabaseConfig.sessionStorageKeyFor(
        'https://cunnaewtyosokfkwyujt.supabase.co',
      ),
      'sb-cunnaewtyosokfkwyujt-auth-token',
    );
    expect(
      SupabaseConfig.sessionStorageKeyFor('https://ru.ethno.kg'),
      'sb-ru-auth-token',
    );
  });

  group('SupabaseEndpointSelector', () {
    MockClient client(Map<String, Object> byHost, {List<Uri>? seen}) {
      return MockClient((request) async {
        seen?.add(request.url);
        expect(request.url.path, '/auth/v1/health');
        expect(request.headers['apikey'], 'anon');
        final behaviour = byHost[request.url.host];
        if (behaviour is int) return http.Response('{}', behaviour);
        if (behaviour is Duration) {
          await Future<void>.delayed(behaviour);
          return http.Response('{}', 200);
        }
        throw http.ClientException('connection refused', request.url);
      });
    }

    test('первый живой по порядку списка', () async {
      final selector = SupabaseEndpointSelector(
        client: client({'ru.ethno.kg': 200, 'app.ethno.kg': 200}),
        anonKey: 'anon',
      );
      expect(
        await selector.select(['https://ru.ethno.kg', 'https://app.ethno.kg']),
        'https://ru.ethno.kg',
      );
    });

    test('недоступный первый (сеть/5xx) → следующий живой', () async {
      final selector = SupabaseEndpointSelector(
        client: client({'app.ethno.kg': 200, 'kz.ethno.kg': 503}),
        anonKey: 'anon',
      );
      expect(
        await selector.select([
          'https://ru.ethno.kg',
          'https://kz.ethno.kg',
          'https://app.ethno.kg',
        ]),
        'https://app.ethno.kg',
      );
    });

    test('таймаут считается недоступностью', () async {
      final selector = SupabaseEndpointSelector(
        client: client({
          'ru.ethno.kg': const Duration(milliseconds: 300),
          'app.ethno.kg': 200,
        }),
        anonKey: 'anon',
        timeout: const Duration(milliseconds: 50),
      );
      expect(
        await selector.select(['https://ru.ethno.kg', 'https://app.ethno.kg']),
        'https://app.ethno.kg',
      );
    });

    test('нет здоровых — берём отвечающий (например, 401), иначе первый',
        () async {
      final reachable = SupabaseEndpointSelector(
        client: client({'app.ethno.kg': 401}),
        anonKey: 'anon',
      );
      expect(
        await reachable
            .select(['https://ru.ethno.kg', 'https://app.ethno.kg']),
        'https://app.ethno.kg',
      );

      final none = SupabaseEndpointSelector(
        client: client(const {}),
        anonKey: 'anon',
      );
      expect(
        await none.select(['https://ru.ethno.kg', 'https://app.ethno.kg']),
        'https://ru.ethno.kg',
      );
    });

    test('проверки идут параллельно: худший случай — один таймаут', () async {
      final seen = <Uri>[];
      final selector = SupabaseEndpointSelector(
        client: client({
          'a.ethno.kg': const Duration(milliseconds: 400),
          'b.ethno.kg': const Duration(milliseconds: 400),
          'c.ethno.kg': 200,
        }, seen: seen),
        anonKey: 'anon',
        timeout: const Duration(milliseconds: 150),
      );
      final sw = Stopwatch()..start();
      final chosen = await selector.select([
        'https://a.ethno.kg',
        'https://b.ethno.kg',
        'https://c.ethno.kg',
      ]);
      sw.stop();
      expect(chosen, 'https://c.ethno.kg');
      expect(seen.length, 3);
      expect(sw.elapsedMilliseconds, lessThan(400));
    });
  });
}
