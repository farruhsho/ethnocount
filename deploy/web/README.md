# deploy/web — Flutter web без Google CDN

## Сборка

```sh
flutter build web --release \
  --no-web-resources-cdn \   # CanvasKit из build/web/canvaskit, не с www.gstatic.com
  --pwa-strategy=none \      # без service worker Flutter (см. ниже)
  --csp \                    # dart2js без eval: CSP без 'unsafe-eval'
  --dart-define=SUPABASE_URL=same-origin \
  --dart-define=SUPABASE_ANON_KEY=<ANON_KEY>
bash deploy/web/postbuild.sh build/web          # BUILD_ID по умолчанию: <git sha>-<UTC время>
```

То же делает `.github/workflows/web.yml` (артефакт `web.zip`).

`postbuild.sh`:

1. штампует `BUILD_ID` в `version.json` (`build_id`) и в `flutter_bootstrap.js`.
   `main.dart.js` грузится как `main.dart.js?v=<BUILD_ID>`, поэтому его
   можно кэшировать навсегда (во Flutter 3.38 нет хешей в именах файлов);
2. переносит CanvasKit в `canvaskit/<engineRevision>/` — вечный кэш до
   обновления Flutter;
3. заменяет `flutter_service_worker.js` на kill switch (`flutter_service_worker.js`
   здесь): он снимает старые регистрации и кэши `flutter-*` у пользователей
   прошлых сборок;
4. вычищает из JS дефолтные адреса `fonts.gstatic.com`/`www.gstatic.com`
   (перекрыты конфигом загрузчика) и **падает**, если в сборке осталась
   любая ссылка на `gstatic.com`, `googleapis.com`, `fonts.google.com`;
5. кладёт рядом `.gz` (и `.br`, если есть `brotli`) для
   `file_server { precompressed }` в Caddy.

## Почему без service worker (A11)

Встроенный SW Flutter объявлен устаревшим (flutter-announce, «Flutter web
service worker deprecation») и на практике «залипает» на старой версии:
после выкладки часть пользователей неделями видит прошлую сборку. Для
финансового приложения это опаснее, чем отсутствие офлайна (офлайн-работы
с деньгами всё равно нет). Вместо SW:

* кэш HTTP: `index.html`, `version.json`, `flutter_bootstrap.js`, `boot.js`
  — `no-cache` (проверка ETag при каждом открытии), версионированные
  `main.dart.js?v=…` и `canvaskit/<rev>/` — `immutable` на год
  (`deploy/kg-origin/Caddyfile`);
* `web/flutter_bootstrap.js` раз в 10 минут, при возврате на вкладку и при
  восстановлении сети запрашивает `version.json`. Если `build_id` на
  сервере отличается, внизу экрана появляется баннер «Доступна новая
  версия приложения — Обновить / Позже».

## Что грузится при старте

| Файл | Откуда |
|---|---|
| `index.html` + `boot.js` | лоадер: знак, «ETHNO / LOGISTICS», шаги, прогресс в МБ, через 15 с — «Медленное соединение… Обновить» |
| `flutter_bootstrap.js`, `flutter.js`, `main.dart.js?v=…` | наш origin |
| `canvaskit/<rev>/canvaskit.wasm` (или `chromium/…`) | наш origin (`--no-web-resources-cdn`) |
| `fallback-fonts/roboto/v32/…woff2` | шрифт по умолчанию движка — Inter (см. `FALLBACK_FONTS.md`) |
| `assets/assets/google_fonts/*.ttf` | Inter и JetBrains Mono из бандла (`GoogleFonts.config.allowRuntimeFetching = false`) |

Проверка: DevTools → Network при открытии приложения — **ни одного**
запроса к `*.gstatic.com`, `*.googleapis.com`.

## Инструменты (`tools/`)

* `make_fonts.py` — статические TTF Inter/JetBrains Mono из вариативных
  (google/fonts, OFL) и подмножество для `fallback-fonts`. Нужен `fontTools`.
* `brand_assets.py` — знак сплэша (`assets/icons/splash_mark*.png`),
  контуры wordmark для Flutter (`lib/presentation/splash/brand_wordmark_paths.dart`)
  и для HTML-лоадера (`web/index.html`). Нужны `fontTools` и `Pillow`.
  После изменения знака: `dart run flutter_native_splash:create`.
