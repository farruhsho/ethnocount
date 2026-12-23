import 'package:flutter_test/flutter_test.dart';
import 'package:ethnocount/presentation/common/forms/form_kit.dart';

Decimal d(String s) => Decimal.parse(s);

void main() {
  group('MoneyField.validateText', () {
    String? v(String? t, {String cur = 'USD', Decimal? max, Decimal? available, Decimal? min, bool allowZero = false, bool isRequired = true}) =>
        MoneyField.validateText(
          t,
          currency: cur,
          max: max,
          available: available,
          min: min,
          allowZero: allowZero,
          isRequired: isRequired,
        );

    test('пусто', () {
      expect(v(''), 'Введите сумму');
      expect(v('', isRequired: false), isNull);
    });
    test('не число', () => expect(v('12abc'), 'Введите число, например 1 250.50'));
    test('ноль', () {
      expect(v('0'), 'Сумма должна быть больше нуля');
      expect(v('0', allowZero: true), isNull);
    });
    test('отрицательная', () => expect(v('-5'), 'Сумма не может быть отрицательной'));
    test('точность валюты', () {
      expect(v('100,5', cur: 'UZS'), 'Для UZS копейки не используются');
      expect(v('1.234'), 'Не больше 2 знаков после точки');
      expect(v('1 234.50'), isNull);
    });
    test('предел 1e12', () {
      expect(v('1 000 000 000 001'), startsWith('Слишком большая сумма'));
    });
    test('остаток и максимум — с копейками, без округления', () {
      expect(v('100', available: d('99.5')), 'Недостаточно средств: доступно 99.50\u00A0USD');
      expect(v('100', max: d('99.5')), 'Не больше 99.50\u00A0USD');
      expect(v('99.50', available: d('99.5')), isNull);
    });
    test('минимум', () => expect(v('5', min: d('10')), 'Не меньше 10.00\u00A0USD'));
  });

  group('RateField.validateText', () {
    final ref = Rate.quoted(from: 'USD', to: 'UZS', value: d('12790'));

    test('пусто и ноль', () {
      expect(RateField.validateText('', from: 'UZS', to: 'USD'), 'Укажите курс: 1 USD = … UZS');
      expect(RateField.validateText('0', from: 'UZS', to: 'USD'), 'Укажите курс: 1 USD = … UZS');
    });
    test('одна валюта — курс не нужен', () {
      expect(RateField.validateText('', from: 'USD', to: 'USD'), isNull);
    });
    test('отклонение > 5% требует галочку «Курс подтверждаю»', () {
      expect(
        RateField.validateText('13 800', from: 'UZS', to: 'USD', reference: ref),
        'Проверьте курс или отметьте «Курс подтверждаю»',
      );
      expect(
        RateField.validateText('13 800', from: 'UZS', to: 'USD', reference: ref, confirmed: true),
        isNull,
      );
      expect(
        RateField.validateText('13 800', from: 'UZS', to: 'USD', reference: ref, requireConfirmation: false),
        isNull,
      );
    });
    test('в пределах порога — без вопросов', () {
      expect(RateField.validateText('12 780', from: 'UZS', to: 'USD', reference: ref), isNull);
    });
  });

  group('ReasonField.validateText', () {
    test('обязательная причина с минимальной длиной', () {
      expect(ReasonField.validateText('  '), 'Укажите причину — она попадёт в журнал');
      expect(ReasonField.validateText('ок'), 'Укажите причину (минимум 3 символа) — она попадёт в журнал');
      expect(ReasonField.validateText('abcd', minLength: 5),
          'Укажите причину (минимум 5 символов) — она попадёт в журнал');
      expect(ReasonField.validateText('Ошибка в сумме'), isNull);
      expect(ReasonField.validateText('', isRequired: false), isNull);
    });
  });
}
