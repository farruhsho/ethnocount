// EthnoLogistics — HTML-лоадер до первого кадра Flutter (web/index.html).
//
// Отдельный файл (а не inline-скрипт), чтобы CSP обходилась без
// 'unsafe-inline' для скриптов. Загружается синхронно до
// flutter_bootstrap.js, поэтому window.__ethnoBoot уже есть, когда
// загрузчик Flutter начинает сообщать прогресс.
// Лоадер: статус, таймаут 15 с («Медленное соединение…» + «Обновить»),
// снятие по первому кадру Flutter. API для flutter_bootstrap.js —
// window.__ethnoBoot.{stage, bytes, fail}.
(function () {
  var boot = document.getElementById('boot');
  var msg = document.getElementById('boot-msg');
  var bar = document.getElementById('boot-bar');
  var fill = document.getElementById('boot-fill');
  var reload = document.getElementById('boot-reload');
  var stageText = 'Загрузка приложения…';
  var bytesText = '';
  var finished = false;

  function render() {
    if (finished || boot.classList.contains('fail')) return;
    msg.textContent = boot.classList.contains('slow')
      ? 'Медленное соединение… Загрузка идёт дольше обычного.'
      : stageText;
    if (bytesText) {
      var s = document.createElement('small');
      s.textContent = bytesText;
      msg.appendChild(s);
    }
  }

  reload.addEventListener('click', function () { location.reload(); });

  var slowTimer = setTimeout(function () {
    boot.classList.add('slow');
    render();
  }, 15000);

  window.__ethnoBoot = {
    // stage: 0..1 — доля пройденных этапов загрузки.
    stage: function (text, fraction) {
      stageText = text;
      if (typeof fraction === 'number') {
        fill.style.width = Math.round(Math.max(0, Math.min(1, fraction)) * 100) + '%';
      }
      render();
    },
    bytes: function (text) { bytesText = text; render(); },
    fail: function (text) {
      if (finished) return;
      clearTimeout(slowTimer);
      boot.classList.remove('slow');
      boot.classList.add('fail');
      bar.classList.add('stopped');
      boot.setAttribute('aria-busy', 'false');
      msg.textContent = text;
    }
  };

  window.addEventListener('flutter-first-frame', function () {
    finished = true;
    clearTimeout(slowTimer);
    boot.setAttribute('aria-busy', 'false');
    boot.classList.add('done');
    setTimeout(function () {
      if (boot.parentNode) boot.parentNode.removeChild(boot);
      document.body.style.overflow = '';
    }, 260);
  }, { once: true });
})();
