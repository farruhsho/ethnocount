import 'package:flutter_test/flutter_test.dart';

import 'package:ethnocount/core/money/money.dart';
import 'package:ethnocount/domain/entities/exchange_rate.dart';
import 'package:ethnocount/presentation/exchange_rates/reference_rates.dart';
import 'package:ethnocount/presentation/exchange_rates/widgets/set_rate_form.dart';

ExchangeRate rec(String from, String to, double rate, DateTime at) => ExchangeRate(
      id: '$from$to${at.millisecondsSinceEpoch}',
      fromCurrency: from,
      toCurrency: to,
      rate: rate,
      setBy: 'u1',
      effectiveAt: at,
      createdAt: at,
    );

void main() {
  group('ReferenceRates.fromList', () {
    final t1 = DateTime(2026, 12, 1);
    final t2 = DateTime(2026, 12, 2);

    test('берёт последнюю прямую запись', () {
      final ref = ReferenceRates.fromList(
        [rec('USD', 'UZS', 12700, t1), rec('USD', 'UZS', 12780, t2)],
        'USD',
        'UZS',
      );
      expect(ref, isNotNull);
      expect(ref!.isInverse, isFalse);
      expect(ref.serverMultiplier, Decimal.parse('12780.0'));
      expect(ref.rate.label, contains('1 USD ='));
    });

    test('нет прямой — обратная запись, множитель 1/rate как на сервере', () {
      final ref = ReferenceRates.fromList([rec('USD', 'UZS', 12780, t1)], 'UZS', 'USD');
      expect(ref, isNotNull);
      expect(ref!.isInverse, isTrue);
      expect(ref.serverMultiplier, Decimal.parse((1.0 / 12780).toString()));
      // Котировка всегда «1 сильная = X слабой».
      expect(ref.rate.label, startsWith('1 USD ='));
    });

    test('прямая запись важнее более свежей обратной (как private.fx_rate)', () {
      final ref = ReferenceRates.fromList(
        [rec('UZS', 'USD', 1 / 13000, t2), rec('USD', 'UZS', 12780, t1)],
        'USD',
        'UZS',
      );
      expect(ref!.isInverse, isFalse);
    });

    test('пары нет — null; одинаковые валюты — null', () {
      expect(ReferenceRates.fromList([rec('USD', 'UZS', 12780, t1)], 'USD', 'RUB'), isNull);
      expect(ReferenceRates.fromList([rec('USD', 'UZS', 12780, t1)], 'USD', 'USD'), isNull);
    });
  });

  group('rateRecordsToWrite', () {
    test('записей нет — сильная → слабая', () {
      expect(rateRecordsToWrite(a: 'UZS', b: 'USD', hasDirect: false, hasInverse: false), [('USD', 'UZS')]);
    });

    test('есть только обратная — обновляем её направление', () {
      expect(rateRecordsToWrite(a: 'USD', b: 'UZS', hasDirect: false, hasInverse: true), [('UZS', 'USD')]);
    });

    test('есть только прямая — пишем прямую', () {
      expect(rateRecordsToWrite(a: 'USD', b: 'UZS', hasDirect: true, hasInverse: false), [('USD', 'UZS')]);
    });

    test('есть обе — пишем обе, чтобы ни одна не устарела', () {
      expect(
        rateRecordsToWrite(a: 'USD', b: 'UZS', hasDirect: true, hasInverse: true),
        [('USD', 'UZS'), ('UZS', 'USD')],
      );
    });
  });
}
