{{flutter_js}}
{{flutter_build_config}}

// EthnoLogistics — свой загрузчик Flutter web (Flutter 3.38).
//
// * Ни одного обращения к Google CDN: CanvasKit и запасные шрифты берутся
//   с нашего origin (сборка `--no-web-resources-cdn`, пути ниже).
// * Без service worker (`--pwa-strategy=none`): встроенный SW Flutter
//   устарел и «залипает» на старых версиях; оставшиеся от прошлых сборок
//   регистрации и их кэши удаляются.
// * Прогресс загрузки показывается в HTML-лоадере (web/index.html).
// * A11: проверка version.json и баннер «Доступна новая версия — Обновить».
//
// Плейсхолдеры @@ETHNO_*@@ подставляет deploy/web/postbuild.sh. Без него
// (flutter run, локальная сборка) всё работает с путями по умолчанию.
(function () {
  'use strict';

  var BUILD_ID = '@@ETHNO_BUILD_ID@@';
  var CANVASKIT_BASE = '@@ETHNO_CANVASKIT_BASE@@';
  var stamped = function (v) { return v.indexOf('@@') !== 0; };

  var boot = window.__ethnoBoot || { stage: function () {}, bytes: function () {}, fail: function () {} };

  // ── Удалить старые service worker'ы Flutter и их кэши ────────────────
  try {
    if ('serviceWorker' in navigator) {
      navigator.serviceWorker.getRegistrations().then(function (regs) {
        regs.forEach(function (r) { r.unregister(); });
      }).catch(function () {});
    }
    if (window.caches && caches.keys) {
      caches.keys().then(function (keys) {
        keys.forEach(function (k) { if (k.indexOf('flutter-') === 0) caches.delete(k); });
      }).catch(function () {});
    }
  } catch (e) { /* приватный режим и т.п. — не критично */ }

  // ── Версионирование: main.dart.js?v=<build> и canvaskit/<revision>/ ──
  if (stamped(BUILD_ID) && _flutter.buildConfig && _flutter.buildConfig.builds) {
    _flutter.buildConfig.builds.forEach(function (b) {
      ['mainJsPath', 'mainWasmPath', 'jsSupportRuntimePath'].forEach(function (key) {
        if (b[key] && b[key].indexOf('?') < 0) b[key] += '?v=' + encodeURIComponent(BUILD_ID);
      });
    });
  }

  var config = {
    canvasKitBaseUrl: stamped(CANVASKIT_BASE) ? CANVASKIT_BASE : 'canvaskit/',
    // Запасные шрифты движка (и шрифт по умолчанию) — с нашего сервера.
    // Файл «roboto/v32/…» — Inter (OFL): web/fallback-fonts/README.md.
    fontFallbackBaseUrl: 'fallback-fonts/'
  };

  // ── Прогресс: реальные объёмы загруженных файлов (Resource Timing) ───
  var loadedBytes = 0;
  function mb(n) { return (n / 1048576).toFixed(1).replace('.', ',') + ' МБ'; }
  try {
    var po = new PerformanceObserver(function (list) {
      list.getEntries().forEach(function (e) {
        loadedBytes += e.encodedBodySize || e.transferSize || 0;
      });
      if (loadedBytes > 0) boot.bytes('Загружено ' + mb(loadedBytes));
    });
    po.observe({ type: 'resource', buffered: true });
    window.addEventListener('flutter-first-frame', function () { po.disconnect(); }, { once: true });
  } catch (e) { /* старый браузер — без счётчика */ }

  // Ошибка загрузки main.dart.js / canvaskit (сеть, 404, блокировка).
  window.addEventListener('error', function (ev) {
    var t = ev && ev.target;
    var src = t && (t.src || t.href);
    if (src && /main\.dart\.(js|mjs|wasm)|canvaskit|skwasm/.test(src)) {
      boot.fail('Не удалось загрузить файлы приложения. Проверьте интернет и нажмите «Обновить».');
    }
  }, true);

  boot.stage('Загрузка приложения…', 0.15);

  _flutter.loader.load({
    config: config,
    onEntrypointLoaded: async function (engineInitializer) {
      try {
        boot.stage('Запуск движка…', 0.6);
        var appRunner = await engineInitializer.initializeEngine(config);
        boot.stage('Открываем приложение…', 0.9);
        await appRunner.runApp();
      } catch (e) {
        console.error(e);
        boot.fail('Не удалось запустить приложение. Обновите страницу; если ошибка повторится — сообщите администратору.');
      }
    }
  }).catch(function (e) {
    console.error(e);
    boot.fail('Не удалось загрузить приложение. Проверьте интернет и нажмите «Обновить».');
  });

  // ── A11: новая версия на сервере → баннер «Обновить» ─────────────────
  var CHECK_EVERY_MS = 10 * 60 * 1000;
  var baseline = stamped(BUILD_ID) ? BUILD_ID : null;
  var bannerShown = false;
  var dismissedFor = null;

  function versionId(v) {
    if (!v) return null;
    if (v.build_id) return String(v.build_id);
    if (v.version) return String(v.version) + '+' + String(v.build_number || '');
    return null;
  }

  function showBanner(id) {
    if (bannerShown || dismissedFor === id) return;
    bannerShown = true;
    var box = document.createElement('div');
    box.id = 'app-update';
    box.setAttribute('role', 'status');
    box.setAttribute('aria-live', 'polite');
    var text = document.createElement('span');
    text.textContent = 'Доступна новая версия приложения';
    var go = document.createElement('button');
    go.type = 'button'; go.className = 'go'; go.textContent = 'Обновить';
    go.addEventListener('click', function () { location.reload(); });
    var later = document.createElement('button');
    later.type = 'button'; later.className = 'later'; later.textContent = 'Позже';
    later.addEventListener('click', function () {
      dismissedFor = id; bannerShown = false;
      if (box.parentNode) box.parentNode.removeChild(box);
    });
    box.appendChild(text); box.appendChild(go); box.appendChild(later);
    document.body.appendChild(box);
  }

  function checkVersion() {
    if (!window.fetch) return;
    fetch('version.json?t=' + Date.now(), { cache: 'no-store', credentials: 'same-origin' })
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (v) {
        var id = versionId(v);
        if (!id) return;
        if (baseline === null) { baseline = id; return; }
        if (id !== baseline) showBanner(id);
      })
      .catch(function () { /* офлайн — проверим позже */ });
  }

  window.addEventListener('flutter-first-frame', function () {
    checkVersion();
    setInterval(checkVersion, CHECK_EVERY_MS);
    document.addEventListener('visibilitychange', function () {
      if (document.visibilityState === 'visible') checkVersion();
    });
    window.addEventListener('online', checkVersion);
  }, { once: true });
})();
