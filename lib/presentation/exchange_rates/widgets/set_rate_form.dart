import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/icons/app_icons.dart';
import 'package:ethnocount/domain/entities/exchange_rate.dart';
import 'package:ethnocount/presentation/common/forms/form_kit.dart';
import 'package:ethnocount/presentation/common/forms/form_kit_style.dart';
import 'package:ethnocount/presentation/exchange_rates/bloc/exchange_rate_bloc.dart';
import 'package:ethnocount/presentation/exchange_rates/reference_rates.dart';

/// Сколько ждать ответа сервера при записи курса.
const Duration _kOpTimeout = Duration(seconds: 60);

/// Какие записи `exchange_rates` создаст форма для пары.
///
/// Сервер (`private.fx_rate`) берёт для направления x → y последнюю запись
/// x → y, а обратную — только если прямой нет. Поэтому:
/// * есть записи в обе стороны — пишем обе (иначе одна останется старой);
/// * есть только одна — обновляем её направление;
/// * записей нет — пишем «сильная → слабая» (1 USD = 12 780 UZS: множитель
///   без длинной дроби).
List<(String from, String to)> rateRecordsToWrite({
  required String a,
  required String b,
  required bool hasDirect,
  required bool hasInverse,
}) {
  if (hasDirect && hasInverse) return [(a, b), (b, a)];
  if (hasDirect) return [(a, b)];
  if (hasInverse) return [(b, a)];
  final (base, quote) = Rate.orientation(a, b);
  return [(base, quote)];
}

/// Установка курса (F15): пара через поиск, курс в нотации «1 USD = [ ] UZS»
/// с подсказкой текущего значения и отклонением, сводка «было → станет,
/// изменение %, обратный курс, какие записи появятся». Изменение больше 5%
/// требует галочки «Курс подтверждаю». Окно закрывается только по успеху.
Future<bool> showSetRateForm({
  required BuildContext context,
  List<String> currencies = const [],
  String? initialFrom,
  String? initialTo,
}) async {
  final bloc = context.read<ExchangeRateBloc>();
  final ok = await showAppForm<bool>(
    context: context,
    title: 'Установить курс',
    size: AppFormSize.small,
    builder: (_) => BlocProvider<ExchangeRateBloc>.value(
      value: bloc,
      child: SetRateForm(
        currencies: currencies,
        initialFrom: initialFrom,
        initialTo: initialTo,
      ),
    ),
  );
  return ok ?? false;
}

/// Тело формы установки курса (нужен `ExchangeRateBloc`).
class SetRateForm extends StatefulWidget {
  const SetRateForm({
    super.key,
    this.currencies = const [],
    this.initialFrom,
    this.initialTo,
  });

  final List<String> currencies;
  final String? initialFrom;
  final String? initialTo;

  @override
  State<SetRateForm> createState() => _SetRateFormState();
}

class _SetRateFormState extends State<SetRateForm> {
  final _formKey = GlobalKey<FormState>();
  final _rateCtrl = TextEditingController();
  final _rates = ReferenceRates();
  final _dateFmt = DateFormat('dd.MM.yyyy HH:mm');

  late String _a;
  late String _b;
  Rate? _rate;
  bool _confirmed = false;

  ExchangeRate? _direct;
  ExchangeRate? _inverse;
  bool _loading = false;
  String _prefilled = '';
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    final codes = _codes;
    _a = _pick(widget.initialFrom, codes, 'USD');
    _b = _pick(widget.initialTo, codes, 'UZS');
    if (_b == _a) _b = codes.firstWhere((c) => c != _a, orElse: () => _a);
    _loading = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadPair();
    });
  }

  @override
  void dispose() {
    _rateCtrl.dispose();
    super.dispose();
  }

  List<String> get _codes => CurrencyCatalog.sorted({
        ...CurrencyCatalog.codes,
        for (final c in widget.currencies)
          if (c.trim().isNotEmpty) c.trim().toUpperCase(),
      });

  static String _pick(String? v, List<String> codes, String fallback) {
    final up = v?.trim().toUpperCase();
    if (up != null && codes.contains(up)) return up;
    return codes.contains(fallback) ? fallback : codes.first;
  }

  /// Текущая котировка пары — так, как её видит сервер для A → B.
  ExchangeRate? get _current => _direct ?? _inverse;

  Rate? get _currentRate {
    final r = _current;
    if (r == null || r.rate <= 0) return null;
    try {
      return Rate.fromMultiplierDouble(from: r.fromCurrency, to: r.toCurrency, multiplier: r.rate);
    } on ArgumentError {
      return null;
    }
  }

  Future<void> _loadPair() async {
    final seq = ++_seq;
    final a = _a;
    final b = _b;
    setState(() {
      _loading = true;
      _direct = null;
      _inverse = null;
    });
    final both = await _rates.latestBoth(a, b);
    if (!mounted || seq != _seq) return;
    // RateField очищает поле при смене пары в post-frame — ждём конца кадра.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || seq != _seq) return;
    setState(() {
      _direct = both.direct;
      _inverse = both.inverse;
      _loading = false;
    });
    final cur = _currentRate;
    if (cur != null && _rateCtrl.text.trim().isEmpty) {
      final text = Rate.quoted(from: a, to: b, value: cur.valueIn(cur.base, cur.quote)).inputText;
      _prefilled = text;
      _rateCtrl.text = text;
    } else {
      _prefilled = _rateCtrl.text;
    }
  }

  void _setA(String v) {
    if (v == _a) return;
    setState(() {
      if (v == _b) _b = _a;
      _a = v;
    });
    _loadPair();
  }

  void _setB(String v) {
    if (v == _b) return;
    setState(() {
      if (v == _a) _a = _b;
      _b = v;
    });
    _loadPair();
  }

  void _swap() {
    setState(() {
      final t = _a;
      _a = _b;
      _b = t;
      final d = _direct;
      _direct = _inverse;
      _inverse = d;
    });
  }

  bool get _isDirty => _rateCtrl.text.trim() != _prefilled.trim();

  Decimal? get _change {
    final r = _rate;
    final cur = _currentRate;
    if (r == null || cur == null) return null;
    try {
      return r.deviationPercent(cur);
    } on ArgumentError {
      return null;
    }
  }

  List<(String, String)> get _records => rateRecordsToWrite(
        a: _a,
        b: _b,
        hasDirect: _direct != null,
        hasInverse: _inverse != null,
      );

  MoneyOpSummary _summary(Rate rate) {
    final cur = _currentRate;
    final change = _change;
    final records = _records;
    return MoneyOpSummary(
      lines: [
        MoneySummaryLine.text('Пара', '${rate.base} / ${rate.quote}'),
        MoneySummaryLine.text(
          'Было',
          cur == null ? 'курса нет' : cur.label,
          hint: _current == null ? null : 'с ${_dateFmt.format(_current!.effectiveAt.toLocal())}',
        ),
        MoneySummaryLine.text('Станет', rate.label, emphasis: true),
        if (change != null) MoneySummaryLine.text('Изменение', MoneyFormat.percent(change)),
        MoneySummaryLine.text('Обратный', rate.inverseLabel),
        MoneySummaryLine.text(
          records.length > 1 ? 'Записи' : 'Запись',
          [
            for (final (f, t) in records) '$f → $t: ${MoneyFormat.rate(rate.multiplier(f, t))}',
          ].join('\n'),
        ),
      ],
      warnings: [
        if (change != null && change.abs() > Rate.defaultDeviationThreshold)
          'Курс меняется на ${MoneyFormat.percent(change)} — проверьте, не перепутаны ли валюты',
      ],
      footnote: 'Новый курс сразу используется в покупках и перемещениях между счетами. '
          'Уже проведённые операции не пересчитываются.',
    );
  }

  Future<void> _submit() async {
    if (!validateAppForm(_formKey)) return;
    final rate = _rate;
    if (rate == null || rate.isIdentity) return;
    final bloc = context.read<ExchangeRateBloc>();
    final records = _records;

    final done = await confirmMoneyOp(
      context,
      title: 'Установить курс?',
      summary: _summary(rate),
      confirmLabel: 'Установить',
      onConfirm: () async {
        for (final (f, t) in records) {
          final completer = Completer<void>();
          bloc.add(ExchangeRateSetRequested(
            fromCurrency: f,
            toCurrency: t,
            rate: rate.multiplier(f, t).toDouble(),
            completer: completer,
          ));
          await completer.future.timeout(_kOpTimeout);
        }
      },
    );
    if (done && mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = FormKitStyle.secondaryText(context);
    final codes = _codes;
    final wide = AppFormScope.of(context) != AppFormPresentation.page;
    final cur = _currentRate;
    final change = _change;

    SearchSelect<String> select(String label, String value, ValueChanged<String> onPick) =>
        SearchSelect<String>(
          label: label,
          items: codes,
          value: value,
          itemLabel: (c) => c,
          itemSubtitle: (c) => CurrencyCatalog.name(c),
          recentKey: 'rates.pair',
          requiredMessage: 'Выберите валюту',
          onChanged: (c) {
            if (c != null) onPick(c);
          },
        );

    return AppFormLayout(
      isDirty: _isDirty,
      actionBar: FormActionBar(
        primaryLabel: 'Установить',
        primaryIcon: AppIcons.check,
        onPrimary: _loading ? null : _submit,
        disabledReason: _loading ? 'Загружаем текущий курс пары…' : null,
      ),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: select('Валюта', _a, _setA)),
                Padding(
                  padding: const EdgeInsets.all(AppSpacing.xs),
                  child: IconButton.filledTonal(
                    onPressed: _swap,
                    tooltip: 'Поменять местами',
                    icon: const Icon(AppIcons.swap_horiz, size: AppSpacing.iconMd),
                  ),
                ),
                Expanded(child: select('Валюта', _b, _setB)),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            RateField(
              from: _a,
              to: _b,
              controller: _rateCtrl,
              reference: cur,
              referenceLabel: 'текущий',
              autofocus: wide,
              onChanged: (r) => setState(() => _rate = r),
              onConfirmationChanged: (v) => setState(() => _confirmed = v),
              onFieldSubmitted: (_) => _submit(),
              textInputAction: TextInputAction.done,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              _loading
                  ? 'Загружаем текущий курс…'
                  : _current == null
                      ? 'Курса этой пары ещё нет — будет создан.'
                      : 'Текущий: ${cur?.label ?? '—'} · с ${_dateFmt.format(_current!.effectiveAt.toLocal())}',
              style: theme.textTheme.bodySmall?.copyWith(color: secondary),
            ),
            if (_rate != null && !_rate!.isIdentity && !_loading) ...[
              const SizedBox(height: AppSpacing.lg),
              MoneyOpSummary(
                title: 'Итог',
                lines: [
                  MoneySummaryLine.text('Станет', _rate!.label, emphasis: true),
                  if (change != null) MoneySummaryLine.text('Изменение', MoneyFormat.percent(change)),
                  MoneySummaryLine.text('Обратный', _rate!.inverseLabel),
                ],
                warnings: [
                  if (change != null && change.abs() > Rate.defaultDeviationThreshold && !_confirmed)
                    'Изменение больше ${Rate.defaultDeviationThreshold}% — отметьте «Курс подтверждаю»',
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
