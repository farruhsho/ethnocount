import 'package:flutter_test/flutter_test.dart';
import 'package:ethnocount/core/money/money.dart';

Decimal d(String s) => Decimal.parse(s);

const g = '\u202F';

void main() {
  group('Rate — ориентация по CurrencyTier', () {
    test('USD/UZS: база USD при любом направлении операции', () {
      expect(Rate.orientation('USD', 'UZS'), ('USD', 'UZS'));
      expect(Rate.orientation('UZS', 'USD'), ('USD', 'UZS'));
    });
    test('UZS → RUB: «1 RUB = ? UZS»', () {
      expect(Rate.fieldLabel('UZS', 'RUB'), '1 RUB = ? UZS');
    });
    test('USDT → USD: USD сильнее (tier 20 < 21)', () {
      expect(Rate.orientation('USDT', 'USD'), ('USD', 'USDT'));
    });
    test('пара без порядка (неизвестная валюта): база — валюта «откуда»', () {
      expect(Rate.orientation('ABC', 'USD'), ('ABC', 'USD'));
      expect(Rate.fieldLabel('ABC', 'USD'), '1 ABC = ? USD');
    });
    test('одна валюта: «Курс», identity', () {
      expect(Rate.fieldLabel('USD', 'USD'), 'Курс');
      expect(Rate.identity('usd').multiplier('USD', 'USD'), Decimal.one);
    });
  });

  group('Rate — прямой и обратный курс', () {
    final r = Rate.quoted(from: 'UZS', to: 'USD', value: d('12500'));

    test('подписи', () {
      expect(r.label, '1 USD = 12${g}500 UZS');
      expect(r.inverseLabel, '1 UZS = 0.00008 USD');
    });
    test('множитель в обе стороны', () {
      expect(r.multiplier('USD', 'UZS'), d('12500'));
      expect(r.multiplier('UZS', 'USD'), d('0.00008'));
    });
    test('конвертация точная, с округлением до валюты', () {
      expect(r.convert(Money(d('100'), 'USD')), Money(d('1250000'), 'UZS'));
      expect(r.convert(Money(d('1285000000'), 'UZS')), Money(d('102800'), 'USD'));
      // 1 / 3 доллара в сумах → округление до целого сума
      final r3 = Rate.quoted(from: 'USD', to: 'UZS', value: d('12850'));
      expect(r3.convert(Money(d('1285000000'), 'UZS')), Money(d('100000'), 'USD'));
      expect(r3.convert(Money(d('1000'), 'UZS')), Money(d('0.08'), 'USD'));
    });
    test('чужая валюта — ошибка', () {
      expect(() => r.multiplier('USD', 'RUB'), throwsArgumentError);
      expect(() => r.convert(Money(d('1'), 'RUB')), throwsArgumentError);
    });
    test('курс ≤ 0 недопустим', () {
      expect(() => Rate.quoted(from: 'USD', to: 'UZS', value: Decimal.zero), throwsArgumentError);
      expect(Rate.tryParseQuoted('0', from: 'USD', to: 'UZS'), isNull);
      expect(Rate.tryParseQuoted('abc', from: 'USD', to: 'UZS'), isNull);
    });
    test('ввод оператора с запятой и пробелами', () {
      final p = Rate.tryParseQuoted('12 780,5', from: 'UZS', to: 'USD');
      expect(p!.value, d('12780.5'));
      expect(p.base, 'USD');
    });
  });

  group('Rate.fromMultiplier — из сырого множителя БД', () {
    test('правка UZS→RUB показывает «1 RUB = 138 UZS», а не 0.0072…', () {
      final r = Rate.fromMultiplier(from: 'UZS', to: 'RUB', multiplier: d('0.0072463768'));
      expect(r.base, 'RUB');
      expect(r.quote, 'UZS');
      expect(r.label, '1 RUB = 138 UZS');
      expect(r.inputText, '138');
      expect(r.multiplier('UZS', 'RUB').round(scale: 10), d('0.0072463768'));
    });
    test('множитель с малой точностью: 1/12850 при 8 знаках → 12 850', () {
      final r = Rate.fromMultiplier(from: 'UZS', to: 'USD', multiplier: d('0.00007782'));
      expect(r.value, d('12850'));
    });
    test('множитель из double (1/138) → 138', () {
      final r = Rate.fromMultiplierDouble(from: 'UZS', to: 'RUB', multiplier: 1 / 138);
      expect(r.value, d('138'));
    });
    test('нестандартный множитель — точное обратное', () {
      final r = Rate.fromMultiplier(from: 'UZS', to: 'USD', multiplier: d('0.000077777'));
      expect(r.multiplier('UZS', 'USD').round(scale: 9), d('0.000077777'));
    });
    test('сильная → слабая: множитель и есть котировка', () {
      final r = Rate.fromMultiplier(from: 'USD', to: 'UZS', multiplier: d('12780'));
      expect(r.value, d('12780'));
    });
    test('double-мост', () {
      final r = Rate.fromMultiplierDouble(from: 'USD', to: 'KZT', multiplier: 522.5);
      expect(r.value, d('522.5'));
      expect(() => Rate.fromMultiplierDouble(from: 'USD', to: 'KZT', multiplier: double.nan), throwsArgumentError);
    });
  });

  group('Rate — отклонение от справочного', () {
    final ref = Rate.quoted(from: 'USD', to: 'UZS', value: d('12790'));

    test('отклонение в % со знаком', () {
      final r = Rate.quoted(from: 'UZS', to: 'USD', value: d('13724'));
      expect(r.deviationPercent(ref), d('7.3026'));
      expect(r.deviatesFrom(ref), isTrue);
    });
    test('в пределах порога', () {
      final r = Rate.quoted(from: 'USD', to: 'UZS', value: d('12780'));
      expect(r.deviationPercent(ref), d('-0.0782'));
      expect(r.deviatesFrom(ref), isFalse);
    });
    test('справочник записан в обратную сторону — сравнение корректно', () {
      final refInverse = Rate.fromMultiplier(from: 'UZS', to: 'USD', multiplier: d('0.00008'));
      final r = Rate.quoted(from: 'USD', to: 'UZS', value: d('12500'));
      expect(r.deviationPercent(refInverse), Decimal.zero);
    });
    test('свой порог', () {
      final r = Rate.quoted(from: 'USD', to: 'UZS', value: d('13000'));
      expect(r.deviatesFrom(ref, thresholdPercent: d('1')), isTrue);
      expect(r.deviatesFrom(ref), isFalse);
    });
  });
}
