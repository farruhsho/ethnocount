import 'package:flutter_test/flutter_test.dart';

import 'package:ethnocount/core/money/money.dart';
import 'package:ethnocount/domain/entities/purchase.dart';
import 'package:ethnocount/presentation/purchases/widgets/purchase_forms.dart';

Decimal d(String s) => Decimal.parse(s);

Purchase purchase({
  required double total,
  required String currency,
  required List<PurchasePayment> payments,
}) =>
    Purchase(
      id: 'p1',
      transactionCode: 'ETH-TX-1',
      branchId: 'b1',
      description: 'Тест',
      totalAmount: total,
      currency: currency,
      payments: payments,
      createdBy: 'u1',
      createdAt: DateTime(2026, 12, 1),
    );

PurchasePayment pay(String id, double amount, String currency) => PurchasePayment(
      accountId: id,
      accountName: 'Счёт $id',
      amount: amount,
      currency: currency,
      percentage: 0,
    );

void main() {
  group('purchaseTotalsByCurrency (FK-11)', () {
    test('суммы по валютам раздельно, без пересчёта и округления', () {
      final totals = purchaseTotalsByCurrency([
        (currency: 'USD', amount: d('100.10')),
        (currency: 'rub', amount: d('9000.55')),
        (currency: 'USD', amount: d('0.01')),
      ]);
      expect(totals, {'USD': d('100.11'), 'RUB': d('9000.55')});
    });

    test('пустой список — пустой итог', () {
      expect(purchaseTotalsByCurrency(const []), isEmpty);
    });
  });

  group('purchaseSettlementTotal', () {
    test('одна валюта — сумма как есть', () {
      final r = purchaseSettlementTotal(
        byCurrency: {'USD': d('100.10')},
        settlement: 'USD',
        multiplier: (_) => null,
      );
      expect(r.total, d('100.1'));
      expect(r.missing, isEmpty);
    });

    test('смешанные валюты — по справочному множителю, округление до 0.01', () {
      final r = purchaseSettlementTotal(
        byCurrency: {'USD': d('100'), 'UZS': d('12780')},
        settlement: 'USD',
        multiplier: (from) => from == 'UZS' ? d('0.00007824726134585289') : null,
      );
      expect(r.total, d('101'));
      expect(r.missing, isEmpty);
    });

    test('нет курса — итога нет, валюта в missing', () {
      final r = purchaseSettlementTotal(
        byCurrency: {'USD': d('100'), 'KZT': d('5000')},
        settlement: 'USD',
        multiplier: (_) => null,
      );
      expect(r.total, isNull);
      expect(r.missing, ['KZT']);
    });
  });

  group('scalePurchasePayments', () {
    test('одна валюта: строки сходятся с новой суммой до копейки', () {
      final p = purchase(total: 100, currency: 'USD', payments: [
        pay('a', 33.33, 'USD'),
        pay('b', 33.33, 'USD'),
        pay('c', 33.34, 'USD'),
      ]);
      final rows = scalePurchasePayments(p, d('99.99'));
      final sum = rows.fold<Decimal>(Decimal.zero, (s, r) => s + Decimal.parse('${r['amount']}'));
      expect(sum, d('99.99'));
      // Последняя строка получает остаток с копейками (раньше — целое число).
      expect(rows.last['amount'], isNot(equals((rows.last['amount'] as double).roundToDouble())));
    });

    test('смешанные валюты: каждая строка пропорционально, до 0.01', () {
      final p = purchase(total: 200, currency: 'USD', payments: [
        pay('a', 100, 'USD'),
        pay('b', 9000, 'RUB'),
      ]);
      final rows = scalePurchasePayments(p, d('300'));
      expect(rows[0]['amount'], 150.0);
      expect(rows[1]['amount'], 13500.0);
      expect(rows[1]['currency'], 'RUB');
    });

    test('нулевая старая сумма — пересчёта нет', () {
      final p = purchase(total: 0, currency: 'USD', payments: [pay('a', 0, 'USD')]);
      expect(scalePurchasePayments(p, d('10')), isEmpty);
    });
  });
}
