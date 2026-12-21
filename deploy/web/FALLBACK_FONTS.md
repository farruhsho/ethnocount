# Запасные шрифты Flutter web (`web/fallback-fonts/`, локально)

`web/flutter_bootstrap.js` задаёт движку `fontFallbackBaseUrl: "fallback-fonts/"`,
поэтому движок ищет шрифты здесь, а не на `https://fonts.gstatic.com/s/`.

* `roboto/v32/KFOmCnqEu92Fr1Me4GZLCzYlKw.woff2` — **шрифт по умолчанию движка**.
  Движок всегда загружает его перед первым кадром (если в `FontManifest.json`
  нет семейства `Roboto`) и использует для текста без явного семейства и как
  последний запасной шрифт для любых символов. Путь и имя файла зашиты в
  движок Flutter 3.38 (`roboto/v32/...woff2`), содержимое — наше:
  **Inter Regular** (SIL OFL 1.1, см. `OFL.txt`) в формате TTF, подмножество
  латиница + кириллица (ru, kk, ky, uz) + знаки валют `₽ ₸ ₺ € ¥ $ ₴`, стрелки,
  математика. FreeType внутри CanvasKit определяет формат по содержимому,
  поэтому расширение `.woff2` ему не мешает.
  Так текст без стиля рисуется Inter (как задумано дизайн-системой), а символы,
  которых нет в JetBrains Mono (`₸ ₺ ₴`), берутся отсюда.
* Прочие запасные шрифты (эмодзи, CJK, арабский и т. п.) не поставляются:
  движок запросит их здесь же, получит 404 и нарисует «квадратик». Наружу
  запросов нет. Поэтому символ дирхама `د.إ` (арабское письмо) в вебе не
  отрисуется — в ТЗ (D2) он заменяется кодом `AED` в `currency_utils.dart`.
* Emoji-флаги (`🇺🇸`, `🌐`) по той же причине в вебе не рисуются. Код это
  учитывает: `CurrencyUtils.emojiFlagsSupported` = `!kIsWeb`, и в вебе
  `CurrencyUtils.flag` отдаёт `''` (кроме текстового `₮` у USDT),
  `display`/`withFlag` — просто код без висящего пробела, `pairFlags` — `''`,
  а `flagForBranchCountry` (страна филиала) — ISO-код (`UZ`, `RU`).
  Новые места с флагами выводите через эти функции, не через `flags[...]`
  или emoji-литералы.

Пересборка файла: `python -I deploy/web/tools/make_fonts.py <папка с Inter-VF.ttf и JetBrainsMono-VF.ttf> <out>`,
затем `out/fallback_default.ttf` → `web/fallback-fonts/roboto/v32/KFOmCnqEu92Fr1Me4GZLCzYlKw.woff2`.
