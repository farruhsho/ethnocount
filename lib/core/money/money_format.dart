import 'package:decimal/decimal.dart';

import 'package:ethnocount/core/money/currency_catalog.dart';

/// Вывод денежных сумм и курсов.
///
/// Правила (design.md §3.4, forms_money.md §3.6):
///  • разряды разделяются узким неразрывным пробелом U+202F
///    ([groupSeparator]) — строка не переносится внутри числа;
///  • десятичный разделитель — точка (правило проекта, `number_x.dart`);
///  • точность — по валюте из [CurrencyCatalog] (UZS 0, USD 2…);
///  • в сводках и подтверждениях используйте `exact: true` — тогда значение
///    никогда не округляется до целых: показываются все значащие знаки
///    (не меньше точности валюты, не больше [maxExactFractionDigits]);
///  • знак для сальдо — явный: «+» или «−» (U+2212), без инверсии.
class MoneyFormat {
  MoneyFormat._();

  /// Разделитель разрядов: узкий неразрывный пробел.
  static const String groupSeparator = '\u202F';

  /// Десятичный разделитель (правило проекта — точка).
  static const String decimalSeparator = '.';

  /// Типографский минус для отрицательных значений.
  static const String minusSign = '\u2212';

  /// Предел знаков после точки в режиме `exact`.
  static const int maxExactFractionDigits = 8;

  /// «1 234.50 USD». [exact] — без потери копеек (для сводок),
  /// [signed] — всегда показывать знак (+/−), [withCode] — дописать код.
  static String format(
    Decimal value,
    String currency, {
    bool exact = false,
    bool signed = false,
    bool withCode = true,
  }) {
    final digits = CurrencyCatalog.minorUnits(currency);
    final body = exact
        ? number(value, minFractionDigits: digits, maxFractionDigits: _exactDigits(value, digits))
        : number(value, minFractionDigits: digits, maxFractionDigits: digits);
    final signedBody = _applySign(body, value, signed: signed);
    return withCode ? '$signedBody\u00A0${currency.toUpperCase()}' : signedBody;
  }

  /// Удобный мост для старого кода на `double`. Значение переводится в
  /// [Decimal] через кратчайшее десятичное представление (`0.1` → `0.1`).
  static String formatDouble(
    double value,
    String currency, {
    bool exact = false,
    bool signed = false,
    bool withCode = true,
  }) {
    if (value.isNaN || value.isInfinite) return '—';
    return format(
      Decimal.parse(value.toString()),
      currency,
      exact: exact,
      signed: signed,
      withCode: withCode,
    );
  }

  /// Число с группировкой разрядов. Округление — «half up» до
  /// [maxFractionDigits]; хвостовые нули срезаются до [minFractionDigits].
  /// Отрицательные значения — с типографским минусом.
  static String number(
    Decimal value, {
    int minFractionDigits = 0,
    int maxFractionDigits = 2,
  }) {
    assert(minFractionDigits >= 0 && maxFractionDigits >= minFractionDigits);
    final rounded = value.round(scale: maxFractionDigits);
    var text = rounded.abs().toStringAsFixed(maxFractionDigits);
    var intPart = text;
    var frac = '';
    final dot = text.indexOf('.');
    if (dot >= 0) {
      intPart = text.substring(0, dot);
      frac = text.substring(dot + 1);
    }
    while (frac.length > minFractionDigits && frac.endsWith('0')) {
      frac = frac.substring(0, frac.length - 1);
    }
    text = group(intPart);
    if (frac.isNotEmpty) text = '$text$decimalSeparator$frac';
    return rounded < Decimal.zero ? '$minusSign$text' : text;
  }

  /// Значение для подстановки в поле ввода суммы: без кода валюты,
  /// с группировкой и всеми значащими знаками (ничего не теряется).
  static String forInput(Decimal value) {
    final s = value.toString();
    final negative = s.startsWith('-');
    final abs = negative ? s.substring(1) : s;
    final dot = abs.indexOf('.');
    final intPart = dot < 0 ? abs : abs.substring(0, dot);
    final frac = dot < 0 ? '' : abs.substring(dot + 1);
    final grouped = group(intPart);
    final body = frac.isEmpty ? grouped : '$grouped$decimalSeparator$frac';
    return negative ? '-$body' : body;
  }

  /// Курс: до 6 значащих цифр, без хвостовых нулей («12 780», «0.0000782»,
  /// «92.5»). Целая часть никогда не округляется.
  static String rate(Decimal value) {
    final abs = value.abs();
    if (abs == Decimal.zero) return '0';
    int fraction;
    if (abs >= Decimal.one) {
      final intDigits = abs.truncate().toBigInt().toString().length;
      fraction = intDigits >= 6 ? 0 : 6 - intDigits;
    } else {
      // Число нулей сразу после точки + 6 значащих.
      final s = abs.toString();
      final afterDot = s.substring(s.indexOf('.') + 1);
      final leadingZeros = afterDot.length - afterDot.replaceFirst(RegExp(r'^0+'), '').length;
      fraction = leadingZeros + 6;
      if (fraction > 12) fraction = 12;
    }
    return number(value, minFractionDigits: 0, maxFractionDigits: fraction);
  }

  /// Процент со знаком: «+7.3%», «−0.1%», «0%».
  static String percent(Decimal value, {int fractionDigits = 1}) {
    final body = number(value.abs(), maxFractionDigits: fractionDigits);
    if (body == '0') return '0%';
    return value < Decimal.zero ? '$minusSign$body%' : '+$body%';
  }

  /// Группирует строку цифр по 3 справа: `1234567` → `1 234 567`.
  static String group(String digits, {String separator = groupSeparator}) {
    if (digits.length <= 3) return digits;
    final buf = StringBuffer();
    final first = digits.length % 3;
    if (first > 0) buf.write(digits.substring(0, first));
    for (var i = first; i < digits.length; i += 3) {
      if (buf.isNotEmpty) buf.write(separator);
      buf.write(digits.substring(i, i + 3));
    }
    return buf.toString();
  }

  static int _exactDigits(Decimal value, int minDigits) {
    final scale = value.scale;
    final need = scale < minDigits ? minDigits : scale;
    return need > maxExactFractionDigits ? maxExactFractionDigits : need;
  }

  static String _applySign(String body, Decimal value, {required bool signed}) {
    if (!signed) return body;
    if (body.startsWith(minusSign)) return body;
    if (_isZeroText(body)) return body;
    return '+$body';
  }

  static bool _isZeroText(String s) => RegExp('^[0$decimalSeparator$groupSeparator]+\$').hasMatch(s);
}
