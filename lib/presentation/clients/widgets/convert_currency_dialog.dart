import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/icons/app_icons.dart';
import 'package:ethnocount/domain/entities/client.dart';
import 'package:ethnocount/presentation/clients/bloc/client_bloc.dart';
import 'package:ethnocount/presentation/clients/widgets/client_money_op_form.dart';
import 'package:ethnocount/presentation/common/forms/form_kit.dart';
import 'package:ethnocount/presentation/common/forms/form_kit_style.dart';
import 'package:ethnocount/presentation/exchange_rates/reference_rates.dart';

/// Конвертация между кошельками клиента (F11).
///
/// Курс вводится в единой нотации проекта «1 USD = [ ] UZS» (`RateField`)
/// независимо от направления операции — ввести «12 780» в сторону UZS → USD
/// больше нельзя «не туда». Курс предзаполняется из справочника, отклонение
/// больше 5% требует галочки «Курс подтверждаю». Перед проведением —
/// сводка «спишем / зачислим / кошельки после»; окно закрывается только
/// после ответа сервера.
Future<void> showConvertCurrencyDialog({
  required BuildContext context,
  required Client client,
  required ClientBalance? balance,
  required String initialFrom,
}) async {
  if (balance == null) return;
  // Блок живёт под маршрутом страницы, форма — в корневом навигаторе.
  final bloc = context.read<ClientBloc>();
  await showAppForm<bool>(
    context: context,
    title: 'Конвертация валюты',
    subtitle: client.name,
    size: AppFormSize.small,
    builder: (_) => BlocProvider<ClientBloc>.value(
      value: bloc,
      child: _ConvertCurrencyForm(
        client: client,
        balance: balance,
        initialFrom: initialFrom,
      ),
    ),
  );
}

class _ConvertCurrencyForm extends StatefulWidget {
  const _ConvertCurrencyForm({
    required this.client,
    required this.balance,
    required this.initialFrom,
  });

  final Client client;
  final ClientBalance balance;
  final String initialFrom;

  @override
  State<_ConvertCurrencyForm> createState() => _ConvertCurrencyFormState();
}

class _ConvertCurrencyFormState extends State<_ConvertCurrencyForm> {
  final _formKey = GlobalKey<FormState>();
  final _amount = MoneyEditingController();
  final _rateCtrl = TextEditingController();
  final _rates = ReferenceRates();

  late String _from;
  late String _to;
  Rate? _rate;
  bool _rateConfirmed = false;
  ReferenceRate? _ref;
  bool _refLoading = false;
  int _pairSeq = 0;

  @override
  void initState() {
    super.initState();
    final sources = _fromOptions(widget.balance);
    final initial = widget.initialFrom.trim().toUpperCase();
    _from = sources.contains(initial) || sources.isEmpty ? initial : sources.first;
    _to = _pickTo(_from);
    _refLoading = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadReference();
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    _rateCtrl.dispose();
    super.dispose();
  }

  ClientBalance _balance(ClientBlocState state) =>
      clientBalanceOf(state, widget.client.id) ?? widget.balance;

  /// Источники — кошельки с положительным остатком.
  List<String> _fromOptions(ClientBalance b) {
    final list = [
      for (final c in b.balancesByCurrency.keys)
        if (walletAmount(b, c) > Decimal.zero) c,
    ];
    return CurrencyCatalog.sorted(list.isEmpty ? widget.client.walletCurrencies : list);
  }

  /// Цели — кошельки клиента и все валюты справочника, кроме источника.
  List<String> _toOptions(String from) => [
        for (final c in CurrencyCatalog.sorted({
          ...widget.client.walletCurrencies,
          ...CurrencyCatalog.codes,
        }))
          if (c != from) c,
      ];

  String _pickTo(String from) {
    for (final c in widget.client.walletCurrencies) {
      final up = c.toUpperCase();
      if (up != from) return up;
    }
    final options = _toOptions(from);
    return options.isEmpty ? from : options.first;
  }

  /// Справочный курс пары и предзаполнение поля, если оно пустое.
  Future<void> _loadReference() async {
    final seq = ++_pairSeq;
    final from = _from;
    final to = _to;
    setState(() {
      _ref = null;
      _refLoading = true;
    });
    final ref = await _rates.lookup(from, to);
    if (!mounted || seq != _pairSeq) return;
    // RateField при смене пары очищает поле в post-frame — ждём конца кадра,
    // чтобы предзаполнение не стёрлось.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || seq != _pairSeq) return;
    setState(() {
      _ref = ref;
      _refLoading = false;
    });
    if (ref != null && _rateCtrl.text.trim().isEmpty) {
      try {
        final (base, quote) = Rate.orientation(from, to);
        final quoted = Rate.quoted(from: from, to: to, value: ref.rate.valueIn(base, quote));
        _rateCtrl.text = quoted.inputText;
      } on ArgumentError {
        // Справочник другой пары — оставляем поле пустым.
      }
    }
  }

  void _setFrom(String value) {
    if (value == _from) return;
    setState(() {
      _from = value;
      if (_to == _from) _to = _pickTo(_from);
      _amount.decimal = null;
    });
    _loadReference();
  }

  void _setTo(String value) {
    if (value == _to) return;
    setState(() => _to = value);
    _loadReference();
  }

  /// ⇄: котировка «1 сильная = X слабой» от направления не зависит, поэтому
  /// введённый курс остаётся верным; сумма была в старой валюте — очищаем.
  void _swap() {
    setState(() {
      final old = _from;
      _from = _to;
      _to = old;
      _amount.decimal = null;
    });
    _loadReference();
  }

  /// Сколько получит клиент — как на сервере: round(amount × rate, 2).
  Decimal? _toAmount(Decimal? amount) {
    final r = _rate;
    if (amount == null || r == null || amount <= Decimal.zero) return null;
    try {
      return (amount * r.multiplier(_from, _to)).round(scale: 2);
    } on ArgumentError {
      return null;
    }
  }

  Decimal? get _deviation {
    final r = _rate;
    final ref = _ref;
    if (r == null || ref == null) return null;
    try {
      return r.deviationPercent(ref.rate);
    } on ArgumentError {
      return null;
    }
  }

  bool get _isDirty => _amount.text.trim().isNotEmpty;

  MoneyOpSummary _summary({
    required Decimal amount,
    required Decimal received,
    required Rate rate,
    required ClientBalance balance,
  }) {
    final fromBefore = walletAmount(balance, _from);
    final toBefore = walletAmount(balance, _to);
    final dev = _deviation;
    final ref = _ref;
    final threshold = Rate.defaultDeviationThreshold;
    return MoneyOpSummary(
      lines: [
        MoneySummaryLine.text('Клиент', widget.client.name),
        MoneySummaryLine.money('Спишем', Money(amount, _from)),
        MoneySummaryLine.money('Зачислим', Money(received, _to), emphasis: true),
        MoneySummaryLine.text(
          'Курс',
          rate.label,
          hint: ref == null || dev == null
              ? 'В справочнике курса этой пары нет'
              : 'Справочник: ${ref.rate.label} (${MoneyFormat.percent(dev)})',
        ),
      ],
      balances: [
        BalanceChange(
          label: 'Кошелёк $_from',
          before: Money(fromBefore, _from),
          after: Money(fromBefore - amount, _from),
        ),
        BalanceChange(
          label: 'Кошелёк $_to',
          before: Money(toBefore, _to),
          after: Money(toBefore + received, _to),
        ),
      ],
      warnings: [
        if (dev != null && dev.abs() > threshold)
          'Курс отличается от справочника на ${MoneyFormat.percent(dev)} — подтверждён вручную',
      ],
    );
  }

  Future<void> _submit() async {
    if (!validateAppForm(_formKey)) return;
    final amount = _amount.decimal;
    final rate = _rate;
    final received = _toAmount(amount);
    if (amount == null || rate == null || received == null) return;

    final bloc = context.read<ClientBloc>();
    final clientId = widget.client.id;
    final from = _from;
    final to = _to;
    final multiplier = rate.multiplier(from, to).toDouble();

    final done = await confirmMoneyOp(
      context,
      title: 'Провести конвертацию?',
      summary: _summary(
        amount: amount,
        received: received,
        rate: rate,
        balance: _balance(bloc.state),
      ),
      confirmLabel: 'Конвертировать',
      onConfirm: () async {
        final completer = Completer<void>();
        bloc.add(ClientConvertRequested(
          clientId: clientId,
          fromCurrency: from,
          toCurrency: to,
          amount: amount.toDouble(),
          rate: multiplier,
          // Описание в журнале — в той же нотации, что видел оператор
          // (сервер иначе пишет сырой множитель вида 7.8e-05).
          description: 'Конвертация $from → $to · ${rate.label}',
          completer: completer,
        ));
        await completer.future.timeout(kClientOpTimeout);
      },
    );
    if (done && mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = FormKitStyle.secondaryText(context);
    final balance = _balance(context.watch<ClientBloc>().state);
    final fromOptions = _fromOptions(balance);
    final toOptions = _toOptions(_from);
    final fromBalance = walletAmount(balance, _from);
    final amount = _amount.decimal;
    final received = _toAmount(amount);
    final wide = AppFormScope.of(context) != AppFormPresentation.page;

    final fromSelect = SearchSelect<String>(
      label: 'Из кошелька',
      items: fromOptions,
      value: fromOptions.contains(_from) ? _from : null,
      itemLabel: (c) => c,
      itemSubtitle: (c) => MoneyFormat.format(walletAmount(balance, c), c),
      requiredMessage: 'Выберите кошелёк',
      onChanged: (c) {
        if (c != null) _setFrom(c);
      },
    );
    final toSelect = SearchSelect<String>(
      label: 'В кошелёк',
      items: toOptions,
      value: toOptions.contains(_to) ? _to : null,
      itemLabel: (c) => c,
      itemSubtitle: (c) {
        final v = walletAmount(balance, c);
        return v == Decimal.zero ? CurrencyCatalog.name(c) : MoneyFormat.format(v, c);
      },
      requiredMessage: 'Выберите валюту',
      recentKey: 'client.convert_to',
      onChanged: (c) {
        if (c != null) _setTo(c);
      },
    );
    final swapButton = IconButton.filledTonal(
      onPressed: _swap,
      tooltip: 'Поменять местами',
      icon: const Icon(AppIcons.swap_horiz, size: AppSpacing.iconMd),
    );

    return AppFormLayout(
      isDirty: _isDirty,
      actionBar: FormActionBar(
        primaryLabel: 'Конвертировать',
        primaryIcon: AppIcons.swap_horiz,
        onPrimary: fromOptions.isEmpty ? null : _submit,
        disabledReason: fromOptions.isEmpty ? 'На кошельках клиента нет средств' : null,
      ),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: fromSelect),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs, vertical: AppSpacing.xs),
                  child: swapButton,
                ),
                Expanded(child: toSelect),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            MoneyField(
              controller: _amount,
              currency: _from,
              label: 'Сумма к списанию',
              available: fromBalance,
              autofocus: wide,
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: AppSpacing.md),
            RateField(
              from: _from,
              to: _to,
              controller: _rateCtrl,
              reference: _ref?.rate,
              onChanged: (r) => setState(() => _rate = r),
              onConfirmationChanged: (v) => setState(() => _rateConfirmed = v),
              onFieldSubmitted: (_) => _submit(),
              textInputAction: TextInputAction.done,
            ),
            if (_refLoading)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  'Ищем курс в справочнике…',
                  style: theme.textTheme.bodySmall?.copyWith(color: secondary),
                ),
              )
            else if (_ref == null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  'В справочнике нет курса $_from/$_to — проверьте курс особенно внимательно.',
                  style: theme.textTheme.bodySmall?.copyWith(color: FormKitStyle.warning(context)),
                ),
              ),
            if (amount != null && received != null && _rate != null) ...[
              const SizedBox(height: AppSpacing.lg),
              MoneyOpSummary(
                title: 'Итог',
                lines: [
                  MoneySummaryLine.money('Спишем', Money(amount, _from)),
                  MoneySummaryLine.money('Зачислим', Money(received, _to), emphasis: true),
                  MoneySummaryLine.text('Курс', _rate!.label),
                ],
                balances: [
                  BalanceChange(
                    label: 'Кошелёк $_from',
                    before: Money(fromBalance, _from),
                    after: Money(fromBalance - amount, _from),
                  ),
                  BalanceChange(
                    label: 'Кошелёк $_to',
                    before: Money(walletAmount(balance, _to), _to),
                    after: Money(walletAmount(balance, _to) + received, _to),
                  ),
                ],
                warnings: [
                  if (_deviation != null &&
                      _deviation!.abs() > Rate.defaultDeviationThreshold &&
                      !_rateConfirmed)
                    'Курс отличается от справочника на ${MoneyFormat.percent(_deviation!)}',
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
