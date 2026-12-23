import 'dart:async';

import 'package:decimal/decimal.dart' show RationalExt;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/di/injection.dart';
import 'package:ethnocount/core/icons/app_icons.dart';
import 'package:ethnocount/core/utils/currency_utils.dart';
import 'package:ethnocount/domain/entities/branch_account.dart';
import 'package:ethnocount/domain/entities/enums.dart';
import 'package:ethnocount/domain/entities/transfer.dart';
import 'package:ethnocount/domain/repositories/branch_repository.dart';
import 'package:ethnocount/domain/services/transfer_quote.dart';
import 'package:ethnocount/presentation/approvals/approval_guards.dart';
import 'package:ethnocount/presentation/common/forms/form_kit.dart';
import 'package:ethnocount/presentation/common/forms/form_kit_style.dart';
import 'package:ethnocount/presentation/dashboard/bloc/dashboard_bloc.dart';
import 'package:ethnocount/presentation/transfers/bloc/transfer_bloc.dart';
import 'package:ethnocount/presentation/transfers/widgets/payout_account_picker.dart';
import 'package:ethnocount/presentation/transfers/widgets/transfer_commission_input.dart';
import 'package:ethnocount/presentation/transfers/widgets/transfer_money_actions.dart';
import 'package:ethnocount/presentation/transfers/widgets/transfer_rates.dart';

/// Правка перевода.
///
/// • `created` → полная форма: счёт, сумма ([MoneyField]), валюта
///   получения и курс ([RateField] в нотации «1 сильная = X слабой», а не
///   множитель 0.00724…), комиссия, дилерские курсы, стороны. Сверху —
///   «было → станет» (общий расчёт [TransferQuote]); сохранение — через
///   `confirmMoneyOp` со сводкой и ожиданием ответа сервера
///   (`replace_pending_transfer`).
/// • `toDelivery` / `withCourier` → реквизиты сторон и назначение; сумму
///   можно изменить, пока выдач не было (`update_transfer_amount`; у
///   бухгалтера — через запрос на согласование директором).
/// • Причина правки обязательна, если меняются деньги (попадает в журнал).
/// • Окно закрывается только после успеха ([onSaved]); ошибка сервера
///   остаётся в форме, введённое не теряется.
class EditTransferDialog extends StatefulWidget {
  const EditTransferDialog({
    super.key,
    required this.transfer,
    required this.onSaved,
    @Deprecated('Решение принимается по статусу перевода — параметр игнорируется.')
    this.allowAmountEdit = true,
  });

  final Transfer transfer;

  /// Вызывается ПОСЛЕ успешного сохранения (обычно закрывает окно).
  final VoidCallback onSaved;
  final bool allowAmountEdit;

  /// Открыть правку адаптивно (`showAppForm`: страница на телефоне, диалог
  /// на планшете, боковая панель на ПК). `true` — изменения сохранены.
  static Future<bool> show(BuildContext context, Transfer transfer) async {
    var saved = false;
    await showAppForm<void>(
      context: context,
      title: transfer.isCreated ? 'Редактировать перевод' : 'Поправить перевод',
      subtitle: '${TransferMoneyActions.transferCode(transfer)} · ${transfer.status.displayName}',
      size: AppFormSize.large,
      builder: (ctx) => EditTransferDialog(
        transfer: transfer,
        onSaved: () {
          saved = true;
          Navigator.of(ctx).pop();
        },
      ),
    );
    return saved;
  }

  @override
  State<EditTransferDialog> createState() => _EditTransferDialogState();
}

class _EditTransferDialogState extends State<EditTransferDialog> {
  final _formKey = GlobalKey<FormState>();

  // ── Финансы ──
  late final MoneyEditingController _amount;
  late final TextEditingController _rateCtrl;
  late final MoneyEditingController _commissionValue;
  late String _currency;
  late String _toCurrency;
  late String _commissionCurrency;
  late CommissionType _commissionType;
  late CommissionMode _commissionMode;
  String? _fromAccountId;
  String? _toAccountId;
  String? _commissionAccountId;
  Rate? _rate;
  Rate? _refRate;
  String? _refKey;
  Decimal? _commissionFx;
  String? _fxKey;

  // ── Стороны / назначение / причина ──
  late final TextEditingController _description;
  late final TextEditingController _senderName;
  late final TextEditingController _senderPhone;
  late final TextEditingController _senderInfo;
  late final TextEditingController _receiverName;
  late final TextEditingController _receiverPhone;
  late final TextEditingController _receiverInfo;
  final _reason = TextEditingController();

  // ── Дилер ──
  late bool _dealerMode;
  late String _baseCurrency;
  late final TextEditingController _buyRate;
  late final TextEditingController _sellRate;

  /// Не-created: включена правка суммы.
  bool _editAmount = false;

  List<BranchAccount> _fromAccounts = const [];
  List<BranchAccount> _toAccounts = const [];
  StreamSubscription<List<BranchAccount>>? _fromSub;
  StreamSubscription<List<BranchAccount>>? _toSub;

  bool _saving = false;
  Object? _error;

  Transfer get _t => widget.transfer;
  bool get _isFullEdit => _t.isCreated;
  late final TransferQuote _before = TransferQuote.ofTransfer(_t);

  /// Сумму не-created перевода можно менять, пока не было выдач и перевод
  /// не привязан к партнёру (правила `update_transfer_amount`).
  bool get _canAmendAmount =>
      !_isFullEdit &&
      (_t.isToDelivery || _t.isWithCourier) &&
      _t.issuedAmount <= 0 &&
      !_t.isPartnerTransfer;

  @override
  void initState() {
    super.initState();
    final t = _t;
    _currency = t.currency.toUpperCase();
    _toCurrency = (t.toCurrency ?? '').trim().isEmpty ? _currency : t.toCurrency!.toUpperCase();
    _commissionCurrency = t.commissionCurrency.trim().isEmpty ? _currency : t.commissionCurrency.toUpperCase();
    _commissionType = t.commissionType;
    _commissionMode = t.commissionMode;
    _fromAccountId = t.fromAccountId.isEmpty ? null : t.fromAccountId;
    _toAccountId = t.toAccountId.isEmpty ? null : t.toAccountId;
    _commissionAccountId = t.commissionAccountId;

    _amount = MoneyEditingController(value: _dec(t.amount));
    _commissionValue = MoneyEditingController(value: t.commissionValue > 0 ? _dec(t.commissionValue) : null);
    // Курс — в нотации «1 сильная = X слабой», восстановленной из множителя.
    _rate = _before.rate;
    _rateCtrl = TextEditingController(
      text: _rate == null || _rate!.isIdentity ? '' : _quoteText(_rate!, _currency, _toCurrency),
    );

    _description = TextEditingController(text: t.description ?? '');
    _senderName = TextEditingController(text: t.senderName ?? '');
    _senderPhone = TextEditingController(text: t.senderPhone ?? '');
    _senderInfo = TextEditingController(text: t.senderInfo ?? '');
    _receiverName = TextEditingController(text: t.receiverName ?? '');
    _receiverPhone = TextEditingController(text: t.receiverPhone ?? '');
    _receiverInfo = TextEditingController(text: t.receiverInfo ?? '');

    _dealerMode = t.hasDealerRates;
    _baseCurrency = t.baseCurrency ?? 'USD';
    _buyRate = TextEditingController(text: t.buyRate != null ? _plain(t.buyRate!) : '');
    _sellRate = TextEditingController(text: t.sellRate != null ? _plain(t.sellRate!) : '');

    if (_isFullEdit) {
      _fromSub = sl<BranchRepository>().watchBranchAccounts(t.fromBranchId).listen((list) {
        if (mounted) setState(() => _fromAccounts = list);
      });
      _toSub = sl<BranchRepository>().watchBranchAccounts(t.toBranchId).listen((list) {
        if (mounted) setState(() => _toAccounts = list);
      });
      _syncRates();
    }
  }

  @override
  void dispose() {
    _fromSub?.cancel();
    _toSub?.cancel();
    for (final c in [
      _amount,
      _rateCtrl,
      _commissionValue,
      _description,
      _senderName,
      _senderPhone,
      _senderInfo,
      _receiverName,
      _receiverPhone,
      _receiverInfo,
      _reason,
      _buyRate,
      _sellRate,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  static Decimal _dec(double v) => Decimal.parse(v.toString());

  static String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  static String _quoteText(Rate r, String from, String to) {
    try {
      final (base, quote) = Rate.orientation(from, to);
      return Rate.quoted(from: from, to: to, value: r.valueIn(base, quote)).inputText;
    } on ArgumentError {
      return '';
    }
  }

  // ─────────────────────────── Курсы справочника ───────────────────────────

  String get _effectiveCommissionCurrency {
    if (_commissionMode == CommissionMode.fromAccount) {
      final acc = _fromAccounts.where((a) => a.id == _commissionAccountId).firstOrNull;
      return acc?.currency ?? _commissionCurrency;
    }
    return _commissionCurrency;
  }

  /// Подтягивает курс справочника для пары перевода (подсказка и
  /// отклонение в [RateField]) и курс пересчёта фиксированной комиссии.
  void _syncRates() {
    final pairKey = '$_currency/$_toCurrency';
    if (_refKey != pairKey) {
      _refKey = pairKey;
      _refRate = null;
      if (_currency != _toCurrency) {
        TransferRates.reference(_currency, _toCurrency).then((r) {
          if (mounted && _refKey == pairKey) setState(() => _refRate = r);
        });
      }
    }
    final commCur = _effectiveCommissionCurrency;
    final fxKey = '$commCur/$_currency';
    if (_fxKey != fxKey) {
      _fxKey = fxKey;
      _commissionFx = commCur == _currency ? Decimal.one : null;
      if (commCur != _currency) {
        TransferRates.multiplier(commCur, _currency).then((m) {
          if (mounted && _fxKey == fxKey) setState(() => _commissionFx = m);
        });
      }
    }
  }

  double? _balance(String? accountId) {
    if (accountId == null) return null;
    try {
      return context.read<DashboardBloc>().state.accountBalances[accountId];
    } catch (_) {
      return null;
    }
  }

  /// Доступно на счёте списания с учётом того, что старое списание будет
  /// возвращено (replace_pending: refund + новый debit одной операцией).
  Decimal? get _availableForEdit {
    final b = _balance(_fromAccountId);
    if (b == null) return null;
    var avail = _dec(b);
    if (_fromAccountId == _t.fromAccountId && _currency == _before.currency) {
      avail += _before.totalDebit.amount;
    }
    return avail;
  }

  TransferQuote get _after {
    if (!_isFullEdit) {
      final amount = _editAmount ? (_amount.decimal ?? Decimal.zero) : _before.amount.amount;
      // Фиксированная комиссия в другой валюте: курс восстанавливаем из
      // того, что посчитал сервер при создании.
      Decimal? fx;
      if (_t.commissionType == CommissionType.fixed &&
          _t.commissionValue > 0 &&
          _before.commissionInTransferCurrency != null) {
        fx = (_before.commissionInTransferCurrency!.amount / _dec(_t.commissionValue))
            .toDecimal(scaleOnInfinitePrecision: 12);
      }
      return TransferQuote.compute(
        amount: amount,
        currency: _before.currency,
        toCurrency: _before.toCurrency,
        rate: _before.rate,
        commissionType: _t.commissionType,
        commissionValue: _dec(_t.commissionValue),
        commissionCurrency: _t.commissionMode == CommissionMode.fromAccount
            ? _before.commission.currency
            : _t.commissionCurrency,
        commissionMode: _t.commissionMode,
        commissionFxRate: fx,
      );
    }
    return TransferQuote.compute(
      amount: _amount.decimal ?? Decimal.zero,
      currency: _currency,
      toCurrency: _toCurrency,
      rate: _currency == _toCurrency ? null : _rate,
      commissionType: _commissionType,
      commissionValue: _commissionValue.decimal,
      commissionCurrency: _effectiveCommissionCurrency,
      commissionMode: _commissionMode,
      commissionFxRate: _commissionFx,
      available: _availableForEdit,
    );
  }

  double get _dealerBuy => MoneyParser.tryParse(_buyRate.text)?.toDouble() ?? 0;
  double get _dealerSell => MoneyParser.tryParse(_sellRate.text)?.toDouble() ?? 0;
  bool get _dealerValid => _dealerMode && _dealerBuy > 0 && _dealerSell > 0;

  /// Есть несохранённые изменения (спросить перед закрытием).
  bool get _isDirty {
    final t = _t;
    String s(String? v) => (v ?? '').trim();
    return _amount.decimal != _before.amount.amount ||
        _reason.text.trim().isNotEmpty ||
        s(_description.text) != s(t.description) ||
        s(_senderName.text) != s(t.senderName) ||
        s(_senderPhone.text) != s(t.senderPhone) ||
        s(_senderInfo.text) != s(t.senderInfo) ||
        s(_receiverName.text) != s(t.receiverName) ||
        s(_receiverPhone.text) != s(t.receiverPhone) ||
        s(_receiverInfo.text) != s(t.receiverInfo) ||
        (_isFullEdit &&
            (_fromAccountId != (t.fromAccountId.isEmpty ? null : t.fromAccountId) ||
                _toCurrency != _before.toCurrency ||
                _rate != _before.rate ||
                _commissionType != t.commissionType ||
                _commissionMode != t.commissionMode ||
                (_commissionValue.decimal ?? Decimal.zero) != _dec(t.commissionValue) ||
                _dealerMode != t.hasDealerRates));
  }

  // ─────────────────────────── Сохранение ───────────────────────────

  bool get _moneyChanged {
    if (_isFullEdit) return true;
    final a = _amount.decimal;
    return _editAmount && a != null && a != _before.amount.amount;
  }

  Future<void> _submit() async {
    if (_saving) return;
    setState(() => _error = null);
    if (!validateAppForm(_formKey)) return;
    if (_isFullEdit) {
      await _submitFull();
    } else {
      await _submitMeta();
    }
  }

  Future<void> _submitFull() async {
    if (_fromAccountId == null) {
      setState(() => _error = 'Выберите счёт отправителя');
      return;
    }
    if (_commissionMode == CommissionMode.fromAccount && _commissionAccountId == null) {
      setState(() => _error = 'Выберите счёт для зачисления комиссии');
      return;
    }
    final after = _after;
    if (!after.isValid) {
      setState(() => _error = after.messages.join('\n'));
      return;
    }
    final reason = _reason.text.trim();
    final bloc = context.read<TransferBloc>();
    final multiplier = after.multiplier ?? Decimal.one;

    setState(() => _saving = true);
    final ok = await confirmMoneyOp(
      context,
      title: 'Сохранить изменения перевода?',
      confirmLabel: 'Сохранить',
      summary: _summary(after, reason),
      onConfirm: () => bloc.runCommand(TransferReplacePendingRequested(
        transferId: _t.id,
        fromAccountId: _fromAccountId,
        amount: after.amount.toDouble(),
        currency: _currency,
        toCurrency: _toCurrency,
        exchangeRate: multiplier.toDouble(),
        commissionType: _commissionType.name,
        commissionValue: (_commissionValue.decimal ?? Decimal.zero).toDouble(),
        commissionCurrency: _effectiveCommissionCurrency,
        commissionMode: _commissionMode.name,
        commissionAccountId: _commissionMode == CommissionMode.fromAccount ? _commissionAccountId : null,
        toAccountId: _toAccountId ?? '',
        description: _description.text.trim(),
        senderName: _senderName.text.trim(),
        senderPhone: _senderPhone.text.trim(),
        senderInfo: _senderInfo.text.trim(),
        receiverName: _receiverName.text.trim(),
        receiverPhone: _receiverPhone.text.trim(),
        receiverInfo: _receiverInfo.text.trim(),
        amendmentNote: reason.isEmpty ? null : reason,
        buyRate: _dealerValid ? _dealerBuy : null,
        sellRate: _dealerValid ? _dealerSell : null,
        baseCurrency: _dealerValid ? _baseCurrency : null,
      )),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) widget.onSaved();
  }

  Future<void> _submitMeta() async {
    final bloc = context.read<TransferBloc>();
    final reason = _reason.text.trim();
    final newAmount = _moneyChanged ? _amount.decimal : null;

    if (newAmount != null) {
      // Бухгалтер: изменение суммы принятого перевода — через согласование.
      final go = await context.guardAmendTransferAmount(_t, newAmount: newAmount.toDouble(), note: reason);
      if (!mounted) return;
      if (!go) {
        widget.onSaved();
        return;
      }
    }

    final event = TransferUpdateRequested(
      transferId: _t.id,
      amount: newAmount?.toDouble(),
      description: _description.text.trim().isEmpty ? null : _description.text.trim(),
      senderName: _senderName.text.trim(),
      senderPhone: _senderPhone.text.trim(),
      senderInfo: _senderInfo.text.trim(),
      receiverName: _receiverName.text.trim(),
      receiverPhone: _receiverPhone.text.trim(),
      receiverInfo: _receiverInfo.text.trim(),
      amendmentNote: newAmount != null && reason.isNotEmpty ? reason : null,
    );

    if (newAmount != null) {
      setState(() => _saving = true);
      final ok = await confirmMoneyOp(
        context,
        title: 'Изменить сумму перевода?',
        confirmLabel: 'Изменить сумму',
        summary: _summary(_after, reason),
        onConfirm: () => bloc.runCommand(event),
      );
      if (!mounted) return;
      setState(() => _saving = false);
      if (ok) widget.onSaved();
      return;
    }

    // Только реквизиты — денежного эффекта нет, подтверждение не нужно.
    setState(() => _saving = true);
    try {
      await bloc.runCommand(event);
      if (mounted) widget.onSaved();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Сводка «было → станет» для подтверждения.
  MoneyOpSummary _summary(TransferQuote after, String reason) {
    final b = _before;
    String pair(Money x, Money y) =>
        x == y ? y.format(exact: true) : '${x.format(exact: true)} → ${y.format(exact: true)}';
    String text(String x, String y) => x == y ? y : '$x → $y';
    String rateLabel(TransferQuote q) => q.isCrossCurrency ? (q.rate?.label ?? '—') : 'без конвертации';
    final receiveBefore = b.receiverGetsConverted ?? b.receiverGets;
    final receiveAfter = after.receiverGetsConverted ?? after.receiverGets;

    final balances = <BalanceChange>[];
    final balance = _balance(_fromAccountId);
    if (balance != null && _fromAccountId == _t.fromAccountId && after.currency == b.currency) {
      final before = Money(_dec(balance), after.currency);
      balances.add(BalanceChange(
        label: 'Счёт списания',
        before: before,
        after: before + b.totalDebit - after.totalDebit,
      ));
    }

    return MoneyOpSummary(
      lines: [
        MoneySummaryLine.text('Перевод', TransferMoneyActions.transferCode(_t)),
        MoneySummaryLine.text('Сумма', pair(b.amount, after.amount)),
        if (b.isCrossCurrency || after.isCrossCurrency)
          MoneySummaryLine.text('Курс', text(rateLabel(b), rateLabel(after))),
        if (b.commission.isPositive || after.commission.isPositive)
          MoneySummaryLine.text('Комиссия', pair(b.commission, after.commission)),
        MoneySummaryLine.text('Спишем со счёта', pair(b.totalDebit, after.totalDebit)),
        MoneySummaryLine.text('Получатель получит', pair(receiveBefore, receiveAfter), emphasis: true),
        if (_isFullEdit && _fromAccountId != _t.fromAccountId)
          MoneySummaryLine.text('Счёт списания', _accountName(_fromAccounts, _fromAccountId) ?? '—'),
        if (reason.isNotEmpty) MoneySummaryLine.text('Причина', reason),
      ],
      balances: balances,
      warnings: [
        if (_isFullEdit && _rate != null && _refRate != null && _rate!.deviatesFrom(_refRate!))
          'Курс отличается от справочника на ${MoneyFormat.percent(_rate!.deviationPercent(_refRate!))}',
      ],
      footnote: _isFullEdit
          ? 'Старое списание вернётся на счёт, новое будет проведено одной операцией.'
          : 'Сумма к выдаче пересчитается. Изменение попадёт в журнал правок.',
    );
  }

  static String? _accountName(List<BranchAccount> list, String? id) {
    final a = list.where((x) => x.id == id).firstOrNull;
    return a == null ? null : '${accountLabel(a)} · ${a.currency}';
  }

  // ─────────────────────────── UI ───────────────────────────

  @override
  Widget build(BuildContext context) {
    final form = AppFormLayout(
      isDirty: !_saving && _isDirty,
      banner: _error == null
          ? null
          : FormErrorBanner(
              error: _error,
              title: _error is String ? 'Проверьте данные' : null,
              onDismiss: () => setState(() => _error = null),
            ),
      actionBar: FormActionBar(
        primaryLabel: 'Сохранить',
        primaryIcon: AppIcons.save,
        loading: _saving,
        onPrimary: _submit,
      ),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _BeforeAfterCard(before: _before, after: _after),
            const SizedBox(height: AppSpacing.lg),
            if (_isFullEdit) ...[
              _financeSection(),
              const SizedBox(height: AppSpacing.lg),
              DealerModeSection(
                enabled: _dealerMode,
                onToggle: (v) => setState(() => _dealerMode = v),
                baseCurrency: _baseCurrency,
                sourceCurrency: _currency,
                onBaseChanged: (v) => setState(() => _baseCurrency = v),
                buyController: _buyRate,
                sellController: _sellRate,
                onRatesChanged: () => setState(() {}),
                spreadProfit: _baseCurrency == _currency
                    ? 0
                    : DealerModeSection.spreadOf(
                        amount: (_amount.decimal ?? Decimal.zero).toDouble(),
                        buy: _dealerBuy,
                        sell: _dealerSell,
                      ),
              ),
              const SizedBox(height: AppSpacing.lg),
            ] else
              _amountAmendSection(),
            _contactsSection(),
            const SizedBox(height: AppSpacing.lg),
            _section('Назначение'),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: _description,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Назначение платежа',
                hintText: 'Оплата по договору…',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            if (_isFullEdit || _editAmount) ...[
              const SizedBox(height: AppSpacing.md),
              ReasonField(
                controller: _reason,
                label: 'Причина правки',
                quickReasons: const ['Ошибка в сумме', 'Ошибка в курсе', 'Ошибка в реквизитах', 'Просьба клиента'],
                enabled: !_saving,
              ),
            ],
          ],
        ),
      ),
    );

    if (AppFormScope.of(context) != AppFormPresentation.inline) return form;

    // Старый вызов `showDialog(builder: (_) => EditTransferDialog(...))` —
    // сами оборачиваемся в диалог с заголовком.
    final size = MediaQuery.sizeOf(context);
    return Dialog(
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 720, maxHeight: size.height * 0.9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.lg, AppSpacing.sm, AppSpacing.sm),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${_isFullEdit ? 'Редактировать перевод' : 'Поправить перевод'} '
                      '${TransferMoneyActions.transferCode(_t)}',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Закрыть',
                    icon: const Icon(AppIcons.close),
                    onPressed: _saving ? null : () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
            ),
            Flexible(child: AppFormScope(presentation: AppFormPresentation.dialog, child: form)),
          ],
        ),
      ),
    );
  }

  Widget _financeSection() {
    final cross = _currency != _toCurrency;
    final toCurrencies = {...CurrencyCatalog.codes, _toCurrency}.toList();
    final toOptions = _toAccounts.where((a) => a.currency == _toCurrency).toList();
    final fromCurrencies = _fromAccounts.map((a) => a.currency).toSet().toList();
    final commissionAccount = _fromAccounts.where((a) => a.id == _commissionAccountId).firstOrNull;
    final after = _after;
    final commissionIssue = [
      TransferQuoteIssue.commissionFxMissing,
      TransferQuoteIssue.commissionPercentForeignAccount,
      TransferQuoteIssue.commissionTooBig,
    ].where(after.has).map(after.describe).firstOrNull;
    final balance = _availableForEdit;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _section('Финансы'),
        const SizedBox(height: AppSpacing.sm),
        DropdownButtonFormField<String>(
          key: ValueKey('from-${_fromAccounts.length}'),
          initialValue: _fromAccounts.any((a) => a.id == _fromAccountId) ? _fromAccountId : null,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Счёт отправителя', border: OutlineInputBorder(), isDense: true),
          validator: (v) => v == null ? 'Выберите счёт отправителя' : null,
          items: [
            for (final a in _fromAccounts)
              DropdownMenuItem(value: a.id, child: Text('${accountLabel(a)} (${a.currency})', overflow: TextOverflow.ellipsis)),
          ],
          onChanged: _saving
              ? null
              : (v) => setState(() {
                    _fromAccountId = v;
                    final m = _fromAccounts.where((a) => a.id == v).firstOrNull;
                    if (m != null && m.currency != _currency) {
                      final old = _currency;
                      _currency = m.currency;
                      if (_toCurrency == old) _toCurrency = m.currency;
                      if (_commissionCurrency == old) _commissionCurrency = m.currency;
                    }
                    _syncRates();
                  }),
        ),
        const SizedBox(height: AppSpacing.md),
        MoneyField(
          key: ValueKey('amount-$_currency'),
          controller: _amount,
          currency: _currency,
          label: 'Сумма перевода',
          available: balance,
          enabled: !_saving,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: AppSpacing.md),
        DropdownButtonFormField<String>(
          key: ValueKey('to-cur-$_toCurrency'),
          initialValue: _toCurrency,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Валюта получения', border: OutlineInputBorder(), isDense: true),
          items: [
            for (final c in toCurrencies) DropdownMenuItem(value: c, child: Text(CurrencyUtils.display(c))),
          ],
          onChanged: _saving
              ? null
              : (v) {
                  if (v == null || v == _toCurrency) return;
                  setState(() {
                    _toCurrency = v;
                    _rate = null;
                    if (!toOptions.any((a) => a.id == _toAccountId)) _toAccountId = null;
                    _syncRates();
                  });
                },
        ),
        if (cross) ...[
          const SizedBox(height: AppSpacing.md),
          RateField(
            controller: _rateCtrl,
            from: _currency,
            to: _toCurrency,
            initialRate: _rate,
            reference: _refRate,
            enabled: !_saving,
            onChanged: (r) => setState(() => _rate = r),
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        TransferCommissionInput(
          type: _commissionType,
          onTypeChanged: (v) => setState(() => _commissionType = v),
          controller: _commissionValue,
          currency: _effectiveCommissionCurrency,
          currencies: fromCurrencies.isEmpty ? [_currency] : fromCurrencies,
          onCurrencyChanged: _commissionMode == CommissionMode.fromAccount
              ? null
              : (v) => setState(() {
                    _commissionCurrency = v;
                    _syncRates();
                  }),
          errorText: commissionIssue,
          enabled: !_saving,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: AppSpacing.sm),
        CommissionModePicker(
          mode: _commissionMode,
          enabled: !_saving,
          onChanged: (m) => setState(() {
            _commissionMode = m;
            if (m != CommissionMode.fromAccount) _commissionAccountId = null;
            _syncRates();
          }),
        ),
        if (_commissionMode == CommissionMode.fromAccount) ...[
          const SizedBox(height: AppSpacing.sm),
          DropdownButtonFormField<String>(
            key: ValueKey('comm-acc-${_fromAccounts.length}'),
            initialValue: commissionAccount?.id,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Счёт для зачисления комиссии',
              helperText: 'Комиссия будет зачислена на этот счёт как доход',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            validator: (v) => v == null ? 'Выберите счёт для зачисления комиссии' : null,
            items: [
              for (final a in _fromAccounts)
                DropdownMenuItem(value: a.id, child: Text('${accountLabel(a)} (${a.currency})', overflow: TextOverflow.ellipsis)),
            ],
            onChanged: _saving
                ? null
                : (v) => setState(() {
                      _commissionAccountId = v;
                      _syncRates();
                    }),
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        DropdownButtonFormField<String?>(
          key: ValueKey('to-acc-$_toCurrency-${_toAccounts.length}'),
          initialValue: toOptions.any((a) => a.id == _toAccountId) ? _toAccountId : null,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Счёт получателя (необязательно)',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          items: [
            const DropdownMenuItem<String?>(value: null, child: Text('— выберет получатель при приёме —')),
            for (final a in toOptions)
              DropdownMenuItem<String?>(value: a.id, child: Text('${accountLabel(a)} (${a.currency})', overflow: TextOverflow.ellipsis)),
          ],
          onChanged: _saving ? null : (v) => setState(() => _toAccountId = v),
        ),
      ],
    );
  }

  Widget _amountAmendSection() {
    if (!_canAmendAmount) {
      return Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.lg),
        child: Text(
          _t.issuedAmount > 0
              ? 'По переводу уже были выдачи — сумму изменить нельзя. Меняются только реквизиты.'
              : (_t.isPartnerTransfer
                  ? 'Перевод привязан к партнёру — сумму меняют через отвязку и повторную привязку.'
                  : 'Меняются только реквизиты сторон и назначение.'),
          style: TextStyle(fontSize: 12, color: FormKitStyle.secondaryText(context)),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            value: _editAmount,
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('Изменить сумму перевода', style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: const Text('Сумма к выдаче пересчитается. У бухгалтера — через согласование директора.'),
            onChanged: _saving
                ? null
                : (v) => setState(() {
                      _editAmount = v;
                      if (!v) _amount.decimal = _before.amount.amount;
                    }),
          ),
          if (_editAmount)
            MoneyField(
              controller: _amount,
              currency: _before.currency,
              label: 'Новая сумма перевода',
              enabled: !_saving,
              onChanged: (_) => setState(() {}),
            ),
        ],
      ),
    );
  }

  Widget _contactsSection() {
    Widget field(TextEditingController c, String label, {TextInputType? type, TextCapitalization? caps}) =>
        TextField(
          controller: c,
          keyboardType: type,
          textCapitalization: caps ?? TextCapitalization.none,
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _section('Стороны'),
        const SizedBox(height: AppSpacing.sm),
        _pair(
          field(_senderName, 'Имя отправителя', caps: TextCapitalization.words),
          field(_senderPhone, 'Телефон отправителя', type: TextInputType.phone),
        ),
        const SizedBox(height: AppSpacing.sm),
        field(_senderInfo, 'Реквизиты отправителя'),
        const SizedBox(height: AppSpacing.md),
        _pair(
          field(_receiverName, 'Имя получателя', caps: TextCapitalization.words),
          field(_receiverPhone, 'Телефон получателя', type: TextInputType.phone),
        ),
        const SizedBox(height: AppSpacing.sm),
        field(_receiverInfo, 'Реквизиты получателя'),
      ],
    );
  }

  Widget _pair(Widget a, Widget b) {
    if (MediaQuery.sizeOf(context).width < FormKitStyle.dialogBreakpoint) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [a, const SizedBox(height: AppSpacing.sm), b],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [Expanded(child: a), const SizedBox(width: AppSpacing.sm), Expanded(child: b)],
    );
  }

  Widget _section(String text) =>
      Text(text, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700));
}

/// «Было → станет» по ключевым суммам перевода.
class _BeforeAfterCard extends StatelessWidget {
  const _BeforeAfterCard({required this.before, required this.after});

  final TransferQuote before;
  final TransferQuote after;

  @override
  Widget build(BuildContext context) {
    final rows = <(String, String, String)>[
      ('Сумма', before.amount.format(exact: true), after.amount.format(exact: true)),
      if (before.isCrossCurrency || after.isCrossCurrency)
        ('Курс', before.rate?.label ?? '—', after.isCrossCurrency ? (after.rate?.label ?? '—') : 'без конвертации'),
      if (before.commission.isPositive || after.commission.isPositive)
        ('Комиссия', before.commission.format(exact: true), after.commission.format(exact: true)),
      ('Спишем со счёта', before.totalDebit.format(exact: true), after.totalDebit.format(exact: true)),
      (
        'Получатель получит',
        (before.receiverGetsConverted ?? before.receiverGets).format(exact: true),
        after.receiverGetsConverted?.format(exact: true) ?? 'нужен курс',
      ),
    ];
    final secondary = FormKitStyle.secondaryText(context);
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: FormKitStyle.panel(context),
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        border: Border.all(color: FormKitStyle.border(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Было → станет', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: secondary)),
          const SizedBox(height: AppSpacing.xs),
          for (final (label, was, now) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 140,
                    child: Text(label, style: TextStyle(fontSize: 12.5, color: secondary)),
                  ),
                  Expanded(
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      children: [
                        if (was != now) ...[
                          Text(
                            was,
                            style: FormKitStyle.amount(context, fontSize: 12.5, color: secondary)
                                .copyWith(decoration: TextDecoration.lineThrough),
                          ),
                          Icon(AppIcons.arrow_forward, size: 14, color: secondary),
                        ],
                        Text(
                          now,
                          style: FormKitStyle.amount(
                            context,
                            fontSize: 13,
                            fontWeight: was != now ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
