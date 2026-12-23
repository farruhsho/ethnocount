import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/di/injection.dart';
import 'package:ethnocount/core/icons/app_icons.dart';
import 'package:ethnocount/domain/entities/branch_account.dart';
import 'package:ethnocount/domain/entities/transfer.dart';
import 'package:ethnocount/domain/repositories/branch_repository.dart';
import 'package:ethnocount/domain/services/transfer_quote.dart';
import 'package:ethnocount/presentation/common/forms/form_kit.dart';
import 'package:ethnocount/presentation/common/forms/form_kit_style.dart';
import 'package:ethnocount/presentation/transfers/bloc/transfer_bloc.dart';
import 'package:ethnocount/presentation/transfers/widgets/payout_account_picker.dart';
import 'package:ethnocount/presentation/transfers/widgets/transfer_money_actions.dart';
import 'package:ethnocount/presentation/transfers/widgets/transfer_rates.dart';

/// Приём перевода, у которого не задан счёт зачисления: выбор счёта (или
/// распределение по нескольким счетам одной валюты), сводка в валюте
/// получения и подтверждение (`confirm_transfer`).
///
/// Если в филиале нет счёта в валюте получения, можно выбрать счёт другой
/// валюты: сервер пересчитает сумму к выплате по курсу справочника — форма
/// показывает ожидаемую сумму заранее.
///
/// Возвращает `true`, если перевод принят.
Future<bool> showAcceptTransferAccountDialog(BuildContext context, Transfer t) async {
  final bloc = context.read<TransferBloc>();
  final done = await showAppForm<bool>(
    context: context,
    title: 'Принять перевод ${TransferMoneyActions.transferCode(t)}',
    subtitle: 'Куда зачислить',
    size: AppFormSize.medium,
    builder: (_) => _AcceptTransferForm(transfer: t, bloc: bloc),
  );
  return done == true;
}

class _Row {
  _Row(this.accountId, Decimal? amount) : controller = MoneyEditingController(value: amount);

  String? accountId;
  final MoneyEditingController controller;
}

class _AcceptTransferForm extends StatefulWidget {
  const _AcceptTransferForm({required this.transfer, required this.bloc});

  final Transfer transfer;
  final TransferBloc bloc;

  @override
  State<_AcceptTransferForm> createState() => _AcceptTransferFormState();
}

class _AcceptTransferFormState extends State<_AcceptTransferForm> {
  final _formKey = GlobalKey<FormState>();
  final _rows = <_Row>[];
  List<BranchAccount>? _accounts;
  Object? _loadError;
  String? _currency;
  String? _formError;
  bool _submitting = false;

  /// Пересчёт суммы к выплате при зачислении в другой валюте
  /// (множитель «валюта перевода → валюта счёта» из справочника).
  Decimal? _fxMultiplier;
  bool _fxLoading = false;

  Transfer get _t => widget.transfer;
  late final TransferQuote _quote = TransferQuote.ofTransfer(_t);
  String get _expectedCurrency => _quote.toCurrency;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final r in _rows) {
      r.controller.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final list = await sl<BranchRepository>()
          .watchBranchAccounts(_t.toBranchId)
          .first
          .timeout(const Duration(seconds: 15));
      if (!mounted) return;
      final currencies = list.map((a) => a.currency).toSet();
      final cur = currencies.contains(_expectedCurrency)
          ? _expectedCurrency
          : (currencies.isEmpty ? null : currencies.first);
      setState(() => _accounts = list);
      if (cur != null) await _selectCurrency(cur);
    } catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  List<BranchAccount> get _accountsForCurrency =>
      PayoutAccountPicker.sorted(_accounts ?? const [], _currency ?? _expectedCurrency)
          .where((a) => a.currency == _currency)
          .toList();

  Future<void> _selectCurrency(String cur) async {
    for (final r in _rows) {
      r.controller.dispose();
    }
    _rows.clear();
    setState(() {
      _currency = cur;
      _formError = null;
      _fxMultiplier = null;
    });
    if (cur != _expectedCurrency) {
      setState(() => _fxLoading = true);
      final m = cur == _t.currency ? Decimal.one : await TransferRates.multiplier(_t.currency, cur);
      if (!mounted) return;
      setState(() {
        _fxMultiplier = m;
        _fxLoading = false;
      });
    }
    final first = _accountsForCurrency.isEmpty ? null : _accountsForCurrency.first.id;
    setState(() => _rows.add(_Row(first, _total?.amount)));
  }

  /// Сумма к зачислению в выбранной валюте; `null` — нет курса.
  ///
  /// Точность — не меньше 2 знаков даже для UZS/KZT: сервер сверяет доли
  /// с `converted_amount` (результат умножения на курс) с допуском 0.01.
  Money? get _total {
    final cur = _currency;
    if (cur == null) return null;
    final Decimal raw;
    if (cur == _expectedCurrency) {
      raw = _t.convertedAmount > 0
          ? Decimal.parse(_t.convertedAmount.toString())
          : (_quote.receiverGetsConverted ?? _quote.receiverGets).amount;
    } else {
      final m = _fxMultiplier;
      if (m == null) return null;
      raw = _quote.receiverGets.amount * m;
    }
    final minor = CurrencyCatalog.minorUnits(cur);
    return Money(raw.round(scale: minor < 2 ? 2 : minor), cur);
  }

  Decimal get _allocated =>
      _rows.fold(Decimal.zero, (s, r) => s + (r.controller.decimal ?? Decimal.zero));

  /// Допуск сервера — 0.01 (confirm_transfer).
  static final _tolerance = Decimal.parse('0.01');

  void _addRow() {
    final total = _total;
    final rest = total == null ? null : total.amount - _allocated;
    final used = _rows.map((r) => r.accountId).toSet();
    final next = _accountsForCurrency.where((a) => !used.contains(a.id)).firstOrNull;
    setState(() => _rows.add(_Row(next?.id, rest != null && rest > Decimal.zero ? rest : null)));
  }

  void _removeRow(int i) {
    final r = _rows.removeAt(i);
    r.controller.dispose();
    setState(() {});
  }

  void _fillRest(int i) {
    final total = _total;
    if (total == null) return;
    final others = _allocated - (_rows[i].controller.decimal ?? Decimal.zero);
    final rest = total.amount - others;
    _rows[i].controller.decimal = rest > Decimal.zero ? rest : Decimal.zero;
    setState(() {});
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final total = _total;
    if (total == null) {
      setState(() => _formError = 'Нет курса ${_t.currency} → $_currency в справочнике — '
          'приём в этой валюте невозможен. Добавьте курс или выберите счёт в $_expectedCurrency.');
      return;
    }
    if (!validateAppForm(_formKey)) return;
    final ids = _rows.map((r) => r.accountId).whereType<String>().toList();
    if (ids.length != _rows.length) {
      setState(() => _formError = 'Выберите счёт в каждой строке');
      return;
    }
    if (ids.toSet().length != ids.length) {
      setState(() => _formError = 'Один и тот же счёт выбран дважды — объедините строки');
      return;
    }
    final diff = (_allocated - total.amount).abs();
    if (diff > _tolerance) {
      setState(() => _formError =
          'Распределено ${Money(_allocated, total.currency).format(exact: true)} из ${total.format(exact: true)}');
      return;
    }
    setState(() => _formError = null);

    final accounts = _accounts ?? const <BranchAccount>[];
    String nameOf(String id) {
      final a = accounts.where((x) => x.id == id).firstOrNull;
      return a == null ? '—' : accountLabel(a);
    }

    final single = _rows.length == 1;
    final warnings = <String>[
      if (_currency != _expectedCurrency)
        'Валюта получения сменится на $_currency: сервер пересчитает сумму по '
            'текущему курсу справочника (ожидаемо ${total.format(exact: true)}).',
    ];
    final summary = TransferMoneyActions.acceptSummary(
      _t,
      accountName: single ? nameOf(ids.first) : null,
      receive: _currency == _expectedCurrency ? null : total,
      warnings: warnings,
    );
    final lines = [
      ...summary.lines,
      if (!single)
        for (final r in _rows)
          MoneySummaryLine.money(
            'На счёт ${nameOf(r.accountId!)}',
            Money(r.controller.decimal ?? Decimal.zero, total.currency),
          ),
    ];

    setState(() => _submitting = true);
    final ok = await confirmMoneyOp(
      context,
      title: 'Принять перевод ${TransferMoneyActions.transferCode(_t)}?',
      confirmLabel: 'Принять',
      summary: MoneyOpSummary(lines: lines, warnings: summary.warnings, footnote: summary.footnote),
      onConfirm: () {
        final TransferEvent event;
        if (single) {
          event = TransferConfirmRequested(_t.id, toAccountId: ids.first);
        } else {
          // Последней строке отдаём точный остаток до суммы сервера, чтобы
          // сумма долей совпала с converted_amount без «хвоста».
          final splits = <MapEntry<String, double>>[];
          var sumExceptLast = 0.0;
          for (var i = 0; i < _rows.length; i++) {
            final v = (_rows[i].controller.decimal ?? Decimal.zero).toDouble();
            if (i < _rows.length - 1) {
              splits.add(MapEntry(_rows[i].accountId!, v));
              sumExceptLast += v;
            } else {
              final exact = _currency == _expectedCurrency ? _t.convertedAmount - sumExceptLast : v;
              splits.add(MapEntry(_rows[i].accountId!, (exact - v).abs() < 0.01 ? exact : v));
            }
          }
          event = TransferConfirmRequested(_t.id, toAccountSplits: splits);
        }
        return widget.bloc.runCommand(event);
      },
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    if (ok) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = FormKitStyle.secondaryText(context);
    final accounts = _accounts;
    final total = _total;

    Widget body;
    if (_loadError != null) {
      body = FormErrorBanner(error: _loadError, onRetry: _load);
    } else if (accounts == null) {
      body = const Padding(
        padding: EdgeInsets.all(AppSpacing.xl),
        child: Center(child: CircularProgressIndicator()),
      );
    } else if (accounts.isEmpty) {
      body = Text(
        'В филиале получателя нет счетов. Создайте счёт в $_expectedCurrency, чтобы принять перевод.',
        style: TextStyle(color: theme.colorScheme.error),
      );
    } else {
      final currencies = accounts.map((a) => a.currency).toSet().toList()..sort();
      final hasExpected = currencies.contains(_expectedCurrency);
      final rest = total == null ? null : total.amount - _allocated;
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MoneyOpSummary(
            lines: [
              MoneySummaryLine.money('Сумма перевода', _quote.amount),
              if (_quote.commission.isPositive) MoneySummaryLine.money('Комиссия', _quote.commission),
              if (_quote.isCrossCurrency && _quote.rate != null) MoneySummaryLine.text('Курс', _quote.rate!.label),
              if (total != null)
                MoneySummaryLine.money('Получатель получит', total, emphasis: true)
              else if (_fxLoading)
                MoneySummaryLine.text('Получатель получит', 'считаем по справочнику…', emphasis: true)
              else
                MoneySummaryLine.text('Получатель получит', 'нет курса ${_t.currency} → $_currency',
                    emphasis: true),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          if (currencies.length > 1 || !hasExpected) ...[
            Text('Валюта зачисления', style: theme.textTheme.labelMedium?.copyWith(color: secondary)),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                for (final c in currencies)
                  ChoiceChip(
                    label: Text(c == _expectedCurrency ? '$c · валюта перевода' : c),
                    selected: c == _currency,
                    onSelected: _submitting ? null : (_) => _selectCurrency(c),
                  ),
              ],
            ),
            if (!hasExpected)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  'Нет счёта в $_expectedCurrency. При зачислении в другую валюту сумма '
                  'пересчитается по текущему курсу справочника.',
                  style: TextStyle(fontSize: 12, color: FormKitStyle.warning(context)),
                ),
              ),
            const SizedBox(height: AppSpacing.md),
          ],
          for (var i = 0; i < _rows.length; i++) _buildRow(i, total),
          Row(
            children: [
              TextButton.icon(
                onPressed: _submitting || _accountsForCurrency.length <= _rows.length ? null : _addRow,
                icon: const Icon(AppIcons.add, size: 18),
                label: const Text('Разделить на несколько счетов'),
              ),
              const Spacer(),
              if (rest != null && _rows.length > 1)
                Text(
                  rest.abs() <= _tolerance
                      ? 'Распределено полностью'
                      : (rest > Decimal.zero
                          ? 'Осталось: ${Money(rest, total!.currency).format(exact: true)}'
                          : 'Лишнее: ${Money(-rest, total!.currency).format(exact: true)}'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: rest.abs() <= _tolerance ? FormKitStyle.positive(context) : theme.colorScheme.error,
                  ),
                ),
            ],
          ),
        ],
      );
    }

    return AppFormLayout(
      banner: _formError == null
          ? null
          : FormErrorBanner(
              title: 'Проверьте распределение',
              error: _formError,
              onDismiss: () => setState(() => _formError = null),
            ),
      actionBar: FormActionBar(
        primaryLabel: 'Принять',
        primaryIcon: AppIcons.check,
        loading: _submitting,
        onPrimary: accounts == null || accounts.isEmpty || _rows.isEmpty ? null : _submit,
        disabledReason: accounts != null && accounts.isEmpty ? 'Нет счетов в филиале получателя' : null,
      ),
      child: Form(key: _formKey, child: body),
    );
  }

  Widget _buildRow(int i, Money? total) {
    final row = _rows[i];
    final options = _accountsForCurrency;
    final single = _rows.length == 1;
    final cur = _currency ?? _expectedCurrency;
    return Padding(
      key: ObjectKey(row),
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<String>(
            initialValue: options.any((a) => a.id == row.accountId) ? row.accountId : null,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: single ? 'Счёт зачисления' : 'Счёт ${i + 1}',
              border: const OutlineInputBorder(),
            ),
            validator: (v) => v == null ? 'Выберите счёт' : null,
            items: [
              for (final a in options)
                DropdownMenuItem(value: a.id, child: _AccountLabel(account: a)),
            ],
            onChanged: _submitting ? null : (v) => setState(() => row.accountId = v),
          ),
          if (!single) ...[
            const SizedBox(height: AppSpacing.sm),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: MoneyField(
                    controller: row.controller,
                    currency: cur,
                    // Сумма к выплате может быть с дробной частью и в валюте
                    // без копеек (результат умножения на курс) — даём 2 знака.
                    fractionDigits: CurrencyCatalog.minorUnits(cur) < 2 ? 2 : null,
                    label: 'Сумма',
                    enabled: !_submitting,
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                IconButton(
                  tooltip: 'Остаток сюда',
                  onPressed: _submitting || total == null ? null : () => _fillRest(i),
                  icon: const Icon(AppIcons.calculate, size: 20),
                ),
                IconButton(
                  tooltip: 'Убрать строку',
                  onPressed: _submitting ? null : () => _removeRow(i),
                  icon: const Icon(AppIcons.remove_circle_outline, size: 20),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Счёт в выпадающем списке: иконка типа, имя, маска карты, валюта.
class _AccountLabel extends StatelessWidget {
  const _AccountLabel({required this.account});

  final BranchAccount account;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(accountTypeIcon(account.type), size: 16, color: accountTypeColor(account.type)),
        const SizedBox(width: 8),
        Flexible(child: Text(accountLabel(account), overflow: TextOverflow.ellipsis, maxLines: 1)),
        const SizedBox(width: 6),
        Text(
          account.currency,
          style: const TextStyle(fontFamily: 'JetBrains Mono', fontSize: 11, fontWeight: FontWeight.w700),
        ),
      ],
    );
  }
}
