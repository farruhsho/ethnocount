import 'package:decimal/decimal.dart';

import 'package:ethnocount/core/money/currency_catalog.dart';
import 'package:ethnocount/core/money/money_format.dart';

/// Сумма в конкретной валюте. Точная арифметика на [Decimal], без `double`.
class Money implements Comparable<Money> {
  Money(this.amount, String currency) : currency = currency.trim().toUpperCase();

  /// Ноль в валюте [currency].
  Money.zero(String currency) : this(Decimal.zero, currency);

  /// Из строки в каноническом виде (`"1234.56"`), например из RPC `numeric`.
  factory Money.parse(String amount, String currency) =>
      Money(Decimal.parse(amount), currency);

  /// Мост для старого кода на `double`: берётся кратчайшее десятичное
  /// представление (`0.1` → `0.1`, а не `0.1000000000000000055…`).
  factory Money.fromDouble(double amount, String currency) {
    if (amount.isNaN || amount.isInfinite) {
      throw ArgumentError.value(amount, 'amount', 'Сумма должна быть конечным числом');
    }
    return Money(Decimal.parse(amount.toString()), currency);
  }

  final Decimal amount;
  final String currency;

  CurrencyInfo get info => CurrencyCatalog.of(currency);

  bool get isZero => amount == Decimal.zero;
  bool get isNegative => amount < Decimal.zero;
  bool get isPositive => amount > Decimal.zero;

  Money operator +(Money other) => Money(amount + _same(other).amount, currency);
  Money operator -(Money other) => Money(amount - _same(other).amount, currency);
  Money operator -() => Money(-amount, currency);
  Money abs() => Money(amount.abs(), currency);

  /// Умножение на коэффициент (например, курс) с округлением до точности
  /// [targetCurrency] (half-up). Для конвертации см. `Rate.convert`.
  Money times(Decimal factor, {String? targetCurrency}) {
    final cur = targetCurrency ?? currency;
    return Money((amount * factor).round(scale: CurrencyCatalog.minorUnits(cur)), cur);
  }

  /// Округление до минорной единицы валюты (half-up).
  Money rounded() => Money(amount.round(scale: info.minorUnits), currency);

  /// Значение для старого API на `double` (RPC, блоки).
  double toDouble() => amount.toDouble();

  /// Строка для RPC/`numeric`: `"1234.56"`.
  String toApiString() => amount.toString();

  /// «1 234.50 USD». [exact] — для сводок, [signed] — для сальдо.
  String format({bool exact = false, bool signed = false, bool withCode = true}) =>
      MoneyFormat.format(amount, currency, exact: exact, signed: signed, withCode: withCode);

  Money _same(Money other) {
    if (other.currency != currency) {
      throw ArgumentError('Нельзя складывать $currency и ${other.currency}: сначала конвертируйте по курсу');
    }
    return other;
  }

  @override
  int compareTo(Money other) => amount.compareTo(_same(other).amount);

  bool operator <(Money other) => compareTo(other) < 0;
  bool operator <=(Money other) => compareTo(other) <= 0;
  bool operator >(Money other) => compareTo(other) > 0;
  bool operator >=(Money other) => compareTo(other) >= 0;

  @override
  bool operator ==(Object other) =>
      other is Money && other.currency == currency && other.amount == amount;

  @override
  int get hashCode => Object.hash(amount, currency);

  @override
  String toString() => '${amount.toString()} $currency';
}
