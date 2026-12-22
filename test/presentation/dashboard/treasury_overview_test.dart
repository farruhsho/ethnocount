import 'package:ethnocount/core/theme/app_theme.dart';
import 'package:ethnocount/domain/entities/branch.dart';
import 'package:ethnocount/domain/entities/branch_account.dart';
import 'package:ethnocount/domain/entities/enums.dart';
import 'package:ethnocount/presentation/dashboard/widgets/treasury_overview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

Branch _branch(String id, String name, {String code = 'TS'}) => Branch(
      id: id,
      name: name,
      code: code,
      baseCurrency: 'USD',
      createdAt: DateTime(2026),
    );

BranchAccount _acc(String id, String branchId, String currency) =>
    BranchAccount(
      id: id,
      branchId: branchId,
      name: 'Касса $currency',
      type: AccountType.cash,
      currency: currency,
      createdAt: DateTime(2026),
    );

Widget _host(Widget child) => MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  group('currencyTotals', () {
    test('не складывает разные валюты и считает счета и филиалы', () {
      final totals = currencyTotals(
        {
          'a': [_acc('1', 'a', 'USD'), _acc('2', 'a', 'UZS')],
          'b': [_acc('3', 'b', 'usd')],
        },
        {'1': 100, '2': 5000000, '3': 50},
      );
      expect(totals.map((t) => t.currency), ['USD', 'UZS']);
      expect(totals.first.amount, 150);
      expect(totals.first.accounts, 2);
      expect(totals.first.branches, 2);
      expect(totals.last.amount, 5000000);
    });

    test('валюты с нулевым остатком идут в конце', () {
      final totals = currencyTotals(
        {
          'a': [_acc('1', 'a', 'USD'), _acc('2', 'a', 'RUB')],
        },
        {'2': 10},
      );
      expect(totals.map((t) => t.currency), ['RUB', 'USD']);
    });
  });

  test('pluralRu', () {
    expect(pluralRu(1, 'счёт', 'счёта', 'счетов'), '1 счёт');
    expect(pluralRu(3, 'счёт', 'счёта', 'счетов'), '3 счёта');
    expect(pluralRu(11, 'счёт', 'счёта', 'счетов'), '11 счетов');
    expect(pluralRu(22, 'счёт', 'счёта', 'счетов'), '22 счёта');
  });

  test('compactAmount', () {
    expect(compactAmount(1500000), '1.5 млн');
    expect(compactAmount(250000), '250 тыс');
    expect(compactAmount(980), '980');
  });

  testWidgets('герой без счетов показывает понятную пустую карточку',
      (tester) async {
    var tapped = false;
    await tester.pumpWidget(_host(
      TreasuryHeroCard(totals: const [], onEmptyAction: () => tapped = true),
    ));
    expect(find.text('Счетов пока нет'), findsOneWidget);
    await tester.tap(find.text('К филиалам'));
    expect(tapped, isTrue);
  });

  testWidgets('один филиал с одним счётом выглядит аккуратно', (tester) async {
    final accounts = {
      'a': [_acc('1', 'a', 'USD')],
    };
    final balances = {'1': 120.0};
    await tester.pumpWidget(_host(Column(
      children: [
        TreasuryHeroCard(totals: currencyTotals(accounts, balances)),
        BranchBalancesCard(
          branches: [_branch('a', 'Ташкент')],
          branchAccounts: accounts,
          balances: balances,
          pendingTransfers: const [],
        ),
      ],
    )));
    expect(tester.takeException(), isNull);
    expect(find.text('Мой филиал'), findsOneWidget);
    expect(find.text('Ташкент'), findsOneWidget);
    expect(find.text('120 USD'), findsOneWidget);
  });

  testWidgets('много филиалов сворачиваются, филиал без счетов не ломает вид',
      (tester) async {
    final branches = [
      for (var i = 0; i < 9; i++) _branch('b$i', 'Филиал $i', code: 'F$i'),
    ];
    await tester.pumpWidget(_host(BranchBalancesCard(
      branches: branches,
      branchAccounts: const {},
      balances: const {},
      pendingTransfers: const [],
    )));
    expect(tester.takeException(), isNull);
    expect(find.text('Показать ещё 3'), findsOneWidget);
    expect(find.text('Нет счетов'), findsNWidgets(6));
  });
}
