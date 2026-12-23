import 'package:decimal/decimal.dart';

import 'package:ethnocount/core/money/currency_catalog.dart';
import 'package:ethnocount/core/money/money_format.dart';
import 'package:ethnocount/core/money/money_parser.dart';
import 'package:ethnocount/core/money/money_value.dart';
import 'package:ethnocount/core/utils/currency_tier.dart';

/// Курс в единой нотации проекта: «1 [base] = [value] [quote]», где [base] —
/// более «сильная» валюта по `CurrencyTier` (USD к UZS, RUB к UZS, EUR к USD).
///
/// Оператор всегда вводит и видит именно эту котировку («1 USD = 12 780 UZS»),
/// а множитель для конкретного направления операции (`converted = amount ×
/// multiplier`, как хранится в БД) получается через [multiplier].
/// Для пар без определённого порядка (одинаковый tier, например USD/USDT, или
/// неизвестная валюта) базой считается валюта «откуда».
class Rate {
  const Rate._(this.base, this.quote, this.value);

  /// Котировка, введённая оператором для операции [from] → [to] в нотации
  /// «1 сильная = [value] слабой». [value] должен быть больше нуля.
  factory Rate.quoted({
    required String from,
    required String to,
    required Decimal value,
  }) {
    final (base, quote) = orientation(from, to);
    _checkPositive(value);
    if (base == quote) return Rate._(base, quote, Decimal.one);
    return Rate._(base, quote, value);
  }

  /// Из множителя направления [from] → [to] (как в `transfers.exchange_rate`
  /// и `exchange_rates.rate`). Если [from] — слабая валюта, котировка
  /// восстанавливается как `1 / multiplier` — самой короткой записью, которая
  /// даёт ровно этот множитель (0.00724637681 → «1 RUB = 138 UZS»).
  factory Rate.fromMultiplier({
    required String from,
    required String to,
    required Decimal multiplier,
  }) {
    final (base, quote) = orientation(from, to);
    _checkPositive(multiplier);
    if (base == quote) return Rate._(base, quote, Decimal.one);
    final f = _norm(from);
    return Rate._(base, quote, f == base ? multiplier : _recoverQuote(multiplier));
  }

  /// То же для старого кода на `double`.
  factory Rate.fromMultiplierDouble({
    required String from,
    required String to,
    required double multiplier,
  }) {
    if (multiplier.isNaN || multiplier.isInfinite || multiplier <= 0) {
      throw ArgumentError.value(multiplier, 'multiplier', 'Курс должен быть больше нуля');
    }
    return Rate.fromMultiplier(
      from: from,
      to: to,
      multiplier: Decimal.parse(multiplier.toString()),
    );
  }

  /// Курс 1:1 для одной валюты.
  factory Rate.identity(String currency) {
    final c = _norm(currency);
    return Rate._(c, c, Decimal.one);
  }

  /// Разбирает ввод оператора («12 780», «12780,5») как котировку для
  /// [from] → [to]. `null`, если пусто, не число или ≤ 0.
  static Rate? tryParseQuoted(String? text, {required String from, required String to}) {
    final v = MoneyParser.tryParse(text, maxFractionDigits: maxFractionDigits);
    if (v == null || v <= Decimal.zero) return null;
    return Rate.quoted(from: from, to: to, value: v);
  }

  /// Максимум знаков после точки в котировке (колонки курсов — numeric(20,8)).
  static const int maxFractionDigits = 8;

  /// Порог «толстого пальца» по умолчанию, % (как допуск в расчётах с партнёром).
  static final Decimal defaultDeviationThreshold = Decimal.fromInt(5);

  /// Пара (база, котируемая) для операции [from] → [to].
  static (String, String) orientation(String from, String to) {
    final f = _norm(from);
    final t = _norm(to);
    if (f == t) return (f, t);
    return CurrencyTier.quotePair(f, t) ?? (f, t);
  }

  /// Подпись поля ввода курса: «1 USD = ? UZS».
  static String fieldLabel(String from, String to) {
    final (base, quote) = orientation(from, to);
    if (base == quote) return 'Курс';
    return '1 $base = ? $quote';
  }

  /// Сильная валюта котировки.
  final String base;

  /// Слабая валюта котировки.
  final String quote;

  /// Сколько [quote] за 1 [base].
  final Decimal value;

  bool get isIdentity => base == quote;

  /// Обратная котировка: сколько [base] за 1 [quote].
  Decimal get inverse => isIdentity ? Decimal.one : _invert(value);

  /// Множитель для пересчёта [from] → [to].
  Decimal multiplier(String from, String to) {
    final f = _norm(from);
    final t = _norm(to);
    if (f == t) return Decimal.one;
    if (f == base && t == quote) return value;
    if (f == quote && t == base) return inverse;
    throw ArgumentError('Курс $base/$quote не подходит для пары $f → $t');
  }

  /// Значение этой котировки в ориентации [base]/[quote] (если пара та же,
  /// но развёрнута — берётся обратная).
  Decimal valueIn(String base, String quote) {
    final b = _norm(base);
    final q = _norm(quote);
    if (b == this.base && q == this.quote) return value;
    if (b == this.quote && q == this.base) return inverse;
    throw ArgumentError('Курс ${this.base}/${this.quote} не подходит для пары $b/$q');
  }

  /// Пересчёт суммы в другую валюту пары. Деление точное (через рациональные
  /// числа), итог округляется half-up до точности целевой валюты.
  Money convert(Money amount) {
    final from = amount.currency;
    if (isIdentity) return amount;
    final String to;
    if (from == base) {
      to = quote;
    } else if (from == quote) {
      to = base;
    } else {
      throw ArgumentError('Курс $base/$quote не подходит для валюты $from');
    }
    final scale = CurrencyCatalog.minorUnits(to);
    if (from == base) {
      return Money((amount.amount * value).round(scale: scale), to);
    }
    return Money(_divideRounded(amount.amount, value, scale), to);
  }

  /// Отклонение от справочного курса, % со знаком: (this − ref) / ref × 100.
  /// Справочный курс может быть записан в любую сторону той же пары.
  Decimal deviationPercent(Rate reference) {
    final ref = reference.valueIn(base, quote);
    if (ref == Decimal.zero) return Decimal.zero;
    return _divideRounded((value - ref) * Decimal.fromInt(100), ref, 4);
  }

  /// Превышает ли отклонение от [reference] порог [thresholdPercent]
  /// (по умолчанию 5%).
  bool deviatesFrom(Rate reference, {Decimal? thresholdPercent}) =>
      deviationPercent(reference).abs() > (thresholdPercent ?? defaultDeviationThreshold);

  /// «1 USD = 12 780 UZS».
  String get label => '1 $base = ${MoneyFormat.rate(value)} $quote';

  /// «1 UZS = 0.0000782 USD».
  String get inverseLabel => '1 $quote = ${MoneyFormat.rate(inverse)} $base';

  /// Текст котировки для подстановки в поле ввода (без группировки
  /// разрядов не теряется ни одного знака до [maxFractionDigits]).
  String get inputText {
    final v = value.scale > maxFractionDigits ? value.round(scale: maxFractionDigits) : value;
    return MoneyFormat.forInput(v);
  }

  static Decimal _invert(Decimal v) =>
      (Decimal.one / v).toDecimal(scaleOnInfinitePrecision: 20, toBigInt: (r) => r.round());

  /// Котировка из множителя слабая→сильная (`1 / q`, сохранённого с
  /// округлением до `multiplier.scale` знаков). Возвращает самую короткую
  /// котировку, которая после `1 / q` и того же округления даёт ровно этот
  /// множитель: 0.00724637681 → 138, а не 138.0000000262. Если такой нет —
  /// точное обратное значение.
  static Decimal _recoverQuote(Decimal multiplier) {
    final exact = _invert(multiplier);
    final storedScale = multiplier.scale;
    for (var p = 1; p <= 15; p++) {
      final q = _roundSignificant(exact, p);
      if (q == null || q <= Decimal.zero) continue;
      if (_divideRounded(Decimal.one, q, storedScale) == multiplier) return q;
    }
    return exact;
  }

  /// Округление до [digits] значащих цифр; `null`, если для этого пришлось
  /// бы округлять целую часть.
  static Decimal? _roundSignificant(Decimal x, int digits) {
    final abs = x.abs();
    int scale;
    if (abs >= Decimal.one) {
      final intDigits = abs.truncate().toBigInt().toString().length;
      scale = digits - intDigits;
      if (scale < 0) return null;
    } else {
      final s = abs.toString();
      final afterDot = s.substring(s.indexOf('.') + 1);
      final zeros = afterDot.length - afterDot.replaceFirst(RegExp(r'^0+'), '').length;
      scale = zeros + digits;
    }
    return x.round(scale: scale);
  }

  /// a / b, округлённое half-up до [scale] знаков.
  static Decimal _divideRounded(Decimal a, Decimal b, int scale) {
    final factor = Decimal.fromBigInt(BigInt.from(10).pow(scale));
    final q = (a * factor) / b;
    return Decimal.fromBigInt(q.round()).shift(-scale);
  }

  static void _checkPositive(Decimal v) {
    if (v <= Decimal.zero) {
      throw ArgumentError.value(v, 'value', 'Курс должен быть больше нуля');
    }
  }

  static String _norm(String code) => code.trim().toUpperCase();

  @override
  bool operator ==(Object other) =>
      other is Rate && other.base == base && other.quote == quote && other.value == value;

  @override
  int get hashCode => Object.hash(base, quote, value);

  @override
  String toString() => 'Rate($label)';
}
