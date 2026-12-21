import 'package:flutter_test/flutter_test.dart';
import 'package:ethnocount/core/money/money.dart';

Decimal d(String s) => Decimal.parse(s);

/// Узкий неразрывный пробел (разделитель разрядов) и NBSP перед кодом.
const g = '\u202F';
const nb = '\u00A0';
const minus = '\u2212';

void main() {
  group('CurrencyCatalog', () {
    test('точность валют', () {
      for (final c in ['UZS', 'KZT', 'KGS']) {
        expect(CurrencyCatalog.minorUnits(c), 0, reason: c);
      }
      for (final c in ['USD', 'EUR', 'RUB', 'TRY', 'AED', 'CNY', 'USDT', 'TJS']) {
        expect(CurrencyCatalog.minorUnits(c), 2, reason: c);
      }
    });
    test('AED показывается кодом, а не арабской вязью', () {
      expect(CurrencyCatalog.symbol('AED'), 'AED');
    });
    test('неизвестная валюта — безопасный запасной вариант', () {
      final x = CurrencyCatalog.of('xyz');
      expect(x.code, 'XYZ');
      expect(x.minorUnits, 2);
      expect(CurrencyCatalog.isKnown('XYZ'), isFalse);
    });
    test('список по умолчанию: 11 валют, USD первым, без GBP', () {
      final codes = CurrencyCatalog.codes;
      expect(codes.length, 11);
      expect(codes.first, 'USD');
      expect(codes, isNot(contains('GBP')));
    });
    test('sorted — порядок справочника', () {
      expect(CurrencyCatalog.sorted(['UZS', 'zzz', 'USD', 'RUB']), ['USD', 'RUB', 'UZS', 'ZZZ']);
    });
  });

  group('MoneyFormat.format — точность по валюте', () {
    test('USD: 2 знака, группировка U+202F', () {
      expect(MoneyFormat.format(d('1234567.5'), 'USD'), '1${g}234${g}567.50${nb}USD');
    });
    test('UZS: без копеек', () {
      expect(MoneyFormat.format(d('120000000'), 'UZS'), '120${g}000${g}000${nb}UZS');
    });
    test('99.50 USD не округляется до 100', () {
      expect(MoneyFormat.format(d('99.5'), 'USD'), '99.50${nb}USD');
    });
    test('округление half-up до точности валюты', () {
      expect(MoneyFormat.format(d('1.005'), 'USD'), '1.01${nb}USD');
      expect(MoneyFormat.format(d('1234.5'), 'UZS'), '1${g}235${nb}UZS');
    });
    test('exact: в сводках копейки UZS не теряются', () {
      expect(MoneyFormat.format(d('1234567.8912'), 'UZS', exact: true), '1${g}234${g}567.8912${nb}UZS');
      expect(MoneyFormat.format(d('100'), 'USD', exact: true), '100.00${nb}USD');
      expect(MoneyFormat.format(d('0.123456789'), 'USD', exact: true), '0.12345679${nb}USD');
    });
    test('signed: явный знак для сальдо, без инверсии', () {
      expect(MoneyFormat.format(d('1200'), 'USD', signed: true), '+1${g}200.00${nb}USD');
      expect(MoneyFormat.format(d('-350'), 'USD', signed: true), '${minus}350.00${nb}USD');
      expect(MoneyFormat.format(Decimal.zero, 'USD', signed: true), '0.00${nb}USD');
    });
    test('без кода', () {
      expect(MoneyFormat.format(d('5'), 'RUB', withCode: false), '5.00');
    });
    test('formatDouble — мост для double', () {
      expect(MoneyFormat.formatDouble(0.1 + 0.2, 'USD'), '0.30${nb}USD');
      expect(MoneyFormat.formatDouble(double.nan, 'USD'), '—');
    });
  });

  group('MoneyFormat.number / forInput / group', () {
    test('group', () {
      expect(MoneyFormat.group('1'), '1');
      expect(MoneyFormat.group('123'), '123');
      expect(MoneyFormat.group('1234'), '1${g}234');
      expect(MoneyFormat.group('123456'), '123${g}456');
      expect(MoneyFormat.group('1234567'), '1${g}234${g}567');
    });
    test('forInput — все значащие знаки, без кода', () {
      expect(MoneyFormat.forInput(d('1234567.891')), '1${g}234${g}567.891');
      expect(MoneyFormat.forInput(d('-1000')), '-1${g}000');
      expect(MoneyFormat.forInput(d('0.5')), '0.5');
    });
    test('number с отрицательным значением', () {
      expect(MoneyFormat.number(d('-1234.5'), minFractionDigits: 2), '${minus}1${g}234.50');
    });
  });

  group('MoneyFormat.rate — до 6 значащих', () {
    test('целые курсы без хвоста .00', () {
      expect(MoneyFormat.rate(d('12780')), '12${g}780');
      expect(MoneyFormat.rate(d('12780.00')), '12${g}780');
    });
    test('мелкие курсы', () {
      expect(MoneyFormat.rate(d('0.0000782')), '0.0000782');
      expect(MoneyFormat.rate(d('0.00007782101167')), '0.000077821');
    });
    test('средние курсы', () {
      expect(MoneyFormat.rate(d('92.5')), '92.5');
      expect(MoneyFormat.rate(d('1.083456')), '1.08346');
      expect(MoneyFormat.rate(d('137.99999995')), '138');
    });
    test('6+ цифр в целой части — без дробной', () {
      expect(MoneyFormat.rate(d('1234567.89')), '1${g}234${g}568');
    });
  });

  group('MoneyFormat.percent', () {
    test('знак и точность', () {
      expect(MoneyFormat.percent(d('7.345')), '+7.3%');
      expect(MoneyFormat.percent(d('-0.08')), '${minus}0.1%');
      expect(MoneyFormat.percent(d('0.01')), '0%');
    });
  });

  group('Money', () {
    test('арифметика без double-хвостов', () {
      final a = Money.fromDouble(0.1, 'USD') + Money.fromDouble(0.2, 'USD');
      expect(a.amount, d('0.3'));
      expect(a.format(), '0.30${nb}USD');
    });
    test('нельзя складывать разные валюты', () {
      expect(() => Money(d('1'), 'USD') + Money(d('1'), 'UZS'), throwsArgumentError);
    });
    test('rounded — до минорной единицы валюты', () {
      expect(Money(d('1234567.8912'), 'UZS').rounded().amount, d('1234568'));
      expect(Money(d('10.005'), 'USD').rounded().amount, d('10.01'));
    });
    test('toApiString — строка для numeric', () {
      expect(Money(d('1234.50'), 'USD').toApiString(), '1234.5');
    });
  });
}
