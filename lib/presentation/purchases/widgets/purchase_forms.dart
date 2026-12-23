import 'dart:async';

import 'package:ethnocount/core/constants/field_limits.dart';
import 'package:decimal/decimal.dart' show RationalExt;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/di/injection.dart';
import 'package:ethnocount/core/icons/app_icons.dart';
import 'package:ethnocount/core/utils/branch_access.dart';
import 'package:ethnocount/domain/entities/branch.dart';
import 'package:ethnocount/domain/entities/branch_account.dart';
import 'package:ethnocount/domain/entities/client.dart';
import 'package:ethnocount/domain/entities/purchase.dart';
import 'package:ethnocount/domain/repositories/branch_repository.dart';
import 'package:ethnocount/domain/repositories/ledger_repository.dart';
import 'package:ethnocount/presentation/auth/bloc/auth_bloc.dart';
import 'package:ethnocount/presentation/clients/widgets/create_client_form.dart';
import 'package:ethnocount/presentation/common/forms/form_kit.dart';
import 'package:ethnocount/presentation/common/forms/form_kit_style.dart';
import 'package:ethnocount/presentation/exchange_rates/reference_rates.dart';
import 'package:ethnocount/presentation/purchases/bloc/purchase_bloc.dart';

/// Сколько ждать ответа сервера по покупке.
const Duration _kOpTimeout = Duration(seconds: 60);

Decimal _dec(double v, String currency) => Money.fromDouble(v, currency).amount;

/// Суммы строк оплаты по валютам — без пересчёта и без округления
/// («100.00 USD + 9 000.00 RUB», а не «9 100 USD»).
Map<String, Decimal> purchaseTotalsByCurrency(Iterable<({String currency, Decimal amount})> lines) {
  final result = <String, Decimal>{};
  for (final l in lines) {
    final c = l.currency.trim().toUpperCase();
    result[c] = (result[c] ?? Decimal.zero) + l.amount;
  }
  return result;
}

/// Итог в валюте расчёта так, как его проверяет сервер (`create_purchase`,
/// миграция 007): строки в другой валюте умножаются на справочный курс
/// `fx_rate(валюта строки → валюта расчёта)`. Округление — до 0.01 (сервер
/// сверяет итог с допуском 0.01). `missing` — валюты без курса в справочнике.
({Decimal? total, List<String> missing}) purchaseSettlementTotal({
  required Map<String, Decimal> byCurrency,
  required String settlement,
  required Decimal? Function(String from) multiplier,
}) {
  final settle = settlement.trim().toUpperCase();
  var sum = Decimal.zero;
  final missing = <String>[];
  for (final e in byCurrency.entries) {
    if (e.key == settle) {
      sum += e.value;
      continue;
    }
    final m = multiplier(e.key);
    if (m == null) {
      missing.add(e.key);
    } else {
      sum += e.value * m;
    }
  }
  if (missing.isNotEmpty) return (total: null, missing: missing);
  return (total: sum.round(scale: 2), missing: const <String>[]);
}

/// Пропорциональный пересчёт строк оплаты при изменении суммы покупки.
/// Деньги — в `Decimal`: строки округляются до 0.01, а если все строки в
/// валюте покупки, последняя получает остаток — сумма строк совпадает с
/// новой суммой до копейки (раньше последняя строка округлялась до целых).
List<Map<String, dynamic>> scalePurchasePayments(Purchase purchase, Decimal newTotal) {
  final ps = purchase.payments;
  final oldTotal = _dec(purchase.totalAmount, purchase.currency);
  if (ps.isEmpty || oldTotal <= Decimal.zero) return const [];
  final sameCurrency = ps.every((p) => p.currency.toUpperCase() == purchase.currency.toUpperCase());
  final result = <Map<String, dynamic>>[];
  var acc = Decimal.zero;
  for (var i = 0; i < ps.length; i++) {
    final p = ps[i];
    final Decimal amount;
    if (sameCurrency && i == ps.length - 1) {
      amount = newTotal - acc;
    } else {
      amount = (_dec(p.amount, p.currency) * newTotal / oldTotal)
          .toDecimal(scaleOnInfinitePrecision: 12)
          .round(scale: 2);
    }
    acc += amount;
    result.add({
      'accountId': p.accountId,
      'accountName': p.accountName,
      'amount': amount.toDouble(),
      'currency': p.currency,
      if (p.accountType != null) 'accountType': p.accountType!.name,
      'percentage': newTotal == Decimal.zero
          ? 0.0
          : (amount * Decimal.fromInt(100) / newTotal).toDecimal(scaleOnInfinitePrecision: 6).toDouble(),
    });
  }
  return result;
}

List<String> _categoriesOf(List<Purchase> purchases, [String? extra]) {
  final set = <String>{
    for (final p in purchases)
      if (p.category != null && p.category!.trim().isNotEmpty) p.category!.trim(),
    if (extra != null && extra.trim().isNotEmpty) extra.trim(),
  };
  final list = set.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return list;
}

bool _matchClient(Client c, String query) {
  final q = query.trim().toLowerCase().replaceAll('ё', 'е');
  if (q.isEmpty) return true;
  final qDigits = query.replaceAll(RegExp(r'\D'), '');
  if (c.name.toLowerCase().replaceAll('ё', 'е').contains(q)) return true;
  if (c.counterpartyId.toLowerCase().contains(q)) return true;
  if (c.clientCode.toLowerCase().contains(q)) return true;
  if (qDigits.isNotEmpty && c.phone.isNotEmpty) {
    final digits = c.phone.replaceAll(RegExp(r'\D'), '');
    if (digits.contains(qDigits)) return true;
  }
  return false;
}

// ─── Новая покупка ────────────────────────────────────────────────────────

/// Новая покупка (F12): филиал, клиент (поиск), описание, категория из
/// справочника (можно добавить новую), строки «Оплачено из» (счёт + сумма в
/// валюте счёта с «Доступно»). Итог — раздельно по валютам, без округления;
/// сумма в валюте расчёта считается по справочному курсу так же, как
/// сервер. Перед записью — сводка со списаниями и остатками счетов;
/// окно закрывается только после ответа сервера.
Future<bool> showCreatePurchaseForm({
  required BuildContext context,
  required List<Branch> branches,
  required List<Client> clients,
}) async {
  final bloc = context.read<PurchaseBloc>();
  final ok = await showAppForm<bool>(
    context: context,
    title: 'Новая покупка',
    size: AppFormSize.large,
    builder: (_) => BlocProvider<PurchaseBloc>.value(
      value: bloc,
      child: CreatePurchaseForm(branches: branches, clients: clients),
    ),
  );
  return ok ?? false;
}

class _PayRow {
  _PayRow();

  final Key key = UniqueKey();
  final MoneyEditingController amount = MoneyEditingController();
  BranchAccount? account;

  String? get currency => account?.currency.toUpperCase();
}

/// Тело формы «Новая покупка» (нужен `PurchaseBloc`, `AuthBloc`).
class CreatePurchaseForm extends StatefulWidget {
  const CreatePurchaseForm({super.key, required this.branches, required this.clients});

  final List<Branch> branches;
  final List<Client> clients;

  @override
  State<CreatePurchaseForm> createState() => _CreatePurchaseFormState();
}

class _CreatePurchaseFormState extends State<CreatePurchaseForm> {
  final _formKey = GlobalKey<FormState>();
  final _desc = TextEditingController();
  final _rates = ReferenceRates();
  final List<_PayRow> _rows = [_PayRow()];

  Branch? _branch;
  Client? _client;
  String? _category;
  String? _settlement;
  bool _settlementTouched = false;

  List<BranchAccount> _accounts = const [];
  Map<String, double> _balances = const {};
  bool _accountsLoading = false;
  StreamSubscription<List<BranchAccount>>? _accountsSub;

  /// Справочные курсы «валюта строки → валюта расчёта».
  final Map<String, ReferenceRate?> _refs = {};
  final Set<String> _refsLoading = {};

  @override
  void initState() {
    super.initState();
    final branches = _allowedBranches;
    if (branches.isNotEmpty) _branch = branches.first;
    if (_branch != null) _loadAccounts(_branch!.id, initial: true);
  }

  @override
  void dispose() {
    _accountsSub?.cancel();
    _desc.dispose();
    for (final r in _rows) {
      r.amount.dispose();
    }
    super.dispose();
  }

  List<Branch> get _allowedBranches =>
      filterBranchesByAccess(widget.branches, context.read<AuthBloc>().state.user);

  void _loadAccounts(String branchId, {bool initial = false}) {
    _accountsSub?.cancel();
    void reset() {
      _accounts = const [];
      _balances = const {};
      _accountsLoading = true;
    }

    if (initial) {
      reset();
    } else {
      setState(reset);
    }
    _accountsSub = sl<BranchRepository>().watchBranchAccounts(branchId).listen(
      (accs) {
        if (!mounted || _branch?.id != branchId) return;
        final active = accs.where((a) => a.isActive).toList();
        setState(() {
          _accounts = active;
          _accountsLoading = false;
          if (active.length == 1) {
            for (final r in _rows) {
              r.account ??= active.first;
            }
          }
          _syncSettlement();
        });
        _ensureRefs();
      },
      onError: (_) {
        if (mounted) setState(() => _accountsLoading = false);
      },
    );
    sl<LedgerRepository>().getBranchBalances(branchId).then((r) {
      if (!mounted || _branch?.id != branchId) return;
      r.fold((_) {}, (b) => setState(() => _balances = b));
    });
  }

  void _onBranch(Branch? b) {
    if (b == null || b.id == _branch?.id) return;
    setState(() {
      _branch = b;
      for (final r in _rows) {
        r.account = null;
      }
    });
    _loadAccounts(b.id);
  }

  /// Валюта расчёта по умолчанию — валюта первого выбранного счёта.
  void _syncSettlement() {
    if (_settlementTouched) return;
    final first = _rows.map((r) => r.currency).whereType<String>().firstOrNull;
    if (first != null) _settlement = first;
  }

  String get _settle => (_settlement ?? _rows.map((r) => r.currency).whereType<String>().firstOrNull ?? 'USD');

  Future<void> _ensureRefs() async {
    final settle = _settle;
    final needed = {
      for (final r in _rows)
        if (r.currency != null && r.currency != settle) r.currency!,
    };
    for (final c in needed) {
      final key = '$c>$settle';
      if (_refs.containsKey(key) || _refsLoading.contains(key)) continue;
      _refsLoading.add(key);
      final ref = await _rates.lookup(c, settle);
      _refsLoading.remove(key);
      if (!mounted) return;
      setState(() => _refs[key] = ref);
    }
  }

  void _addRow() {
    setState(() {
      final row = _PayRow();
      if (_accounts.length == 1) row.account = _accounts.first;
      _rows.add(row);
    });
  }

  void _removeRow(_PayRow row) {
    if (_rows.length == 1) return;
    setState(() => _rows.remove(row));
    row.amount.dispose();
    setState(_syncSettlement);
  }

  Decimal? _balanceOf(BranchAccount a) {
    final v = _balances[a.id];
    return v == null ? null : _dec(v, a.currency);
  }

  /// Сколько ещё можно списать со счёта строки с учётом других строк
  /// на том же счёте.
  Decimal? _availableFor(_PayRow row) {
    final acc = row.account;
    if (acc == null) return null;
    final balance = _balanceOf(acc);
    if (balance == null) return null;
    var other = Decimal.zero;
    for (final r in _rows) {
      if (identical(r, row) || r.account?.id != acc.id) continue;
      final v = r.amount.decimal;
      if (v != null && v > Decimal.zero) other += v;
    }
    final left = balance - other;
    return left < Decimal.zero ? Decimal.zero : left;
  }

  Map<String, Decimal> get _byCurrency => purchaseTotalsByCurrency([
        for (final r in _rows)
          if (r.currency != null && (r.amount.decimal ?? Decimal.zero) > Decimal.zero)
            (currency: r.currency!, amount: r.amount.decimal!),
      ]);

  ({Decimal? total, List<String> missing}) get _total => purchaseSettlementTotal(
        byCurrency: _byCurrency,
        settlement: _settle,
        multiplier: (from) => _refs['$from>$_settle']?.serverMultiplier,
      );

  bool get _isDirty =>
      _desc.text.trim().isNotEmpty || _rows.any((r) => r.amount.text.trim().isNotEmpty);

  String? get _blockingReason {
    if (_allowedBranches.isEmpty) return 'Нет доступных филиалов';
    final t = _total;
    if (t.missing.isNotEmpty) {
      if (_refsLoading.isNotEmpty) return 'Ищем курс в справочнике…';
      return 'Нет курса ${t.missing.join(', ')} → $_settle в справочнике: '
          'установите курс или смените валюту расчёта';
    }
    return null;
  }

  MoneyOpSummary _confirmSummary(Decimal total) {
    final settle = _settle;
    final byCur = _byCurrency;
    final perAccount = <String, Decimal>{};
    final accounts = <String, BranchAccount>{};
    for (final r in _rows) {
      final a = r.account;
      final v = r.amount.decimal;
      if (a == null || v == null) continue;
      perAccount[a.id] = (perAccount[a.id] ?? Decimal.zero) + v;
      accounts[a.id] = a;
    }
    final balances = <BalanceChange>[];
    final lines = <MoneySummaryLine>[];
    for (final e in perAccount.entries) {
      final a = accounts[e.key]!;
      final before = _balanceOf(a);
      if (before != null) {
        balances.add(BalanceChange(
          label: a.name,
          before: Money(before, a.currency),
          after: Money(before - e.value, a.currency),
        ));
      } else {
        lines.add(MoneySummaryLine.money('Спишем со счёта «${a.name}»', Money(e.value, a.currency)));
      }
    }
    final conversions = <String>[
      for (final c in byCur.keys)
        if (c != settle && _refs['$c>$settle'] != null)
          '$c → $settle по справочнику: ${_refs['$c>$settle']!.rate.label}',
    ];
    return MoneyOpSummary(
      lines: [
        if (_branch != null) MoneySummaryLine.text('Филиал', _branch!.name),
        MoneySummaryLine.text('Покупка', _desc.text.trim()),
        if (_category != null && _category!.isNotEmpty) MoneySummaryLine.text('Категория', _category!),
        if (_client != null) MoneySummaryLine.text('Клиент', _client!.name),
        if (byCur.length > 1 || !byCur.containsKey(settle))
          for (final e in byCur.entries) MoneySummaryLine.money('Оплата в ${e.key}', Money(e.value, e.key)),
        MoneySummaryLine.money(
          'Сумма покупки',
          Money(total, settle),
          emphasis: true,
          hint: conversions.isEmpty ? null : conversions.join('\n'),
        ),
        ...lines,
      ],
      balances: balances,
      warnings: [
        for (final b in balances)
          if (b.after.isNegative) 'Остаток счёта «${b.label}» станет отрицательным',
      ],
    );
  }

  Future<void> _submit() async {
    if (!validateAppForm(_formKey)) return;
    final branch = _branch;
    final total = _total.total;
    if (branch == null || total == null || total <= Decimal.zero) return;

    final bloc = context.read<PurchaseBloc>();
    final settle = _settle;
    final payments = <Map<String, dynamic>>[
      for (final r in _rows)
        if (r.account != null && r.amount.decimal != null)
          {
            'accountId': r.account!.id,
            'accountName': r.account!.name,
            'amount': r.amount.decimal!.toDouble(),
            'currency': r.account!.currency,
            'accountType': r.account!.type.name,
          },
    ];
    if (payments.isEmpty) return;
    final description = _desc.text.trim();
    final category = _category?.trim();
    final client = _client;

    final done = await confirmMoneyOp(
      context,
      title: 'Записать покупку?',
      summary: _confirmSummary(total),
      confirmLabel: 'Записать',
      onConfirm: () async {
        final completer = Completer<void>();
        bloc.add(PurchaseCreateRequested(
          branchId: branch.id,
          clientId: client?.id,
          clientName: client?.name,
          description: description,
          category: category == null || category.isEmpty ? null : category,
          totalAmount: total.toDouble(),
          currency: settle,
          payments: payments,
          completer: completer,
        ));
        await completer.future.timeout(_kOpTimeout);
      },
    );
    if (done && mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = FormKitStyle.secondaryText(context);
    final branches = filterBranchesByAccess(widget.branches, context.watch<AuthBloc>().state.user);
    final purchases = context.select<PurchaseBloc, List<Purchase>>((b) => b.state.purchases);
    final categories = _categoriesOf(purchases, _category);
    final wide = AppFormScope.of(context) != AppFormPresentation.page;
    final blocking = _blockingReason;

    return AppFormLayout(
      isDirty: _isDirty,
      actionBar: FormActionBar(
        primaryLabel: 'Записать покупку',
        primaryIcon: AppIcons.shopping_cart,
        onPrimary: blocking == null ? _submit : null,
        disabledReason: blocking,
      ),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (branches.length == 1)
              InputDecorator(
                decoration: const InputDecoration(
                  labelText: 'Филиал',
                  prefixIcon: Icon(AppIcons.business, size: AppSpacing.iconMd),
                ),
                child: Text(branches.first.name),
              )
            else
              SearchSelect<Branch>(
                label: 'Филиал *',
                items: branches,
                value: branches.where((b) => b.id == _branch?.id).firstOrNull,
                itemLabel: (b) => b.name,
                itemSubtitle: (b) => '${b.code} · ${b.baseCurrency}',
                itemKey: (b) => b.id,
                recentKey: 'purchase.branch',
                requiredMessage: 'Выберите филиал',
                onChanged: _onBranch,
              ),
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              maxLength: FieldLimits.note,
              buildCounter: FieldLimits.noCounter,
              controller: _desc,
              autofocus: wide,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.next,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Описание покупки *',
                prefixIcon: Icon(AppIcons.description, size: AppSpacing.iconMd),
              ),
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Опишите, что куплено' : null,
            ),
            const SizedBox(height: AppSpacing.md),
            _pair(
              wide,
              SearchSelect<String>(
                label: 'Категория',
                items: categories,
                value: _category,
                itemLabel: (c) => c,
                allowClear: true,
                recentKey: 'purchase.category',
                onCreateNew: (q) async => q.trim().isEmpty ? null : q.trim(),
                createNewLabel: 'Новая категория',
                emptyText: 'Категорий пока нет — введите название',
                onChanged: (c) => setState(() => _category = c),
              ),
              SearchSelect<Client>(
                label: 'Клиент / контрагент',
                items: widget.clients,
                value: _client,
                itemLabel: (c) => c.name,
                itemSubtitle: (c) => [
                  if (c.phone.isNotEmpty) displayClientPhone(c.phone),
                  c.clientCode,
                ].join(' · '),
                itemKey: (c) => c.id,
                matcher: _matchClient,
                recentKey: 'purchase.client',
                hint: 'Без клиента',
                allowClear: true,
                onChanged: (c) => setState(() => _client = c),
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Оплачено из',
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                TextButton.icon(
                  onPressed: _branch == null ? null : _addRow,
                  icon: const Icon(AppIcons.add, size: AppSpacing.iconSm),
                  label: const Text('Добавить счёт'),
                ),
              ],
            ),
            if (_accountsLoading)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Text('Загружаем счета филиала…',
                    style: theme.textTheme.bodySmall?.copyWith(color: secondary)),
              )
            else if (_branch != null && _accounts.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Text('У филиала нет активных счетов',
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
              ),
            const SizedBox(height: AppSpacing.sm),
            for (final row in _rows) ...[
              _PaymentRow(
                key: row.key,
                row: row,
                accounts: _accounts,
                balanceOf: _balanceOf,
                available: _availableFor(row),
                canRemove: _rows.length > 1,
                wide: wide,
                onAccount: (a) {
                  setState(() {
                    row.account = a;
                    _syncSettlement();
                  });
                  _ensureRefs();
                },
                onAmount: () => setState(() {}),
                onRemove: () => _removeRow(row),
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
            const SizedBox(height: AppSpacing.md),
            SearchSelect<String>(
              label: 'Валюта расчёта (сумма покупки)',
              items: CurrencyCatalog.codes,
              value: _settle,
              itemLabel: (c) => c,
              itemSubtitle: (c) => CurrencyCatalog.name(c),
              onChanged: (c) {
                if (c == null) return;
                setState(() {
                  _settlement = c;
                  _settlementTouched = true;
                });
                _ensureRefs();
              },
            ),
            const SizedBox(height: AppSpacing.md),
            _TotalsCard(
              byCurrency: _byCurrency,
              settlement: _settle,
              total: _total,
              refs: _refs,
              loadingRefs: _refsLoading.isNotEmpty,
            ),
          ],
        ),
      ),
    );
  }

  Widget _pair(bool wide, Widget a, Widget b) {
    if (!wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [a, const SizedBox(height: AppSpacing.md), b],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: a),
        const SizedBox(width: AppSpacing.md),
        Expanded(child: b),
      ],
    );
  }
}

class _PaymentRow extends StatelessWidget {
  const _PaymentRow({
    super.key,
    required this.row,
    required this.accounts,
    required this.balanceOf,
    required this.available,
    required this.canRemove,
    required this.wide,
    required this.onAccount,
    required this.onAmount,
    required this.onRemove,
  });

  final _PayRow row;
  final List<BranchAccount> accounts;
  final Decimal? Function(BranchAccount) balanceOf;
  final Decimal? available;
  final bool canRemove;
  final bool wide;
  final ValueChanged<BranchAccount?> onAccount;
  final VoidCallback onAmount;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final account = SearchSelect<BranchAccount>(
      label: 'Счёт списания *',
      items: accounts,
      value: accounts.where((a) => a.id == row.account?.id).firstOrNull,
      itemLabel: (a) => '${a.name} · ${a.currency}',
      itemSubtitle: (a) {
        final b = balanceOf(a);
        final type = a.type.displayName;
        return b == null ? type : '$type · остаток ${MoneyFormat.format(b, a.currency)}';
      },
      itemKey: (a) => a.id,
      recentKey: 'purchase.account',
      requiredMessage: 'Выберите счёт',
      enabled: accounts.isNotEmpty,
      onChanged: onAccount,
    );
    final amount = MoneyField(
      controller: row.amount,
      currency: row.currency ?? 'USD',
      enabled: row.account != null,
      available: available,
      onChanged: (_) => onAmount(),
    );
    final remove = canRemove
        ? IconButton(
            tooltip: 'Убрать строку',
            onPressed: onRemove,
            icon: Icon(AppIcons.remove_circle_outline, color: Theme.of(context).colorScheme.error),
          )
        : null;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: FormKitStyle.panel(context),
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        border: Border.all(color: FormKitStyle.border(context)),
      ),
      child: wide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 3, child: account),
                const SizedBox(width: AppSpacing.md),
                Expanded(flex: 2, child: amount),
                ?remove,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [Expanded(child: account), ?remove],
                ),
                const SizedBox(height: AppSpacing.sm),
                amount,
              ],
            ),
    );
  }
}

class _TotalsCard extends StatelessWidget {
  const _TotalsCard({
    required this.byCurrency,
    required this.settlement,
    required this.total,
    required this.refs,
    required this.loadingRefs,
  });

  final Map<String, Decimal> byCurrency;
  final String settlement;
  final ({Decimal? total, List<String> missing}) total;
  final Map<String, ReferenceRate?> refs;
  final bool loadingRefs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = FormKitStyle.secondaryText(context);
    final mixed = byCurrency.length > 1 || (byCurrency.isNotEmpty && !byCurrency.containsKey(settlement));
    final entries = byCurrency.entries.toList()
      ..sort((a, b) => CurrencyCatalog.orderOf(a.key).compareTo(CurrencyCatalog.orderOf(b.key)));

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        border: Border.all(color: theme.colorScheme.primary.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Итого по валютам', style: theme.textTheme.titleSmall),
          const SizedBox(height: AppSpacing.xs),
          if (entries.isEmpty)
            Text('Введите суммы оплаты', style: theme.textTheme.bodySmall?.copyWith(color: secondary))
          else
            for (final e in entries)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  MoneyFormat.format(e.value, e.key, exact: true),
                  textAlign: TextAlign.end,
                  style: FormKitStyle.amount(context, fontSize: 18, fontWeight: FontWeight.w700),
                ),
              ),
          if (mixed && entries.isNotEmpty) ...[
            const Divider(height: AppSpacing.lg),
            for (final e in entries)
              if (e.key != settlement)
                Text(
                  refs['${e.key}>$settlement'] == null
                      ? (loadingRefs ? '${e.key} → $settlement: ищем курс…' : '${e.key} → $settlement: курса нет в справочнике')
                      : '${e.key} → $settlement: ${refs['${e.key}>$settlement']!.rate.label} (справочник)',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: refs['${e.key}>$settlement'] == null && !loadingRefs
                        ? FormKitStyle.warning(context)
                        : secondary,
                  ),
                ),
            const SizedBox(height: AppSpacing.xs),
            Row(
              children: [
                Expanded(
                  child: Text('Сумма покупки в $settlement',
                      style: theme.textTheme.bodyMedium?.copyWith(color: secondary)),
                ),
                Text(
                  total.total == null ? '—' : MoneyFormat.format(total.total!, settlement, exact: true),
                  style: FormKitStyle.amount(context, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// ─── Изменение покупки ────────────────────────────────────────────────────

/// Изменение покупки (F13): описание, категория, сумма (MoneyField). При
/// изменении суммы строки оплаты пересчитываются пропорционально без потери
/// копеек; перед сохранением — сводка «было → станет».
Future<bool> showEditPurchaseForm({
  required BuildContext context,
  required Purchase purchase,
}) async {
  final bloc = context.read<PurchaseBloc>();
  final ok = await showAppForm<bool>(
    context: context,
    title: 'Изменить покупку',
    subtitle: purchase.transactionCode,
    size: AppFormSize.small,
    builder: (_) => BlocProvider<PurchaseBloc>.value(
      value: bloc,
      child: EditPurchaseForm(purchase: purchase),
    ),
  );
  return ok ?? false;
}

class EditPurchaseForm extends StatefulWidget {
  const EditPurchaseForm({super.key, required this.purchase});

  final Purchase purchase;

  @override
  State<EditPurchaseForm> createState() => _EditPurchaseFormState();
}

class _EditPurchaseFormState extends State<EditPurchaseForm> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _desc;
  late final MoneyEditingController _amount;
  late final Decimal _oldTotal;
  String? _category;
  bool _submitting = false;
  Object? _error;

  Purchase get _p => widget.purchase;

  @override
  void initState() {
    super.initState();
    _desc = TextEditingController(text: _p.description);
    _oldTotal = _dec(_p.totalAmount, _p.currency);
    _amount = MoneyEditingController(value: _oldTotal);
    _category = _p.category;
  }

  @override
  void dispose() {
    _desc.dispose();
    _amount.dispose();
    super.dispose();
  }

  bool get _amountChanged {
    final v = _amount.decimal;
    return v != null && v != _oldTotal;
  }

  bool get _isDirty =>
      _amountChanged || _desc.text.trim() != _p.description || (_category ?? '') != (_p.category ?? '');

  Future<void> _dispatch({
    required Decimal? newTotal,
    required List<Map<String, dynamic>>? payments,
  }) async {
    final completer = Completer<void>();
    final category = _category?.trim();
    context.read<PurchaseBloc>().add(PurchaseUpdateRequested(
      purchaseId: _p.id,
      description: _desc.text.trim(),
      category: category == null || category.isEmpty ? null : category,
      totalAmount: newTotal?.toDouble() ?? _p.totalAmount,
      payments: payments,
      completer: completer,
    ));
    await completer.future.timeout(_kOpTimeout);
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (!validateAppForm(_formKey)) return;
    final newTotal = _amount.decimal;
    if (newTotal == null) return;

    if (_amountChanged) {
      final payments = scalePurchasePayments(_p, newTotal);
      final done = await confirmMoneyOp(
        context,
        title: 'Сохранить новую сумму?',
        summary: MoneyOpSummary(
          lines: [MoneySummaryLine.text('Покупка', _desc.text.trim())],
          balances: [
            BalanceChange(
              label: 'Сумма покупки',
              before: Money(_oldTotal, _p.currency),
              after: Money(newTotal, _p.currency),
            ),
            for (var i = 0; i < _p.payments.length && i < payments.length; i++)
              BalanceChange(
                label: 'Оплата: ${_p.payments[i].accountName}',
                before: Money(_dec(_p.payments[i].amount, _p.payments[i].currency), _p.payments[i].currency),
                after: Money(
                  Decimal.parse((payments[i]['amount'] as double).toString()),
                  _p.payments[i].currency,
                ),
              ),
          ],
          footnote: 'Строки оплаты пересчитаны пропорционально; разница вернётся на счета или спишется с них.',
        ),
        confirmLabel: 'Сохранить',
        onConfirm: () => _dispatch(newTotal: newTotal, payments: payments),
      );
      if (done && mounted) Navigator.of(context).pop(true);
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await _dispatch(newTotal: null, payments: null);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final purchases = context.select<PurchaseBloc, List<Purchase>>((b) => b.state.purchases);
    final categories = _categoriesOf(purchases, _category);
    final theme = Theme.of(context);
    final secondary = FormKitStyle.secondaryText(context);
    final newTotal = _amount.decimal;
    final preview = _amountChanged && newTotal != null && newTotal > Decimal.zero
        ? scalePurchasePayments(_p, newTotal)
        : const <Map<String, dynamic>>[];

    return AppFormLayout(
      isDirty: _isDirty,
      banner: _error == null
          ? null
          : FormErrorBanner(
              error: _error,
              title: 'Изменения не сохранены',
              onRetry: _submit,
              onDismiss: () => setState(() => _error = null),
            ),
      actionBar: FormActionBar(
        primaryLabel: 'Сохранить',
        primaryIcon: AppIcons.save,
        onPrimary: _submit,
        loading: _submitting,
      ),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              maxLength: FieldLimits.note,
              buildCounter: FieldLimits.noCounter,
              controller: _desc,
              maxLines: 3,
              minLines: 1,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Описание *',
                prefixIcon: Icon(AppIcons.description, size: AppSpacing.iconMd),
              ),
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Опишите, что куплено' : null,
            ),
            const SizedBox(height: AppSpacing.md),
            SearchSelect<String>(
              label: 'Категория',
              items: categories,
              value: _category,
              itemLabel: (c) => c,
              allowClear: true,
              recentKey: 'purchase.category',
              onCreateNew: (q) async => q.trim().isEmpty ? null : q.trim(),
              createNewLabel: 'Новая категория',
              onChanged: (c) => setState(() => _category = c),
            ),
            const SizedBox(height: AppSpacing.md),
            MoneyField(
              controller: _amount,
              currency: _p.currency,
              label: 'Сумма покупки',
              helperText: 'Было: ${MoneyFormat.format(_oldTotal, _p.currency, exact: true)}',
              onChanged: (_) => setState(() {}),
            ),
            if (preview.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              Text('Оплата после изменения',
                  style: theme.textTheme.labelLarge?.copyWith(color: secondary)),
              const SizedBox(height: AppSpacing.xs),
              for (final p in preview)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Expanded(child: Text('${p['accountName']}')),
                      Text(
                        MoneyFormat.format(
                          Decimal.parse((p['amount'] as double).toString()),
                          '${p['currency']}',
                          exact: true,
                        ),
                        style: FormKitStyle.amount(context, fontSize: 14),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

// ─── Удаление покупки ─────────────────────────────────────────────────────

/// Удаление покупки: обязательная причина (попадает в журнал удалений),
/// сводка «что вернётся на счета». Закрывается только после ответа сервера.
Future<bool> showDeletePurchaseForm({
  required BuildContext context,
  required Purchase purchase,
}) async {
  final bloc = context.read<PurchaseBloc>();
  final ok = await showAppForm<bool>(
    context: context,
    title: 'Удалить покупку',
    subtitle: purchase.transactionCode,
    size: AppFormSize.small,
    sidePanelOnDesktop: false,
    builder: (_) => BlocProvider<PurchaseBloc>.value(
      value: bloc,
      child: DeletePurchaseForm(purchase: purchase),
    ),
  );
  return ok ?? false;
}

class DeletePurchaseForm extends StatefulWidget {
  const DeletePurchaseForm({super.key, required this.purchase});

  final Purchase purchase;

  @override
  State<DeletePurchaseForm> createState() => _DeletePurchaseFormState();
}

class _DeletePurchaseFormState extends State<DeletePurchaseForm> {
  final _formKey = GlobalKey<FormState>();
  final _reason = TextEditingController();
  bool _submitting = false;
  Object? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (!validateAppForm(_formKey)) return;
    final bloc = context.read<PurchaseBloc>();
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final completer = Completer<void>();
      bloc.add(PurchaseDeleteRequested(
        purchaseId: widget.purchase.id,
        reason: _reason.text.trim(),
        completer: completer,
      ));
      await completer.future.timeout(_kOpTimeout);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.purchase;
    return AppFormLayout(
      isDirty: _reason.text.trim().isNotEmpty,
      banner: _error == null
          ? null
          : FormErrorBanner(
              error: _error,
              title: 'Покупка не удалена',
              onRetry: _submit,
              onDismiss: () => setState(() => _error = null),
            ),
      actionBar: FormActionBar(
        primaryLabel: 'Удалить',
        primaryIcon: AppIcons.delete_outline,
        destructive: true,
        onPrimary: _submit,
        loading: _submitting,
      ),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MoneyOpSummary(
              lines: [
                MoneySummaryLine.text('Покупка', p.description),
                MoneySummaryLine.money('Сумма', Money(_dec(p.totalAmount, p.currency), p.currency)),
                for (final pay in p.payments)
                  MoneySummaryLine.money(
                    'Вернём на «${pay.accountName}»',
                    Money(_dec(pay.amount, pay.currency), pay.currency),
                  ),
              ],
              footnote: 'Запись сохранится в истории удалений вместе с причиной.',
            ),
            const SizedBox(height: AppSpacing.lg),
            ReasonField(
              controller: _reason,
              label: 'Причина удаления',
              autofocus: AppFormScope.of(context) != AppFormPresentation.page,
              quickReasons: const ['Ошибка ввода', 'Дубль', 'Покупка отменена'],
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
    );
  }
}
