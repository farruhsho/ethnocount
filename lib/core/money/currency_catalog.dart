/// Единый справочник валют: код, символ, название, точность (minor units).
///
/// Заменяет разрозненные списки валют в формах и правило «без копеек для
/// UZS/KZT/KGS» из `CurrencyUtils._formatAmount`. Точность сверена с
/// исследованием учёта (accounting.md §3, forms_money.md §3.6):
///   • UZS, KZT, KGS — 0 знаков (копейки в обороте не используются);
///   • USD, EUR, RUB, TRY, AED, CNY, TJS, USDT, GBP — 2 знака.
///
/// AED отображается кодом «AED», а не «د.إ»: арабская вязь в LTR-строке
/// ломает вёрстку и тянет Noto Arabic из CDN (design.md §3.4).
library;

/// Метаданные одной валюты.
class CurrencyInfo {
  const CurrencyInfo({
    required this.code,
    required this.symbol,
    required this.name,
    required this.minorUnits,
    this.countryCode,
    this.flag = '',
    this.listed = true,
  });

  /// ISO 4217 (или рыночный тикер для USDT).
  final String code;

  /// Короткий символ для компактных мест. В суммах по умолчанию пишем код.
  final String symbol;

  /// Название по-русски.
  final String name;

  /// Число знаков после точки, с которым валюта вводится и показывается.
  final int minorUnits;

  /// ISO-3166 alpha-2 страны-эмитента (для бейджа вместо emoji-флага,
  /// который не рисуется на Windows). `null` — у USDT/EUR нет одной страны.
  final String? countryCode;

  /// Emoji-флаг (как в `CurrencyUtils.flags`) — справочное значение.
  /// В UI выводите через `CurrencyUtils.flag`/`withFlag`: в вебе emoji-флаги
  /// не рисуются (нет Noto Color Emoji), и там они отдают ''.
  final String flag;

  /// Показывать ли валюту в списках выбора по умолчанию.
  final bool listed;

  /// Шаг минимальной единицы как строка, например `0.01` или `1`.
  String get minorStep => minorUnits == 0 ? '1' : '0.${'0' * (minorUnits - 1)}1';

  @override
  String toString() => code;
}

/// Справочник валют проекта.
class CurrencyCatalog {
  CurrencyCatalog._();

  static const List<CurrencyInfo> all = <CurrencyInfo>[
    CurrencyInfo(code: 'USD', symbol: r'$', name: 'Доллар США', minorUnits: 2, countryCode: 'US', flag: '🇺🇸'),
    CurrencyInfo(code: 'USDT', symbol: '₮', name: 'Tether (USDT)', minorUnits: 2, flag: '₮'),
    CurrencyInfo(code: 'RUB', symbol: '₽', name: 'Российский рубль', minorUnits: 2, countryCode: 'RU', flag: '🇷🇺'),
    CurrencyInfo(code: 'UZS', symbol: 'сум', name: 'Узбекский сум', minorUnits: 0, countryCode: 'UZ', flag: '🇺🇿'),
    CurrencyInfo(code: 'EUR', symbol: '€', name: 'Евро', minorUnits: 2, countryCode: 'EU', flag: '🇪🇺'),
    CurrencyInfo(code: 'TRY', symbol: '₺', name: 'Турецкая лира', minorUnits: 2, countryCode: 'TR', flag: '🇹🇷'),
    CurrencyInfo(code: 'AED', symbol: 'AED', name: 'Дирхам ОАЭ', minorUnits: 2, countryCode: 'AE', flag: '🇦🇪'),
    CurrencyInfo(code: 'CNY', symbol: '¥', name: 'Китайский юань', minorUnits: 2, countryCode: 'CN', flag: '🇨🇳'),
    CurrencyInfo(code: 'KZT', symbol: '₸', name: 'Казахстанский тенге', minorUnits: 0, countryCode: 'KZ', flag: '🇰🇿'),
    CurrencyInfo(code: 'KGS', symbol: 'сом', name: 'Кыргызский сом', minorUnits: 0, countryCode: 'KG', flag: '🇰🇬'),
    CurrencyInfo(code: 'TJS', symbol: 'смн', name: 'Таджикский сомони', minorUnits: 2, countryCode: 'TJ', flag: '🇹🇯'),
    // Известна CurrencyTier, но в списках по умолчанию не показывается.
    CurrencyInfo(code: 'GBP', symbol: '£', name: 'Фунт стерлингов', minorUnits: 2, countryCode: 'GB', flag: '🇬🇧', listed: false),
  ];

  static final Map<String, CurrencyInfo> _byCode = <String, CurrencyInfo>{
    for (final c in all) c.code: c,
  };

  /// Коды валют для списков выбора, в порядке отображения
  /// (USD, USDT, RUB, UZS первыми — как в `CurrencyUtils.displayOrder`).
  static List<String> get codes =>
      <String>[for (final c in all) if (c.listed) c.code];

  /// Известна ли валюта справочнику.
  static bool isKnown(String code) => _byCode.containsKey(_norm(code));

  /// Метаданные валюты. Для неизвестного кода — безопасный запасной вариант:
  /// символ = код, 2 знака после точки.
  static CurrencyInfo of(String code) {
    final c = _norm(code);
    return _byCode[c] ??
        CurrencyInfo(code: c, symbol: c, name: c, minorUnits: 2, listed: false);
  }

  /// Точность валюты (знаков после точки).
  static int minorUnits(String code) => of(code).minorUnits;

  /// Короткий символ валюты (AED → «AED»).
  static String symbol(String code) => of(code).symbol;

  /// Название валюты по-русски.
  static String name(String code) => of(code).name;

  /// Индекс для сортировки «как в справочнике»; неизвестные — в конец.
  static int orderOf(String code) {
    final i = all.indexWhere((c) => c.code == _norm(code));
    return i < 0 ? all.length : i;
  }

  /// Сортирует коды в порядке справочника (неизвестные — по алфавиту в конце).
  static List<String> sorted(Iterable<String> codes) {
    final list = codes.map(_norm).toSet().toList();
    list.sort((a, b) {
      final ai = orderOf(a);
      final bi = orderOf(b);
      if (ai != bi) return ai.compareTo(bi);
      return a.compareTo(b);
    });
    return list;
  }

  static String _norm(String code) => code.trim().toUpperCase();
}
