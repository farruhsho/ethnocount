// EthnoLogistics: «kill switch» вместо service worker Flutter.
//
// Веб собирается без SW (`--pwa-strategy=none`), но у пользователей могли
// остаться регистрации от старых сборок с кэшем `flutter-*` — они бы
// показывали устаревшую версию. Браузер сам перепроверяет этот файл; новая
// версия сразу активируется, чистит кэши Flutter, снимает регистрацию и
// перезагружает открытые вкладки уже с сети. Обработчика fetch нет —
// запросы идут напрямую в сеть.
//
// Копируется в build/web скриптом deploy/web/postbuild.sh.
self.addEventListener('install', function () {
  self.skipWaiting();
});

self.addEventListener('activate', function (event) {
  event.waitUntil((async function () {
    try {
      var keys = await caches.keys();
      await Promise.all(keys.filter(function (k) {
        return k.indexOf('flutter-') === 0;
      }).map(function (k) { return caches.delete(k); }));
    } catch (e) { /* нет CacheStorage */ }
    await self.registration.unregister();
    var clients = await self.clients.matchAll({ type: 'window' });
    clients.forEach(function (c) {
      if ('navigate' in c) c.navigate(c.url);
    });
  })());
});
