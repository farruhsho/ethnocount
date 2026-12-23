import 'package:flutter_test/flutter_test.dart';

import 'package:ethnocount/core/money/money.dart';
import 'package:ethnocount/domain/entities/enums.dart';
import 'package:ethnocount/domain/entities/transfer.dart';
import 'package:ethnocount/domain/services/transfer_quote.dart';

Decimal d(String v) => Decimal.parse(v);

void main() {
  group('Одна валюта', () {
    test('без комиссии: списание = сумма = получит', () {
      final q = TransferQuote.compute(amount: d('1000'), currency: 'USD');
      expect(q.isValid, isTrue);
      expect(q.isCrossCurrency, isFalse);
      expect(q.totalDebit, Money(d('1000'), 'USD'));
      expect(q.receiverGets, Money(d('1000'), 'USD'));
      expect(q.receiverGetsConverted, Money(d('1000'), 'USD'));
      expect(q.multiplier, Decimal.one);
    });

    test('fromTransfer: фикс. комиссия удерживается из перевода', () {
      final q = TransferQuote.compute(
        amount: d('1000'),
        currency: 'USD',
        commissionValue: d('15'),
      );
      expect(q.commission, Money(d('15'), 'USD'));
      expect(q.totalDebit, Money(d('1000'), 'USD'));
      expect(q.receiverGets, Money(d('985'), 'USD'));
      expect(q.commissionCredit, isNull);
    });

    test('fromSender: комиссия сверху списания', () {
      final q = TransferQuote.compute(
        amount: d('1000'),
        currency: 'USD',
        commissionValue: d('15'),
        commissionMode: CommissionMode.fromSender,
      );
      expect(q.totalDebit, Money(d('1015'), 'USD'));
      expect(q.receiverGets, Money(d('1000'), 'USD'));
    });

    test('toReceiver: комиссия добавляется получателю', () {
      final q = TransferQuote.compute(
        amount: d('1000'),
        currency: 'USD',
        commissionValue: d('15'),
        commissionMode: CommissionMode.toReceiver,
      );
      expect(q.totalDebit, Money(d('1000'), 'USD'));
      expect(q.receiverGets, Money(d('1015'), 'USD'));
    });

    test('процент считается точно, без double', () {
      final q = TransferQuote.compute(
        amount: d('333.33'),
        currency: 'USD',
        commissionType: CommissionType.percentage,
        commissionValue: d('1.5'),
      );
      expect(q.commission.amount, d('4.99995'));
      expect(q.receiverGets.amount, d('328.33005'));
      expect(q.isValid, isTrue);
    });

    test('копейки не теряются: 0.1 + 0.2', () {
      final q = TransferQuote.compute(
        amount: d('0.3'),
        currency: 'USD',
        commissionValue: d('0.1'),
        commissionMode: CommissionMode.fromSender,
      );
      expect(q.totalDebit.amount, d('0.4'));
    });
  });

  group('Кросс-валютный перевод', () {
    test('USD → UZS: курс «1 USD = 12 780 UZS»', () {
      final rate = Rate.quoted(from: 'USD', to: 'UZS', value: d('12780'));
      final q = TransferQuote.compute(
        amount: d('100'),
        currency: 'USD',
        toCurrency: 'UZS',
        rate: rate,
        commissionValue: d('1'),
      );
      expect(q.isCrossCurrency, isTrue);
      expect(q.receiverGets, Money(d('99'), 'USD'));
      expect(q.receiverGetsConverted, Money(d('1265220'), 'UZS'));
      expect(q.multiplier, d('12780'));
    });

    test('UZS → RUB: множитель — обратный курсу «1 RUB = 138 UZS»', () {
      final rate = Rate.quoted(from: 'UZS', to: 'RUB', value: d('138'));
      final q = TransferQuote.compute(
        amount: d('1380000'),
        currency: 'UZS',
        toCurrency: 'RUB',
        rate: rate,
      );
      expect(q.receiverGetsConverted, Money(d('10000'), 'RUB'));
      expect(q.rate!.label, contains('1 RUB = 138'));
      expect(q.multiplier! * d('138'), closeToDecimal(Decimal.one));
    });

    test('округление получит до точности валюты получения (UZS — 0 знаков)', () {
      final rate = Rate.quoted(from: 'USD', to: 'UZS', value: d('12783.33'));
      final q = TransferQuote.compute(
        amount: d('99.5'),
        currency: 'USD',
        toCurrency: 'UZS',
        rate: rate,
      );
      // 99.5 × 12 783.33 = 1 271 941.335 → 1 271 941
      expect(q.receiverGetsConverted, Money(d('1271941'), 'UZS'));
    });

    test('нет курса — проблема rateMissing и нет суммы получения', () {
      final q = TransferQuote.compute(amount: d('100'), currency: 'USD', toCurrency: 'UZS');
      expect(q.has(TransferQuoteIssue.rateMissing), isTrue);
      expect(q.receiverGetsConverted, isNull);
      expect(q.multiplier, isNull);
      expect(q.describe(TransferQuoteIssue.rateMissing), 'Укажите курс: 1 USD = … UZS');
    });

    test('курс другой пары не принимается', () {
      final q = TransferQuote.compute(
        amount: d('100'),
        currency: 'USD',
        toCurrency: 'UZS',
        rate: Rate.quoted(from: 'USD', to: 'RUB', value: d('92')),
      );
      expect(q.has(TransferQuoteIssue.rateMissing), isTrue);
    });

    test('курс справочника можно передать «обратной» стороной', () {
      final rate = Rate.fromMultiplier(from: 'UZS', to: 'USD', multiplier: d('0.0000782472613458529'));
      final q = TransferQuote.compute(
        amount: d('100'),
        currency: 'USD',
        toCurrency: 'UZS',
        rate: rate,
      );
      expect(q.isValid, isTrue);
      expect(q.receiverGetsConverted!.currency, 'UZS');
    });
  });

  group('Комиссия в другой валюте', () {
    test('фикс. EUR на USD-перевод пересчитывается курсом справочника', () {
      final q = TransferQuote.compute(
        amount: d('1000'),
        currency: 'USD',
        commissionValue: d('10'),
        commissionCurrency: 'EUR',
        commissionFxRate: d('1.085'),
      );
      expect(q.commission, Money(d('10.85'), 'USD'));
      expect(q.receiverGets, Money(d('989.15'), 'USD'));
      expect(q.isValid, isTrue);
    });

    test('без курса справочника — commissionFxMissing', () {
      final q = TransferQuote.compute(
        amount: d('1000'),
        currency: 'USD',
        commissionValue: d('10'),
        commissionCurrency: 'EUR',
      );
      expect(q.has(TransferQuoteIssue.commissionFxMissing), isTrue);
      expect(q.commissionInTransferCurrency, isNull);
      // Без курса комиссию не вычитаем вслепую.
      expect(q.receiverGets, Money(d('1000'), 'USD'));
    });

    test('процентная комиссия всегда в валюте перевода', () {
      final q = TransferQuote.compute(
        amount: d('1000'),
        currency: 'USD',
        commissionType: CommissionType.percentage,
        commissionValue: d('2'),
        commissionCurrency: 'EUR',
      );
      expect(q.commission, Money(d('20'), 'USD'));
      expect(q.isValid, isTrue);
    });

    test('сравнение «комиссия ≥ суммы» — в одной валюте', () {
      // 50 000 UZS комиссии на 10 USD перевод: в USD это ~3.9 — не больше.
      final ok = TransferQuote.compute(
        amount: d('10'),
        currency: 'USD',
        commissionValue: d('50000'),
        commissionCurrency: 'UZS',
        commissionFxRate: d('0.0000782'),
      );
      expect(ok.has(TransferQuoteIssue.commissionTooBig), isFalse);

      final tooBig = TransferQuote.compute(
        amount: d('3'),
        currency: 'USD',
        commissionValue: d('50000'),
        commissionCurrency: 'UZS',
        commissionFxRate: d('0.0000782'),
      );
      expect(tooBig.has(TransferQuoteIssue.commissionTooBig), isTrue);
    });
  });

  group('Режим fromAccount', () {
    test('комиссия зачисляется на счёт и не входит в списание', () {
      final q = TransferQuote.compute(
        amount: d('1000'),
        currency: 'USD',
        commissionValue: d('15'),
        commissionCurrency: 'USD',
        commissionMode: CommissionMode.fromAccount,
      );
      expect(q.totalDebit, Money(d('1000'), 'USD'));
      expect(q.receiverGets, Money(d('1000'), 'USD'));
      expect(q.commissionCredit, Money(d('15'), 'USD'));
    });

    test('фикс. комиссия на счёт в другой валюте — в валюте счёта', () {
      final q = TransferQuote.compute(
        amount: d('1000'),
        currency: 'USD',
        commissionValue: d('150000'),
        commissionCurrency: 'UZS',
        commissionMode: CommissionMode.fromAccount,
      );
      expect(q.commission, Money(d('150000'), 'UZS'));
      expect(q.totalDebit, Money(d('1000'), 'USD'));
      expect(q.isValid, isTrue);
    });

    test('процент на счёт в другой валюте — блокируется', () {
      final q = TransferQuote.compute(
        amount: d('1000'),
        currency: 'USD',
        commissionType: CommissionType.percentage,
        commissionValue: d('1'),
        commissionCurrency: 'UZS',
        commissionMode: CommissionMode.fromAccount,
      );
      expect(q.has(TransferQuoteIssue.commissionPercentForeignAccount), isTrue);
    });
  });

  group('Проверки', () {
    test('нулевая сумма', () {
      final q = TransferQuote.compute(amount: Decimal.zero, currency: 'USD');
      expect(q.has(TransferQuoteIssue.amountNotPositive), isTrue);
    });

    test('процент вне 0–100', () {
      final q = TransferQuote.compute(
        amount: d('100'),
        currency: 'USD',
        commissionType: CommissionType.percentage,
        commissionValue: d('120'),
      );
      expect(q.has(TransferQuoteIssue.commissionPercentOutOfRange), isTrue);
      expect(q.describe(TransferQuoteIssue.commissionPercentOutOfRange), 'Процент — от 0 до 100');
    });

    test('отрицательная комиссия', () {
      final q = TransferQuote.compute(
        amount: d('100'),
        currency: 'USD',
        commissionValue: d('-1'),
      );
      expect(q.has(TransferQuoteIssue.commissionNegative), isTrue);
      expect(q.receiverGets, Money(d('100'), 'USD'));
    });

    test('комиссия = сумма → commissionTooBig', () {
      final q = TransferQuote.compute(
        amount: d('100'),
        currency: 'USD',
        commissionValue: d('100'),
      );
      expect(q.has(TransferQuoteIssue.commissionTooBig), isTrue);
    });

    test('недостаточно средств учитывает режим fromSender', () {
      final q = TransferQuote.compute(
        amount: d('99.50'),
        currency: 'USD',
        commissionValue: d('1'),
        commissionMode: CommissionMode.fromSender,
        available: d('100'),
      );
      expect(q.has(TransferQuoteIssue.insufficientFunds), isTrue);
      expect(q.balanceAfter, Money(d('-0.5'), 'USD'));
      expect(
        q.describe(TransferQuoteIssue.insufficientFunds),
        'Недостаточно средств: доступно 100.00\u00A0USD, нужно 100.50\u00A0USD',
      );

      final ok = TransferQuote.compute(
        amount: d('99.50'),
        currency: 'USD',
        commissionValue: d('1'),
        available: d('100'),
      );
      expect(ok.has(TransferQuoteIssue.insufficientFunds), isFalse);
      expect(ok.balanceAfter, Money(d('0.5'), 'USD'));
    });

    test('валюта в любом регистре', () {
      final q = TransferQuote.compute(amount: d('1'), currency: ' usd ', toCurrency: 'usd');
      expect(q.currency, 'USD');
      expect(q.isCrossCurrency, isFalse);
    });
  });

  group('ofTransfer (было → стало)', () {
    Transfer build({
      double amount = 1000,
      double commission = 15,
      CommissionMode mode = CommissionMode.fromTransfer,
      String commissionCurrency = 'USD',
      double rate = 12780,
      double converted = 12588300,
    }) =>
        Transfer(
          id: 't',
          fromBranchId: 'b1',
          toBranchId: 'b2',
          fromAccountId: 'a1',
          toAccountId: '',
          amount: amount,
          currency: 'USD',
          toCurrency: 'UZS',
          exchangeRate: rate,
          convertedAmount: converted,
          commission: commission,
          commissionCurrency: commissionCurrency,
          commissionMode: mode,
          status: TransferStatus.created,
          createdBy: 'u',
          idempotencyKey: 'k',
          createdAt: DateTime(2026),
        );

    test('берёт сохранённые сервером значения', () {
      final q = TransferQuote.ofTransfer(build());
      expect(q.amount, Money(d('1000'), 'USD'));
      expect(q.receiverGets, Money(d('985'), 'USD'));
      expect(q.receiverGetsConverted, Money(d('12588300'), 'UZS'));
      expect(q.rate!.label, '1 USD = 12\u202F780 UZS');
      expect(q.totalDebit, Money(d('1000'), 'USD'));
    });

    test('fromSender добавляет комиссию к списанию', () {
      final q = TransferQuote.ofTransfer(build(mode: CommissionMode.fromSender));
      expect(q.totalDebit, Money(d('1015'), 'USD'));
    });

    test('fromAccount — комиссия в валюте счёта, не в списании', () {
      final q = TransferQuote.ofTransfer(
        build(mode: CommissionMode.fromAccount, commission: 150000, commissionCurrency: 'UZS'),
      );
      expect(q.commission, Money(d('150000'), 'UZS'));
      expect(q.commissionInTransferCurrency, isNull);
      expect(q.totalDebit, Money(d('1000'), 'USD'));
      expect(q.commissionCredit, Money(d('150000'), 'UZS'));
    });

    test('слабая → сильная: множитель восстанавливается в «1 RUB = 138 UZS»', () {
      final t = Transfer(
        id: 't',
        fromBranchId: 'b1',
        toBranchId: 'b2',
        fromAccountId: 'a1',
        toAccountId: '',
        amount: 1380000,
        currency: 'UZS',
        toCurrency: 'RUB',
        exchangeRate: 0.00724637681,
        convertedAmount: 10000,
        commission: 0,
        commissionCurrency: 'UZS',
        status: TransferStatus.created,
        createdBy: 'u',
        idempotencyKey: 'k',
        createdAt: DateTime(2026),
      );
      final q = TransferQuote.ofTransfer(t);
      expect(q.rate!.label, '1 RUB = 138 UZS');
    });
  });
}

Matcher closeToDecimal(Decimal expected, {String delta = '0.000000001'}) => predicate<Decimal>(
      (v) => (v - expected).abs() <= Decimal.parse(delta),
      '≈ $expected',
    );
