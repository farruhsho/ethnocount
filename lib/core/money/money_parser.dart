import 'package:decimal/decimal.dart';

/// Причина, по которой строку не удалось принять как сумму.
enum MoneyParseError {
  /// Пусто (или только пробелы).
  empty,

  /// Не число: буквы внутри, два десятичных разделителя, кривая группировка.
  invalid,

  /// Отрицательное значение там, где оно запрещено.
  negative,

  /// Больше допустимого предела (по умолчанию 1e12 — CHECK из миграции 053).
  tooLarge,

  /// Знаков после точки больше, чем позволяет валюта.
  tooPrecise,
}

/// Результат разбора: либо [value], либо [error].
class MoneyParseResult {
  const MoneyParseResult.ok(Decimal this.value) : error = null;
  const MoneyParseResult.fail(MoneyParseError this.error) : value = null;

  final Decimal? value;
  final MoneyParseError? error;

  bool get isOk => error == null;

  @override
  String toString() => isOk ? 'MoneyParseResult($value)' : 'MoneyParseResult($error)';
}

/// Разбор денежных сумм, введённых человеком.
///
/// Правила (forms_money.md §1.1, §3.6; oss.md §2.3):
///  • десятичный разделитель — «,» или «.»; если в строке есть оба, десятичным
///    считается последний, а другой — разделителем разрядов;
///  • один-единственный разделитель — всегда десятичный («1,5» = 1.5);
///  • повторяющийся разделитель одного вида — группировка разрядов, причём
///    группы обязаны быть по 3 цифры («1,234,567» → 1234567; «1,23,4» — ошибка);
///  • пробелы любых видов (обычный, NBSP U+00A0, тонкий U+2009, узкий
///    неразрывный U+202F), апострофы — разделители разрядов;
///  • код, символ или русское сокращение валюты по краям отбрасывается
///    («12 500,00 сум», «1 234 567,89 ₽», «USD 100», «100 руб.»);
///    любые другие буквы — ошибка;
///  • экспонента, NaN и бесконечность невозможны: результат — [Decimal].
class MoneyParser {
  MoneyParser._();

  /// Верхний предел суммы по умолчанию: 1 000 000 000 000.
  static final Decimal maxAmount = Decimal.fromInt(1000000000000);

  static final RegExp _spaces = RegExp('[\\s\u00A0\u2007\u2009\u202F\u200B\'’`]');

  // Обозначения валют, которые можно срезать по краям числа: коды,
  // символы и русские сокращения. Остальные буквы — ошибка ввода.
  static const String _currencyToken =
      r'(?:usdt|usd|eur|rub|rur|uzs|try|aed|cny|kzt|kgs|tjs|gbp|'
      r'долларов|доллара|доллар|долл|дол|евро|рублей|рубля|рубль|руб|р|'
      r'сўм|сумов|сума|сум|тенге|тг|сомони|смн|сомов|сома|сом|с|лиры|лира|лир|'
      r'юаней|юаня|юань|дирхамов|дирхама|дирхам|'
      r'\$|€|₽|₸|₺|¥|£|₮|₴)\.?';
  static final RegExp _leadingCurrency =
      RegExp('^$_currencyToken', caseSensitive: false, unicode: true);
  static final RegExp _trailingCurrency =
      RegExp('$_currencyToken\$', caseSensitive: false, unicode: true);
  static final RegExp _core = RegExp(r'^[+\-−]?[\d.,]+$');

  /// Разбирает [input] и возвращает значение или ошибку.
  ///
  /// [allowNegative] — разрешить знак минус (по умолчанию запрещён).
  /// [max] — предел по модулю (по умолчанию [maxAmount]); `null` в параметре
  /// означает «по умолчанию», для отключения передайте очень большое число.
  /// [maxFractionDigits] — точность валюты (`CurrencyCatalog.minorUnits`);
  /// хвостовые нули не считаются («100.00» для UZS допустимо).
  static MoneyParseResult parse(
    String? input, {
    bool allowNegative = false,
    Decimal? max,
    int? maxFractionDigits,
  }) {
    if (input == null || input.trim().isEmpty) {
      return const MoneyParseResult.fail(MoneyParseError.empty);
    }
    final canonical = normalize(input);
    if (canonical == null) {
      return const MoneyParseResult.fail(MoneyParseError.invalid);
    }
    final value = Decimal.tryParse(canonical);
    if (value == null) {
      return const MoneyParseResult.fail(MoneyParseError.invalid);
    }
    if (value < Decimal.zero && !allowNegative) {
      return const MoneyParseResult.fail(MoneyParseError.negative);
    }
    final limit = max ?? maxAmount;
    if (value.abs() > limit) {
      return const MoneyParseResult.fail(MoneyParseError.tooLarge);
    }
    if (maxFractionDigits != null && value.scale > maxFractionDigits) {
      return const MoneyParseResult.fail(MoneyParseError.tooPrecise);
    }
    return MoneyParseResult.ok(value);
  }

  /// Как [parse], но возвращает `null` при любой ошибке.
  static Decimal? tryParse(
    String? input, {
    bool allowNegative = false,
    Decimal? max,
    int? maxFractionDigits,
  }) =>
      parse(
        input,
        allowNegative: allowNegative,
        max: max,
        maxFractionDigits: maxFractionDigits,
      ).value;

  /// Приводит человеческую запись к каноническому виду `-1234.56`
  /// (без групп, десятичная точка). `null`, если это не число.
  ///
  /// Хвостовой разделитель допускается («12,» → `12`), ведущий тоже
  /// («,5» → `0.5`) — так выглядит строка в процессе набора.
  static String? normalize(String input) {
    var s = input.replaceAll(_spaces, '');
    if (s.isEmpty) return null;
    // Срезаем обозначение валюты по краям: «USD 100», «12 500,00 сум»,
    // «1 234 567,89 ₽», «100 руб.».
    s = s.replaceFirst(_leadingCurrency, '').replaceFirst(_trailingCurrency, '');
    // Хвостовой разделитель при наборе («12,») допустим.
    if (s.endsWith('.') || s.endsWith(',')) s = s.substring(0, s.length - 1);
    if (s.isEmpty || !_core.hasMatch(s)) return null;

    var negative = false;
    if (s.startsWith('-') || s.startsWith('−')) {
      negative = true;
      s = s.substring(1);
    } else if (s.startsWith('+')) {
      s = s.substring(1);
    }
    if (s.isEmpty || !RegExp(r'\d').hasMatch(s)) return null;

    final dots = '.'.allMatches(s).length;
    final commas = ','.allMatches(s).length;

    String intPart;
    String fracPart = '';
    bool hasDecimal = false;

    if (dots > 0 && commas > 0) {
      final lastDot = s.lastIndexOf('.');
      final lastComma = s.lastIndexOf(',');
      final dec = lastDot > lastComma ? '.' : ',';
      final group = dec == '.' ? ',' : '.';
      final decCount = dec == '.' ? dots : commas;
      if (decCount != 1) return null;
      final i = s.lastIndexOf(dec);
      final groupedInt = s.substring(0, i);
      fracPart = s.substring(i + 1);
      if (fracPart.contains(group)) return null;
      final ungrouped = _ungroup(groupedInt, group);
      if (ungrouped == null) return null;
      intPart = ungrouped;
      hasDecimal = true;
    } else if (dots + commas == 0) {
      intPart = s;
    } else {
      final sep = dots > 0 ? '.' : ',';
      final count = dots > 0 ? dots : commas;
      if (count == 1) {
        final i = s.indexOf(sep);
        intPart = s.substring(0, i);
        fracPart = s.substring(i + 1);
        hasDecimal = true;
      } else {
        final ungrouped = _ungroup(s, sep);
        if (ungrouped == null) return null;
        intPart = ungrouped;
      }
    }

    if (!RegExp(r'^\d*$').hasMatch(intPart) ||
        !RegExp(r'^\d*$').hasMatch(fracPart)) {
      return null;
    }
    if (intPart.isEmpty && fracPart.isEmpty) return null;

    intPart = intPart.replaceFirst(RegExp(r'^0+(?=\d)'), '');
    if (intPart.isEmpty) intPart = '0';
    final body = hasDecimal && fracPart.isNotEmpty ? '$intPart.$fracPart' : intPart;
    final isZero = RegExp(r'^[0.]+$').hasMatch(body);
    return negative && !isZero ? '-$body' : body;
  }

  /// Убирает группировку разрядов [sep]: группы после первой — ровно по 3
  /// цифры, первая — 1..3 цифры. Иначе `null`.
  static String? _ungroup(String s, String sep) {
    if (!s.contains(sep)) return s;
    final parts = s.split(sep);
    if (parts.first.isEmpty || parts.first.length > 3) return null;
    for (var i = 1; i < parts.length; i++) {
      if (parts[i].length != 3) return null;
    }
    return parts.join();
  }
}
