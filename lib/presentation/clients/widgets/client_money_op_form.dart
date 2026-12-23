import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/icons/app_icons.dart';
import 'package:ethnocount/domain/entities/client.dart';
import 'package:ethnocount/presentation/clients/bloc/client_bloc.dart';
import 'package:ethnocount/presentation/common/forms/form_kit.dart';
import 'package:ethnocount/presentation/common/forms/form_kit_style.dart';

/// Сколько ждать ответа сервера на денежную операцию клиента. Дольше —
/// `TimeoutException`: окно подтверждения скажет «операция могла пройти,
/// проверьте журнал», и форма не закроется.
const Duration kClientOpTimeout = Duration(seconds: 60);

/// Баланс клиента из состояния блока: карточка (свежий после операции)
/// или общий список.
ClientBalance? clientBalanceOf(ClientBlocState state, String clientId) {
  if (state.selectedClient?.id == clientId && state.selectedBalance != null) {
    return state.selectedBalance;
  }
  return state.balancesByClientId[clientId];
}

/// Остаток кошелька [currency] как [Decimal] (0 — кошелька нет).
Decimal walletAmount(ClientBalance? balance, String currency) {
  final v = balance?.balancesByCurrency[currency.toUpperCase()];
  if (v == null || v.isNaN || v.isInfinite) return Decimal.zero;
  return Money.fromDouble(v, currency).amount;
}

/// Пополнение / списание кошелька клиента (F10) — одна форма для ПК и
/// телефона: сводка «было → станет», подтверждение, закрытие только после
/// ответа сервера. Возвращает `true`, если операция проведена.
Future<bool> showClientMoneyOpForm({
  required BuildContext context,
  required Client client,
  required bool isDeposit,
  String? initialCurrency,
}) async {
  // Блок живёт под маршрутом страницы, а форма открывается в корневом
  // навигаторе — пробрасываем его явно.
  final bloc = context.read<ClientBloc>();
  final ok = await showAppForm<bool>(
    context: context,
    title: 'Пополнение / списание',
    subtitle: client.name,
    size: AppFormSize.small,
    builder: (_) => BlocProvider<ClientBloc>.value(
      value: bloc,
      child: ClientMoneyOpForm(
        client: client,
        initialIsDeposit: isDeposit,
        initialCurrency: initialCurrency,
      ),
    ),
  );
  return ok ?? false;
}

/// Тело формы пополнения / списания (нужен `ClientBloc` выше по дереву).
class ClientMoneyOpForm extends StatefulWidget {
  const ClientMoneyOpForm({
    super.key,
    required this.client,
    this.initialIsDeposit = true,
    this.initialCurrency,
  });

  final Client client;
  final bool initialIsDeposit;
  final String? initialCurrency;

  @override
  State<ClientMoneyOpForm> createState() => _ClientMoneyOpFormState();
}

class _ClientMoneyOpFormState extends State<ClientMoneyOpForm> {
  final _formKey = GlobalKey<FormState>();
  final _amount = MoneyEditingController();
  final _purpose = TextEditingController();

  late bool _isDeposit;
  late String _currency;

  /// Выбрана «другая» валюта (не из кошельков клиента).
  bool _otherCurrency = false;

  @override
  void initState() {
    super.initState();
    _isDeposit = widget.initialIsDeposit;
    _currency = (widget.initialCurrency ?? widget.client.currency).trim().toUpperCase();
    final balance = clientBalanceOf(context.read<ClientBloc>().state, widget.client.id);
    _otherCurrency = _isDeposit && !_walletCurrencies(balance).contains(_currency);
    if (!_isDeposit) _ensureDebitCurrency(balance);
  }

  @override
  void dispose() {
    _amount.dispose();
    _purpose.dispose();
    super.dispose();
  }

  List<String> _walletCurrencies(ClientBalance? b) => CurrencyCatalog.sorted({
        ...widget.client.walletCurrencies,
        widget.client.currency,
        ...?b?.balancesByCurrency.keys,
      });

  List<String> _debitCurrencies(ClientBalance? b) => CurrencyCatalog.sorted([
        for (final c in b?.balancesByCurrency.keys ?? const <String>[])
          if (walletAmount(b, c) > Decimal.zero) c,
      ]);

  /// Для списания валюта должна быть с положительным остатком: иначе берём
  /// кошелёк с наибольшим остатком.
  void _ensureDebitCurrency(ClientBalance? balance) {
    final options = _debitCurrencies(balance);
    if (options.isEmpty || options.contains(_currency)) return;
    var best = options.first;
    for (final c in options) {
      if (walletAmount(balance, c) > walletAmount(balance, best)) best = c;
    }
    _currency = best;
  }

  void _setDeposit(bool value) {
    if (value == _isDeposit) return;
    final balance = clientBalanceOf(context.read<ClientBloc>().state, widget.client.id);
    setState(() {
      _isDeposit = value;
      if (_isDeposit) {
        _otherCurrency = !_walletCurrencies(balance).contains(_currency);
      } else {
        _otherCurrency = false;
        _ensureDebitCurrency(balance);
      }
    });
  }

  bool get _isDirty => _amount.text.trim().isNotEmpty || _purpose.text.trim().isNotEmpty;

  MoneyOpSummary _summary({
    required Money money,
    required Decimal before,
    required String purpose,
    String? title,
  }) {
    final after = _isDeposit ? before + money.amount : before - money.amount;
    return MoneyOpSummary(
      title: title,
      lines: [
        MoneySummaryLine.text('Клиент', widget.client.name),
        MoneySummaryLine.money(
          _isDeposit ? 'Зачислим на кошелёк' : 'Спишем с кошелька',
          money,
          emphasis: true,
        ),
        if (purpose.isNotEmpty) MoneySummaryLine.text('Назначение', purpose),
      ],
      balances: [
        BalanceChange(
          label: 'Кошелёк ${money.currency}',
          before: Money(before, money.currency),
          after: Money(after, money.currency),
        ),
      ],
      warnings: [
        if (after < Decimal.zero) 'Остаток кошелька станет отрицательным',
      ],
      footnote: 'Операция меняет только кошелёк клиента; остатки касс филиала не меняются.',
    );
  }

  Future<void> _submit() async {
    if (!validateAppForm(_formKey)) return;
    final amount = _amount.decimal;
    if (amount == null || amount <= Decimal.zero) return;

    final bloc = context.read<ClientBloc>();
    final clientId = widget.client.id;
    final isDeposit = _isDeposit;
    final currency = _currency;
    final purpose = _purpose.text.trim();
    final before = walletAmount(clientBalanceOf(bloc.state, clientId), currency);
    final money = Money(amount, currency);

    final done = await confirmMoneyOp(
      context,
      title: isDeposit ? 'Провести пополнение?' : 'Провести списание?',
      summary: _summary(money: money, before: before, purpose: purpose),
      confirmLabel: isDeposit ? 'Пополнить' : 'Списать',
      destructive: !isDeposit,
      onConfirm: () async {
        final completer = Completer<void>();
        final description = purpose.isEmpty ? null : purpose;
        bloc.add(isDeposit
            ? ClientDepositRequested(
                clientId: clientId,
                amount: amount.toDouble(),
                description: description,
                currency: currency,
                completer: completer,
              )
            : ClientDebitRequested(
                clientId: clientId,
                amount: amount.toDouble(),
                description: description,
                currency: currency,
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
    final state = context.watch<ClientBloc>().state;
    final balance = clientBalanceOf(state, widget.client.id);
    final current = walletAmount(balance, _currency);
    final chips = _isDeposit ? _walletCurrencies(balance) : _debitCurrencies(balance);
    final others = [
      for (final c in CurrencyCatalog.codes)
        if (!chips.contains(c)) c,
    ];
    final noFunds = !_isDeposit && chips.isEmpty;
    final value = _amount.decimal;
    final money = value == null || value <= Decimal.zero ? null : Money(value, _currency);
    final wide = AppFormScope.of(context) != AppFormPresentation.page;

    return AppFormLayout(
      isDirty: _isDirty,
      actionBar: FormActionBar(
        primaryLabel: _isDeposit ? 'Пополнить' : 'Списать',
        primaryIcon: _isDeposit ? AppIcons.arrow_downward : AppIcons.arrow_upward,
        onPrimary: noFunds ? null : _submit,
        disabledReason: noFunds ? 'На кошельках клиента нет средств для списания' : null,
      ),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(
                  value: true,
                  label: Text('Пополнить'),
                  icon: Icon(AppIcons.arrow_downward, size: AppSpacing.iconSm),
                ),
                ButtonSegment(
                  value: false,
                  label: Text('Списать'),
                  icon: Icon(AppIcons.arrow_upward, size: AppSpacing.iconSm),
                ),
              ],
              selected: {_isDeposit},
              showSelectedIcon: false,
              onSelectionChanged: (s) => _setDeposit(s.first),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text('Кошелёк', style: theme.textTheme.labelLarge?.copyWith(color: secondary)),
            const SizedBox(height: AppSpacing.xs),
            if (noFunds)
              Text(
                'Списывать нечего: на всех кошельках клиента ноль.',
                style: theme.textTheme.bodyMedium?.copyWith(color: secondary),
              )
            else
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                children: [
                  for (final c in chips)
                    ChoiceChip(
                      label: Text(
                        '$c · ${MoneyFormat.format(walletAmount(balance, c), c, withCode: false)}',
                        style: FormKitStyle.amount(context, fontSize: 13),
                      ),
                      selected: !_otherCurrency && _currency == c,
                      onSelected: (_) => setState(() {
                        _otherCurrency = false;
                        _currency = c;
                      }),
                    ),
                  if (_isDeposit && others.isNotEmpty)
                    ChoiceChip(
                      avatar: const Icon(AppIcons.add, size: AppSpacing.iconSm),
                      label: const Text('Другая'),
                      selected: _otherCurrency,
                      onSelected: (_) => setState(() {
                        _otherCurrency = true;
                        if (!others.contains(_currency)) _currency = others.first;
                      }),
                    ),
                ],
              ),
            if (_isDeposit && _otherCurrency) ...[
              const SizedBox(height: AppSpacing.md),
              SearchSelect<String>(
                label: 'Валюта нового кошелька',
                items: others,
                value: others.contains(_currency) ? _currency : null,
                itemLabel: (c) => c,
                itemSubtitle: (c) => CurrencyCatalog.name(c),
                requiredMessage: 'Выберите валюту',
                recentKey: 'client.wallet_currency',
                onChanged: (c) {
                  if (c != null) setState(() => _currency = c);
                },
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            MoneyField(
              controller: _amount,
              currency: _currency,
              autofocus: wide,
              enabled: !noFunds,
              available: _isDeposit ? null : current,
              helperText: _isDeposit
                  ? 'На кошельке: ${MoneyFormat.format(current, _currency, exact: true)}'
                  : null,
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              controller: _purpose,
              enabled: !noFunds,
              maxLength: 200,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              onChanged: (_) => setState(() {}),
              onFieldSubmitted: (_) => _submit(),
              decoration: const InputDecoration(
                labelText: 'Назначение',
                hintText: 'Необязательно: за что, от кого',
                prefixIcon: Icon(AppIcons.notes, size: AppSpacing.iconMd),
              ),
            ),
            if (money != null) ...[
              const SizedBox(height: AppSpacing.sm),
              MoneyOpSummary(
                title: 'Итог',
                lines: [
                  MoneySummaryLine.money(
                    _isDeposit ? 'Зачислим' : 'Спишем',
                    money,
                    emphasis: true,
                  ),
                ],
                balances: [
                  BalanceChange(
                    label: 'Кошелёк $_currency',
                    before: Money(current, _currency),
                    after: Money(
                      _isDeposit ? current + money.amount : current - money.amount,
                      _currency,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
