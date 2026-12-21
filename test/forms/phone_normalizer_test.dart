import 'package:flutter_test/flutter_test.dart';
import 'package:ethnocount/presentation/common/forms/phone_field.dart';

String? e164(String raw, PhoneCountry def) => PhoneNormalizer.toE164(raw, defaultCountry: def);

void main() {
  group('Местные форматы → E.164', () {
    test('РФ: «8 900 …» → +7', () {
      expect(e164('8 900 123 45 67', PhoneCountry.ru), '+79001234567');
      expect(e164('8 (900) 123-45-67', PhoneCountry.ru), '+79001234567');
      expect(e164('900 123 45 67', PhoneCountry.ru), '+79001234567');
    });
    test('привычка «8…» работает и в филиале другой страны', () {
      expect(e164('89001234567', PhoneCountry.uz), '+79001234567');
      expect(e164('89001234567', PhoneCountry.kg), '+79001234567');
    });
    test('UZ: 9 цифр → +998, «8 90 …» → +998', () {
      expect(e164('90 123 45 67', PhoneCountry.uz), '+998901234567');
      expect(e164('901234567', PhoneCountry.uz), '+998901234567');
      expect(e164('8 90 123 45 67', PhoneCountry.uz), '+998901234567');
    });
    test('UZ-номер не становится турецким (+90)', () {
      final n = PhoneNormalizer.normalize('90 123 45 67', defaultCountry: PhoneCountry.uz);
      expect(n.country, PhoneCountry.uz);
      expect(n.e164, startsWith('+998'));
    });
    test('KG: 9 цифр → +996, «0555 …» → +996', () {
      expect(e164('555 123 456', PhoneCountry.kg), '+996555123456');
      expect(e164('0555 123 456', PhoneCountry.kg), '+996555123456');
      expect(e164('700123456', PhoneCountry.kg), '+996700123456');
    });
    test('KZ: «8 701 …» → +7, страна KZ', () {
      final n = PhoneNormalizer.normalize('8 701 123 45 67', defaultCountry: PhoneCountry.kz);
      expect(n.e164, '+77011234567');
      expect(n.country, PhoneCountry.kz);
    });
    test('TJ: 9 цифр → +992', () {
      expect(e164('92 712 3456', PhoneCountry.tj), '+992927123456');
    });
    test('TR: «0532 …» и 10 цифр → +90', () {
      expect(e164('0532 123 45 67', PhoneCountry.tr), '+905321234567');
      expect(e164('532 123 45 67', PhoneCountry.tr), '+905321234567');
    });
    test('AE: «050 …» → +971', () {
      expect(e164('050 123 4567', PhoneCountry.ae), '+971501234567');
    });
    test('CN: 11 цифр → +86', () {
      expect(e164('138 1234 5678', PhoneCountry.cn), '+8613812345678');
    });
  });

  group('Международные форматы', () {
    test('с «+» — страна по номеру, а не по филиалу', () {
      final n = PhoneNormalizer.normalize('+998 90 123 45 67', defaultCountry: PhoneCountry.ru);
      expect(n.e164, '+998901234567');
      expect(n.country, PhoneCountry.uz);
      expect(n.formatted, '+998 90 123 45 67');
    });
    test('код страны без «+»', () {
      expect(e164('998901234567', PhoneCountry.ru), '+998901234567');
      expect(e164('79001234567', PhoneCountry.uz), '+79001234567');
      expect(e164('996555123456', PhoneCountry.uz), '+996555123456');
    });
    test('префикс «00»', () {
      expect(e164('00998901234567', PhoneCountry.ru), '+998901234567');
    });
  });

  group('Валидация длины', () {
    test('неполный номер — не валиден', () {
      expect(PhoneNormalizer.normalize('+7 900 12', defaultCountry: PhoneCountry.ru).isValid, isFalse);
      expect(PhoneNormalizer.normalize('90 123', defaultCountry: PhoneCountry.uz).isValid, isFalse);
    });
    test('мусор и пусто', () {
      expect(PhoneNormalizer.normalize('abc', defaultCountry: PhoneCountry.uz).isValid, isFalse);
      expect(PhoneNormalizer.normalize('', defaultCountry: PhoneCountry.uz).isEmpty, isTrue);
    });
    test('тексты ошибок по стране', () {
      expect(PhoneField.validateText('90 123', defaultCountry: PhoneCountry.uz),
          'Номер для Узбекистана: +998 XX XXX XX XX');
      expect(PhoneField.validateText('', isRequired: true), 'Введите номер телефона');
      expect(PhoneField.validateText(''), isNull);
      expect(PhoneField.validateText('+7 900 123 45 67'), isNull);
    });
  });

  group('PhoneCountry', () {
    test('по ISO и по валюте филиала', () {
      expect(PhoneCountry.fromIso('kg'), PhoneCountry.kg);
      expect(PhoneCountry.fromIso('US'), isNull);
      expect(PhoneCountry.forCurrency('UZS'), PhoneCountry.uz);
      expect(PhoneCountry.forCurrency('RUB'), PhoneCountry.ru);
      expect(PhoneCountry.forCurrency('USD'), isNull);
    });
  });
}
