/// Деньги без `double`: справочник валют, разбор ввода, формат вывода, курсы.
///
/// ```dart
/// import 'package:ethnocount/core/money/money.dart';
///
/// final v = MoneyParser.tryParse('1 234,56');            // Decimal 1234.56
/// MoneyFormat.format(v!, 'USD');                          // «1 234.56 USD»
/// final r = Rate.quoted(from: 'UZS', to: 'USD', value: Decimal.parse('12780'));
/// r.label;                                                // «1 USD = 12 780 UZS»
/// r.multiplier('UZS', 'USD');                             // 1 / 12780
/// ```
library;

export 'package:decimal/decimal.dart' show Decimal;

export 'currency_catalog.dart';
export 'money_format.dart';
export 'money_parser.dart';
export 'money_value.dart';
export 'rate.dart';
