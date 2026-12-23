import 'package:flutter/material.dart';

import 'package:ethnocount/core/constants/app_colors.dart';
import 'package:ethnocount/core/icons/app_icons.dart';
import 'package:ethnocount/core/money/money.dart';
import 'package:ethnocount/domain/entities/branch_account.dart';
import 'package:ethnocount/domain/entities/enums.dart';

/// Иконка типа счёта (касса / карта / резерв / транзит).
IconData accountTypeIcon(AccountType type) {
  switch (type) {
    case AccountType.cash:
      return AppIcons.payments;
    case AccountType.card:
      return AppIcons.credit_card;
    case AccountType.reserve:
      return AppIcons.lock_outline;
    case AccountType.transit:
      return AppIcons.local_shipping;
  }
}

/// Цвет-метка типа счёта (из палитры проекта).
Color accountTypeColor(AccountType type) {
  switch (type) {
    case AccountType.cash:
      return AppColors.primary;
    case AccountType.card:
      return AppColors.secondary;
    case AccountType.reserve:
      return AppColors.warning;
    case AccountType.transit:
      return AppColors.info;
  }
}

/// Подпись счёта: «Касса USD •••1234».
String accountLabel(BranchAccount a) {
  final mask = (a.cardLast4 ?? '').isNotEmpty ? ' •••${a.cardLast4}' : '';
  return '${a.name}$mask';
}

/// Выбор счёта выдачи перевода (карта / касса) с типом, валютой и
/// балансом. Счета другой валюты видны, но недоступны — сервер их
/// отклонит. Выдача проводится по модели net-0 (поступление + выдача
/// одной операцией), поэтому баланс счёта — справочный.
class PayoutAccountPicker extends StatelessWidget {
  const PayoutAccountPicker({
    super.key,
    required this.accounts,
    required this.expectedCurrency,
    required this.selectedId,
    required this.onChanged,
    this.balances = const <String, double>{},
    this.label = 'Откуда выдаём',
    this.errorText,
  });

  final List<BranchAccount> accounts;
  final String expectedCurrency;
  final String? selectedId;
  final ValueChanged<String>? onChanged;

  /// Балансы по `account_id` (из `DashboardBloc.state.accountBalances`).
  final Map<String, double> balances;
  final String label;
  final String? errorText;

  /// Сортировка: сначала нужная валюта, затем касса → карта → резерв →
  /// транзит, затем по имени.
  static List<BranchAccount> sorted(List<BranchAccount> accounts, String currency) {
    int typeRank(BranchAccount x) => switch (x.type) {
          AccountType.cash => 0,
          AccountType.card => 1,
          AccountType.reserve => 2,
          AccountType.transit => 3,
        };
    return [...accounts]..sort((a, b) {
        final byCur = (a.currency == currency ? 0 : 1).compareTo(b.currency == currency ? 0 : 1);
        if (byCur != 0) return byCur;
        final byType = typeRank(a).compareTo(typeRank(b));
        if (byType != 0) return byType;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final list = sorted(accounts, expectedCurrency);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 6),
          child: Text(
            label,
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
          ),
        ),
        if (list.isEmpty)
          Text(
            'В филиале получателя нет счетов в $expectedCurrency — создайте счёт, чтобы выдать перевод',
            style: TextStyle(fontSize: 12, color: scheme.error),
          ),
        for (final a in list)
          _PayoutAccountTile(
            account: a,
            balance: balances[a.id],
            expectedCurrency: expectedCurrency,
            selected: a.id == selectedId,
            onTap: onChanged == null ? null : () => onChanged!(a.id),
          ),
        if (errorText != null)
          Padding(
            padding: const EdgeInsets.only(top: 2, left: 4),
            child: Text(errorText!, style: TextStyle(fontSize: 12, color: scheme.error)),
          ),
      ],
    );
  }
}

class _PayoutAccountTile extends StatelessWidget {
  const _PayoutAccountTile({
    required this.account,
    required this.balance,
    required this.expectedCurrency,
    required this.selected,
    required this.onTap,
  });

  final BranchAccount account;
  final double? balance;
  final String expectedCurrency;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final wrongCurrency = account.currency != expectedCurrency;
    final disabled = wrongCurrency || onTap == null;
    final tint = accountTypeColor(account.type);
    final mono = TextStyle(
      fontSize: 11.5,
      fontFamily: 'JetBrains Mono',
      fontFeatures: const [FontFeature.tabularFigures()],
      color: scheme.onSurfaceVariant,
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Semantics(
        selected: selected,
        button: true,
        enabled: !disabled,
        label: '${accountLabel(account)}, ${account.currency}',
        child: Material(
          color: selected
              ? tint.withValues(alpha: 0.10)
              : scheme.surfaceContainerHighest.withValues(alpha: disabled ? 0.4 : 0.2),
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: disabled ? null : onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 52),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: selected ? tint : scheme.outline.withValues(alpha: 0.2),
                  width: selected ? 1.4 : 0.6,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: tint.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    alignment: Alignment.center,
                    child: Icon(accountTypeIcon(account.type), size: 18, color: tint),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          accountLabel(account),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: disabled ? scheme.onSurfaceVariant : scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Wrap(
                          spacing: 8,
                          runSpacing: 2,
                          children: [
                            Text(account.type.displayName, style: TextStyle(fontSize: 11, color: tint)),
                            Text(
                              account.currency,
                              style: mono.copyWith(
                                fontWeight: FontWeight.w700,
                                color: wrongCurrency ? scheme.error : null,
                              ),
                            ),
                            if (balance != null && balance!.isFinite)
                              Text(
                                'Баланс: ${MoneyFormat.formatDouble(balance!, account.currency, exact: true)}',
                                style: mono,
                              ),
                            if (wrongCurrency)
                              Text(
                                'другая валюта',
                                style: TextStyle(fontSize: 11, color: scheme.error, fontWeight: FontWeight.w600),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (selected) Icon(AppIcons.check_circle, size: 20, color: tint),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
