import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/di/injection.dart';
import 'package:ethnocount/core/extensions/context_x.dart';
import 'package:ethnocount/core/icons/app_icons.dart';
import 'package:ethnocount/domain/entities/branch_account.dart';
import 'package:ethnocount/domain/entities/transfer.dart';
import 'package:ethnocount/domain/repositories/branch_repository.dart';
import 'package:ethnocount/domain/repositories/transfer_repository.dart';
import 'package:ethnocount/domain/services/transfer_quote.dart';
import 'package:ethnocount/presentation/common/forms/form_kit.dart';
import 'package:ethnocount/presentation/common/forms/form_kit_style.dart';
import 'package:ethnocount/presentation/dashboard/bloc/dashboard_bloc.dart';
import 'package:ethnocount/presentation/transfers/bloc/transfer_bloc.dart';
import 'package:ethnocount/presentation/transfers/widgets/accept_transfer_account_dialog.dart';
import 'package:ethnocount/presentation/transfers/widgets/payout_account_picker.dart';

/// Денежные действия над переводом с единым UX: сводка с точными суммами
/// (`confirmMoneyOp`), ожидание ответа сервера в окне подтверждения,
/// понятные ошибки (`FormErrorBanner`) и обязательная причина для
/// разрушительных операций (`ReasonField`).
///
/// Используется на «Переводах», «Управлении переводами», «Принятых» и в
/// быстрых действиях статус-чипа — одинаковые правила везде.
class TransferMoneyActions {
  TransferMoneyActions._();

  /// Шаблоны причин отмены / отката.
  static const cancelReasons = <String>[
    'Ошибка в сумме',
    'Ошибка в реквизитах',
    'Дубль',
    'Клиент отказался',
  ];

  static const reverseReasons = <String>[
    'Выдано по ошибке',
    'Выдано не тому получателю',
    'Ошибка в сумме выдачи',
  ];

  // ───────────────────────── Принять (FK-04) ─────────────────────────

  /// «Принять перевод»: сводка, где «Получатель получит» — в ВАЛЮТЕ
  /// ПОЛУЧЕНИЯ (сумма, которую потом выдают), затем `confirm_transfer`.
  /// Если счёт зачисления не задан — открывается распределение по счетам
  /// ([showAcceptTransferAccountDialog]) со своей сводкой.
  ///
  /// `true` — перевод принят.
  static Future<bool> accept(BuildContext context, Transfer t) async {
    if (t.toAccountId.isEmpty) {
      return showAcceptTransferAccountDialog(context, t);
    }
    final bloc = context.read<TransferBloc>();
    final account = _findAccount(context, t.toBranchId, t.toAccountId);
    return confirmMoneyOp(
      context,
      title: 'Принять перевод ${transferCode(t)}?',
      confirmLabel: 'Принять',
      summary: acceptSummary(t, accountName: account == null ? null : accountLabel(account)),
      onConfirm: () => bloc.runCommand(TransferConfirmRequested(t.id)),
    );
  }

  /// Сводка приёма: сумма перевода, комиссия, курс и «Получатель получит»
  /// в валюте получения. [receive] — если зачисление идёт в другой валюте
  /// (счёт в другой валюте, сервер пересчитает по справочнику).
  static MoneyOpSummary acceptSummary(
    Transfer t, {
    String? accountName,
    Money? receive,
    List<String> warnings = const <String>[],
  }) {
    final q = TransferQuote.ofTransfer(t);
    final gets = receive ?? q.receiverGetsConverted ?? q.receiverGets;
    return MoneyOpSummary(
      lines: [
        MoneySummaryLine.text('Перевод', transferCode(t)),
        MoneySummaryLine.money('Сумма перевода', q.amount),
        if (q.commission.isPositive)
          MoneySummaryLine.money('Комиссия', q.commission, hint: t.commissionMode.displayName),
        if (q.isCrossCurrency && q.rate != null && receive == null)
          MoneySummaryLine.text('Курс', q.rate!.label),
        MoneySummaryLine.money('Получатель получит', gets, emphasis: true),
        if (accountName != null) MoneySummaryLine.text('Счёт зачисления', accountName),
      ],
      warnings: warnings,
      footnote: 'Комиссия будет зафиксирована, статус сменится на «К выдаче». '
          'Отменить приём нельзя.',
    );
  }

  // ───────────────────────── Выдача ─────────────────────────

  /// Выдача получателю (полная или частичная) через `issue_transfer_partial`
  /// по модели net-0: оператор выбирает счёт (касса / карта) и сумму
  /// (не больше остатка), видит сводку и подтверждает.
  ///
  /// [payoutAccounts] — счета филиала-получателя; если не переданы,
  /// берутся из `DashboardBloc` или загружаются. [presetFullRemaining] —
  /// подставить весь остаток («Выдать всё»).
  ///
  /// `true` — выдача проведена.
  static Future<bool> issue(
    BuildContext context,
    Transfer t, {
    List<BranchAccount>? payoutAccounts,
    bool presetFullRemaining = false,
  }) async {
    if (t.isPartnerTransfer) {
      context.showSnackBar(
        'Перевод привязан к партнёру — выплату делает партнёр. Сначала отвяжите его от партнёра.',
        isError: true,
      );
      return false;
    }
    final bloc = context.read<TransferBloc>();
    final balances = _balances(context);
    var accounts = payoutAccounts;
    if (accounts == null || accounts.isEmpty) {
      accounts = _dashboardAccounts(context, t.toBranchId);
    }

    // Свежий перевод: остаток мог измениться (выдачи других кассиров).
    final fresh = await sl<TransferRepository>().getTransfer(t.id);
    final actual = fresh.fold((_) => t, (v) => v);
    if (accounts == null || accounts.isEmpty) {
      accounts = await _loadAccounts(actual.toBranchId);
    }
    if (!context.mounted) return false;

    if (actual.isCreated) {
      context.showSnackBar('Сначала примите перевод — выдача возможна после приёма.', isError: true);
      return false;
    }
    if (actual.remainingToIssue <= 0) {
      context.showSnackBar('Нет остатка к выдаче.', isError: true);
      return false;
    }

    final done = await showAppForm<bool>(
      context: context,
      title: 'Выдача ${transferCode(actual)}',
      subtitle: actual.receiverName?.isNotEmpty == true ? 'Получатель: ${actual.receiverName}' : null,
      size: AppFormSize.small,
      builder: (_) => _IssueTransferForm(
        transfer: actual,
        bloc: bloc,
        payoutAccounts: accounts ?? const <BranchAccount>[],
        balances: balances,
        presetFullRemaining: presetFullRemaining,
      ),
    );
    return done == true;
  }

  // ───────────────────────── Отмена / откат ─────────────────────────

  /// Отмена ошибочно созданного перевода (`delete_transfer`): причина
  /// обязательна, затем сводка «что вернётся» и подтверждение.
  static Future<bool> cancelCreated(BuildContext context, Transfer t) async {
    final reason = await askReason(
      context,
      title: 'Отменить перевод ${transferCode(t)}?',
      explanation: 'Деньги вернутся на счёт отправителя, комиссия (если она '
          'зачислена на отдельный счёт) откатится. Перевод исчезнет из '
          'списка, его снимок останется в журнале удалённых переводов.',
      quickReasons: cancelReasons,
    );
    if (reason == null || !context.mounted) return false;
    final q = TransferQuote.ofTransfer(t);
    final ok = await confirmMoneyOp(
      context,
      title: 'Отменить перевод ${transferCode(t)}?',
      confirmLabel: 'Отменить перевод',
      destructive: true,
      summary: MoneyOpSummary(
        lines: [
          MoneySummaryLine.text('Перевод', transferCode(t)),
          MoneySummaryLine.money('Вернём на счёт отправителя', q.totalDebit, emphasis: true),
          if (q.commissionCredit != null)
            MoneySummaryLine.money('Снимем со счёта комиссии', q.commissionCredit!),
          MoneySummaryLine.text('Причина', reason),
        ],
        footnote: 'Действие необратимо и фиксируется в журнале.',
      ),
      onConfirm: () => _rpc('delete_transfer', t.id, reason),
    );
    if (ok && context.mounted) {
      context.showSnackBar('Перевод ${transferCode(t)} отменён');
    }
    return ok;
  }

  /// Откат ВЫДАННОГО обычного перевода (`reverse_delivered_transfer`,
  /// только Creator/Director): причина обязательна, затем сводка.
  static Future<bool> reverseDelivered(BuildContext context, Transfer t) async {
    final reason = await askReason(
      context,
      title: 'Откатить выдачу ${transferCode(t)}?',
      explanation: 'Перевод уже выдан. Откат сторнирует проводки перевода и '
          'выдачи: деньги вернутся на счёт отправителя, перевод будет удалён '
          '(снимок останется в журнале). Выполняйте только при реальной '
          'ошибке выдачи.',
      quickReasons: reverseReasons,
    );
    if (reason == null || !context.mounted) return false;
    final q = TransferQuote.ofTransfer(t);
    final toCur = q.toCurrency;
    final issued = t.issuedAmount > 0 ? t.issuedAmount : t.convertedAmount;
    final ok = await confirmMoneyOp(
      context,
      title: 'Откатить выдачу ${transferCode(t)}?',
      confirmLabel: 'Откатить выдачу',
      destructive: true,
      summary: MoneyOpSummary(
        lines: [
          MoneySummaryLine.text('Перевод', transferCode(t)),
          MoneySummaryLine.money('Выдано получателю', Money.fromDouble(issued, toCur)),
          MoneySummaryLine.money('Вернём на счёт отправителя', q.totalDebit, emphasis: true),
          if (q.commissionCredit != null)
            MoneySummaryLine.money('Снимем доход комиссии', q.commissionCredit!),
          MoneySummaryLine.text('Причина', reason),
        ],
        warnings: const ['Выданные получателю наличные система не возвращает — '
            'их нужно забрать у получателя отдельно.'],
        footnote: 'Действие необратимо и фиксируется в аудите.',
      ),
      onConfirm: () => _rpc('reverse_delivered_transfer', t.id, reason),
    );
    if (ok && context.mounted) {
      context.showSnackBar('Выдача ${transferCode(t)} откачена');
    }
    return ok;
  }

  /// Шаг «Причина»: обязательный [ReasonField] (минимум 3 символа) с
  /// шаблонами. `null` — оператор передумал.
  static Future<String?> askReason(
    BuildContext context, {
    required String title,
    required String explanation,
    List<String> quickReasons = const <String>[],
    String primaryLabel = 'Далее',
  }) {
    return showAppForm<String>(
      context: context,
      title: title,
      size: AppFormSize.small,
      sidePanelOnDesktop: false,
      builder: (_) => _ReasonStep(
        explanation: explanation,
        quickReasons: quickReasons,
        primaryLabel: primaryLabel,
      ),
    );
  }

  /// Короткий код перевода для заголовков.
  static String transferCode(Transfer t) {
    final code = t.transactionCode?.trim() ?? '';
    if (code.isNotEmpty) return code;
    return t.id.length > 8 ? t.id.substring(0, 8) : t.id;
  }

  static Future<void> _rpc(String fn, String transferId, String reason) async {
    await Supabase.instance.client.rpc(fn, params: <String, dynamic>{
      'p_transfer_id': transferId,
      'p_reason': reason,
    });
  }

  static Map<String, double> _balances(BuildContext context) {
    try {
      return context.read<DashboardBloc>().state.accountBalances;
    } catch (_) {
      return const <String, double>{};
    }
  }

  static List<BranchAccount>? _dashboardAccounts(BuildContext context, String branchId) {
    try {
      return context.read<DashboardBloc>().state.branchAccounts[branchId];
    } catch (_) {
      return null;
    }
  }

  static BranchAccount? _findAccount(BuildContext context, String branchId, String accountId) {
    final list = _dashboardAccounts(context, branchId);
    if (list == null) return null;
    for (final a in list) {
      if (a.id == accountId) return a;
    }
    return null;
  }

  static Future<List<BranchAccount>> _loadAccounts(String branchId) async {
    try {
      return await sl<BranchRepository>()
          .watchBranchAccounts(branchId)
          .first
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      return const <BranchAccount>[];
    }
  }
}

// ───────────────────────── Форма выдачи ─────────────────────────

class _IssueTransferForm extends StatefulWidget {
  const _IssueTransferForm({
    required this.transfer,
    required this.bloc,
    required this.payoutAccounts,
    required this.balances,
    required this.presetFullRemaining,
  });

  final Transfer transfer;
  final TransferBloc bloc;
  final List<BranchAccount> payoutAccounts;
  final Map<String, double> balances;
  final bool presetFullRemaining;

  @override
  State<_IssueTransferForm> createState() => _IssueTransferFormState();
}

class _IssueTransferFormState extends State<_IssueTransferForm> {
  final _formKey = GlobalKey<FormState>();
  late final MoneyEditingController _amount;
  final _note = TextEditingController();
  String? _accountId;
  String? _accountError;
  bool _submitting = false;

  Transfer get _t => widget.transfer;
  String get _cur => (_t.toCurrency ?? '').trim().isEmpty ? _t.currency : _t.toCurrency!;

  /// Остаток к выдаче — ровно столько, сколько видит сервер (до копеек
  /// валюты получения; лишние знаки double отбрасываем вниз, чтобы не
  /// попросить у сервера больше остатка).
  late final Decimal _remaining = _floorToCurrency(_t.remainingToIssue, _cur);
  late final Decimal _issued = _roundToCurrency(_t.issuedAmount, _cur);
  late final Decimal _total = _roundToCurrency(_t.convertedAmount, _cur);

  @override
  void initState() {
    super.initState();
    _amount = MoneyEditingController(value: widget.presetFullRemaining ? _remaining : null);
    _amount.addListener(_onAmount);
    final matching = PayoutAccountPicker.sorted(widget.payoutAccounts, _cur)
        .where((a) => a.currency == _cur)
        .toList();
    if (_t.toAccountId.isNotEmpty && matching.any((a) => a.id == _t.toAccountId)) {
      _accountId = _t.toAccountId;
    } else if (matching.isNotEmpty) {
      _accountId = matching.first.id;
    }
  }

  void _onAmount() => setState(() {});

  @override
  void dispose() {
    _amount.removeListener(_onAmount);
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  void _setQuick(Decimal v) {
    _amount.decimal = _floorDecimal(v, CurrencyCatalog.minorUnits(_cur));
    _formKey.currentState?.validate();
  }

  BranchAccount? get _account {
    for (final a in widget.payoutAccounts) {
      if (a.id == _accountId) return a;
    }
    return null;
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final valid = validateAppForm(_formKey);
    final account = _account;
    setState(() => _accountError = account == null ? 'Выберите счёт, с которого выдаёте (касса или карта)' : null);
    if (!valid || account == null) return;
    final amount = _amount.decimal;
    if (amount == null) return;

    final issue = Money(amount, _cur);
    final remainingAfter = Money(_remaining - amount, _cur);
    final isFull = remainingAfter.amount <= Decimal.zero;
    final note = _note.text.trim();

    setState(() => _submitting = true);
    final ok = await confirmMoneyOp(
      context,
      title: isFull ? 'Выдать перевод полностью?' : 'Выдать часть перевода?',
      confirmLabel: 'Выдать',
      summary: MoneyOpSummary(
        lines: [
          MoneySummaryLine.text('Перевод', TransferMoneyActions.transferCode(_t)),
          if ((_t.receiverName ?? '').isNotEmpty) MoneySummaryLine.text('Получатель', _t.receiverName!),
          MoneySummaryLine.money('Выдаём', issue, emphasis: true),
          MoneySummaryLine.text('Счёт выдачи', '${accountLabel(account)} · ${account.currency}'),
          if (note.isNotEmpty) MoneySummaryLine.text('Комментарий', note),
        ],
        balances: [
          BalanceChange(
            label: 'Остаток к выдаче',
            before: Money(_remaining, _cur),
            after: Money(isFull ? Decimal.zero : remainingAfter.amount, _cur),
          ),
        ],
        footnote: isFull
            ? 'Перевод получит статус «Выдан».'
            : 'Перевод останется открытым до выдачи остатка.',
      ),
      onConfirm: () => widget.bloc.runCommand(TransferIssuePartialRequested(
        transferId: _t.id,
        // Весь остаток — отправляем точное значение остатка сервера, чтобы
        // не осталось «хвоста» из-за округления.
        amount: isFull ? _t.remainingToIssue : amount.toDouble(),
        note: note.isEmpty ? null : note,
        fromAccountId: account.id,
      )),
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    if (ok) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = FormKitStyle.secondaryText(context);
    final amount = _amount.decimal;
    return AppFormLayout(
      isDirty: !_submitting &&
          ((_amount.text.isNotEmpty && !widget.presetFullRemaining) || _note.text.isNotEmpty),
      actionBar: FormActionBar(
        primaryLabel: 'Выдать',
        primaryIcon: AppIcons.payments,
        loading: _submitting,
        onPrimary: _submit,
      ),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: FormKitStyle.panel(context),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: FormKitStyle.border(context)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _InfoRow(label: 'Сумма к получению', value: Money(_total, _cur).format(exact: true)),
                  _InfoRow(label: 'Уже выдано', value: Money(_issued, _cur).format(exact: true)),
                  _InfoRow(
                    label: 'Остаток к выдаче',
                    value: Money(_remaining, _cur).format(exact: true),
                    emphasis: true,
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            MoneyField(
              controller: _amount,
              currency: _cur,
              label: 'Сумма выдачи',
              autofocus: !widget.presetFullRemaining,
              max: _remaining,
              maxErrorText: 'Не больше остатка к выдаче: ${Money(_remaining, _cur).format(exact: true)}',
              enabled: !_submitting,
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                for (final p in const [25, 50, 75])
                  ActionChip(
                    label: Text('$p%'),
                    onPressed: _submitting
                        ? null
                        : () => _setQuick(_remaining * Decimal.fromInt(p) * Decimal.parse('0.01')),
                  ),
                ActionChip(
                  avatar: const Icon(AppIcons.check, size: 16),
                  label: const Text('Весь остаток'),
                  onPressed: _submitting ? null : () => _amount.decimal = _remaining,
                ),
              ],
            ),
            if (amount != null && amount > Decimal.zero && amount <= _remaining)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: Text(
                  amount == _remaining
                      ? 'Выдача полностью закроет перевод'
                      : 'После выдачи останется ${Money(_remaining - amount, _cur).format(exact: true)}',
                  style: theme.textTheme.bodySmall?.copyWith(color: secondary),
                ),
              ),
            const SizedBox(height: AppSpacing.lg),
            PayoutAccountPicker(
              accounts: widget.payoutAccounts,
              expectedCurrency: _cur,
              selectedId: _accountId,
              balances: widget.balances,
              errorText: _accountError,
              onChanged: _submitting
                  ? null
                  : (id) => setState(() {
                        _accountId = id;
                        _accountError = null;
                      }),
            ),
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              controller: _note,
              enabled: !_submitting,
              maxLength: 300,
              maxLines: 2,
              minLines: 1,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Комментарий (необязательно)',
                hintText: 'Например: первая часть, наличными',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value, this.emphasis = false});

  final String label;
  final String value;
  final bool emphasis;

  @override
  Widget build(BuildContext context) {
    final secondary = FormKitStyle.secondaryText(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontSize: emphasis ? 13 : 12, color: emphasis ? null : secondary),
            ),
          ),
          Text(
            value,
            style: FormKitStyle.amount(
              context,
              fontSize: emphasis ? 15 : 13,
              fontWeight: emphasis ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────── Шаг «Причина» ─────────────────────────

class _ReasonStep extends StatefulWidget {
  const _ReasonStep({
    required this.explanation,
    required this.quickReasons,
    required this.primaryLabel,
  });

  final String explanation;
  final List<String> quickReasons;
  final String primaryLabel;

  @override
  State<_ReasonStep> createState() => _ReasonStepState();
}

class _ReasonStepState extends State<_ReasonStep> {
  final _formKey = GlobalKey<FormState>();
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  void _next() {
    if (!validateAppForm(_formKey)) return;
    Navigator.of(context).pop(_reason.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final warn = FormKitStyle.warning(context);
    return AppFormLayout(
      isDirty: _reason.text.trim().isNotEmpty,
      actionBar: FormActionBar(
        primaryLabel: widget.primaryLabel,
        secondaryLabel: 'Назад',
        destructive: true,
        onPrimary: _next,
      ),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: FormKitStyle.warningContainer(context),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(AppIcons.warning_amber, size: 20, color: warn),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(child: Text(widget.explanation, style: const TextStyle(fontSize: 13))),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            ReasonField(
              controller: _reason,
              autofocus: true,
              quickReasons: widget.quickReasons,
              onChanged: (_) => setState(() {}),
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _next(),
            ),
          ],
        ),
      ),
    );
  }
}

/// Округление double-суммы до точности валюты (half-up).
Decimal _roundToCurrency(double v, String currency) {
  if (!v.isFinite) return Decimal.zero;
  return Decimal.parse(v.toString()).round(scale: CurrencyCatalog.minorUnits(currency));
}

/// Округление вниз до точности валюты (остаток к выдаче: не больше
/// серверного остатка).
Decimal _floorToCurrency(double v, String currency) {
  if (!v.isFinite || v <= 0) return Decimal.zero;
  return _floorDecimal(Decimal.parse(v.toString()), CurrencyCatalog.minorUnits(currency));
}

Decimal _floorDecimal(Decimal v, int scale) => v.floor(scale: scale);
