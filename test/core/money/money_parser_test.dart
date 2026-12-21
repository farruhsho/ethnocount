import 'package:flutter_test/flutter_test.dart';
import 'package:ethnocount/core/money/money.dart';

Decimal d(String s) => Decimal.parse(s);

void main() {
  group('MoneyParser.parse — разделители', () {
    final ok = <String, String>{
      '1234.56': '1234.56',
      '1234,56': '1234.56',
      '0,5': '0.5',
      ',5': '0.5',
      '5,': '5',
      '1 234,56': '1234.56',
      '1 234.56': '1234.56',
      '1\u00A0234\u00A0567,89': '1234567.89', // NBSP
      '1\u202F234\u202F567.89': '1234567.89', // узкий неразрывный
      '1\u2009234': '1234', // тонкий пробел
      '1,234.56': '1234.56', // en
      '1.234,56': '1234.56', // de/ru
      '1,234,567': '1234567', // повтор = группировка
      '1.234.567': '1234567',
      "1'234'567.5": '1234567.5', // швейцарский апостроф
      '007': '7',
      '0.10': '0.1',
      '+100': '100',
      '  42  ': '42',
    };
    ok.forEach((input, expected) {
      test('«$input» → $expected', () {
        final r = MoneyParser.parse(input);
        expect(r.isOk, isTrue, reason: '$r');
        expect(r.value, d(expected));
      });
    });
  });

  group('MoneyParser.parse — валюта по краям', () {
    test('«12 500,00 сум» → 12500', () {
      expect(MoneyParser.tryParse('12 500,00 сум'), d('12500'));
    });
    test('«1 234 567,89 ₽» → 1234567.89', () {
      expect(MoneyParser.tryParse('1 234 567,89 ₽'), d('1234567.89'));
    });
    test('«USD 100» и «\$100» → 100', () {
      expect(MoneyParser.tryParse('USD 100'), d('100'));
      expect(MoneyParser.tryParse(r'$100'), d('100'));
    });
    test('«100 руб.» → 100', () {
      expect(MoneyParser.tryParse('100 руб.'), d('100'));
    });
  });

  group('MoneyParser.parse — мусор', () {
    for (final input in [
      'abc',
      '12abc34',
      '1.2,3', // группа «.» не по 3 цифры
      '1,23,4',
      '1..2',
      '1,,2',
      '.',
      ',',
      '-',
      '1e5',
      'NaN',
      'Infinity',
      '--5',
      '1.234.5,6.7',
    ]) {
      test('«$input» → invalid', () {
        expect(MoneyParser.parse(input).error, MoneyParseError.invalid);
      });
    }

    test('пусто и пробелы → empty', () {
      expect(MoneyParser.parse('').error, MoneyParseError.empty);
      expect(MoneyParser.parse('   ').error, MoneyParseError.empty);
      expect(MoneyParser.parse(null).error, MoneyParseError.empty);
    });
  });

  group('MoneyParser.parse — знак', () {
    test('минус запрещён по умолчанию', () {
      expect(MoneyParser.parse('-5').error, MoneyParseError.negative);
      expect(MoneyParser.parse('−5').error, MoneyParseError.negative);
    });
    test('минус разрешён флагом', () {
      expect(MoneyParser.tryParse('-5,5', allowNegative: true), d('-5.5'));
      expect(MoneyParser.tryParse('−1 000', allowNegative: true), d('-1000'));
    });
    test('«-0» — это ноль, не ошибка', () {
      expect(MoneyParser.tryParse('-0'), Decimal.zero);
    });
  });

  group('MoneyParser.parse — предел 1e12', () {
    test('ровно 1e12 допустимо', () {
      expect(MoneyParser.tryParse('1 000 000 000 000'), d('1000000000000'));
    });
    test('больше 1e12 — tooLarge', () {
      expect(MoneyParser.parse('1000000000000.01').error, MoneyParseError.tooLarge);
      expect(MoneyParser.parse('99999999999999999999').error, MoneyParseError.tooLarge);
    });
    test('свой предел', () {
      expect(MoneyParser.parse('101', max: d('100')).error, MoneyParseError.tooLarge);
      expect(MoneyParser.tryParse('100', max: d('100')), d('100'));
    });
  });

  group('MoneyParser.parse — точность валюты', () {
    test('UZS (0 знаков): 100.5 — tooPrecise, 100.00 — ок', () {
      final uzs = CurrencyCatalog.minorUnits('UZS');
      expect(MoneyParser.parse('100,5', maxFractionDigits: uzs).error, MoneyParseError.tooPrecise);
      expect(MoneyParser.tryParse('100,00', maxFractionDigits: uzs), d('100'));
    });
    test('USD (2 знака): 1.234 — tooPrecise, 1.23 — ок', () {
      expect(MoneyParser.parse('1.234', maxFractionDigits: 2).error, MoneyParseError.tooPrecise);
      expect(MoneyParser.tryParse('1.23', maxFractionDigits: 2), d('1.23'));
    });
  });

  group('MoneyParser.normalize', () {
    test('канонический вид', () {
      expect(MoneyParser.normalize('1 234,50'), '1234.50');
      expect(MoneyParser.normalize('-1 234'), '-1234');
      expect(MoneyParser.normalize('abc'), isNull);
    });
  });
}
