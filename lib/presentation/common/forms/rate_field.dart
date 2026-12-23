import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/icons/app_icons.dart';
import 'package:ethnocount/core/money/money.dart';
import 'package:ethnocount/presentation/common/forms/form_kit_style.dart';
import 'package:ethnocount/presentation/common/forms/money_input_formatter.dart';

/// Поле курса в единой нотации «1 сильная = X слабой» (`CurrencyTier`).
///
///  • подпись «1 USD = [ ] UZS» для любого направления операции;
///  • под полем — обратный курс и справочный с отклонением:
///    «≈ 1 UZS = 0.0000782 USD · справочник 12 790 (−0.1%)»;
///  • при отклонении больше порога (5%) — мягкое предупреждение и галочка
///    «Курс подтверждаю». Это advisory: курс не блокируется, достаточно
///    подтвердить (или выключить [requireConfirmation]);
///  • кнопка «Подставить из справочника».
///
/// На выходе — [Rate] (`onChanged`); множитель для направления операции:
/// `rate.multiplier(from, to)`.
class RateField extends StatefulWidget {
  const RateField({
    super.key,
    required this.from,
    required this.to,
    this.controller,
    this.initialRate,
    this.reference,
    this.referenceLabel = 'справочник',
    this.deviationThreshold,
    this.requireConfirmation = true,
    this.isRequired = true,
    this.onChanged,
    this.onConfirmationChanged,
    this.label = 'Курс',
    this.focusNode,
    this.autofocus = false,
    this.enabled = true,
    this.textInputAction = TextInputAction.next,
    this.onFieldSubmitted,
  });

  /// Валюта «откуда» (направление операции).
  final String from;

  /// Валюта «куда».
  final String to;

  /// Текст поля — котировка «сколько слабой за 1 сильную».
  final TextEditingController? controller;

  /// Начальный курс, например `Rate.fromMultiplier(...)` для формы правки.
  final Rate? initialRate;

  /// Справочный (рыночный) курс той же пары, в любую сторону.
  final Rate? reference;
  final String referenceLabel;

  /// Порог отклонения, % (по умолчанию 5).
  final Decimal? deviationThreshold;

  /// Требовать галочку «Курс подтверждаю» при отклонении сверх порога.
  final bool requireConfirmation;
  final bool isRequired;

  /// Введённый курс (`null` — пусто/не число/≤ 0).
  final ValueChanged<Rate?>? onChanged;

  /// Состояние галочки «Курс подтверждаю».
  final ValueChanged<bool>? onConfirmationChanged;

  final String? label;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool enabled;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onFieldSubmitted;

  /// Проверка текста курса; `confirmed` — состояние галочки.
  static String? validateText(
    String? text, {
    required String from,
    required String to,
    Rate? reference,
    Decimal? deviationThreshold,
    bool requireConfirmation = true,
    bool confirmed = false,
    bool isRequired = true,
  }) {
    final (base, quote) = Rate.orientation(from, to);
    if (base == quote) return null;
    if (text == null || text.trim().isEmpty) {
      return isRequired ? 'Укажите курс: 1 $base = … $quote' : null;
    }
    final r = MoneyParser.parse(text, maxFractionDigits: Rate.maxFractionDigits);
    if (r.error == MoneyParseError.tooPrecise) {
      return 'Не больше ${Rate.maxFractionDigits} знаков после точки';
    }
    if (!r.isOk) return 'Введите курс числом, например 12 780.5';
    if (r.value! <= Decimal.zero) return 'Укажите курс: 1 $base = … $quote';
    final rate = Rate.quoted(from: from, to: to, value: r.value!);
    if (reference != null &&
        requireConfirmation &&
        !confirmed &&
        _deviates(rate, reference, deviationThreshold)) {
      return 'Проверьте курс или отметьте «Курс подтверждаю»';
    }
    return null;
  }

  static bool _deviates(Rate rate, Rate reference, Decimal? threshold) {
    try {
      return rate.deviatesFrom(reference, thresholdPercent: threshold);
    } on ArgumentError {
      return false;
    }
  }

  @override
  State<RateField> createState() => _RateFieldState();
}

class _RateFieldState extends State<RateField> {
  TextEditingController? _own;
  final _fieldKey = GlobalKey<FormFieldState<String>>();
  bool _confirmed = false;
  String _lastText = '';

  TextEditingController get _controller => widget.controller ?? _own!;

  (String, String) get _pair => Rate.orientation(widget.from, widget.to);
  bool get _same => _pair.$1 == _pair.$2;

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) {
      _own = TextEditingController(text: _initialText());
    } else if (widget.controller!.text.isEmpty && widget.initialRate != null) {
      widget.controller!.text = _initialText();
    }
    _lastText = _controller.text;
    _controller.addListener(_onText);
  }

  String _initialText() {
    final r = widget.initialRate;
    if (r == null || r.isIdentity) return '';
    try {
      final v = r.valueIn(_pair.$1, _pair.$2);
      return Rate.quoted(from: widget.from, to: widget.to, value: v).inputText;
    } on ArgumentError {
      return '';
    }
  }

  @override
  void didUpdateWidget(covariant RateField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      (oldWidget.controller ?? _own)?.removeListener(_onText);
      if (widget.controller == null) {
        _own ??= TextEditingController(text: oldWidget.controller?.text ?? '');
      } else {
        _own?.dispose();
        _own = null;
      }
      _lastText = _controller.text;
      _controller.addListener(_onText);
    }
    final oldPair = Rate.orientation(oldWidget.from, oldWidget.to);
    if (oldPair != _pair) {
      // Другая пара — прежнее число не имеет смысла.
      _confirmed = false;
      final next = _initialText();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _controller.text = next;
        widget.onConfirmationChanged?.call(false);
      });
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onText);
    _own?.dispose();
    super.dispose();
  }

  Rate? get _rate => _same
      ? Rate.identity(widget.from)
      : Rate.tryParseQuoted(_controller.text, from: widget.from, to: widget.to);

  void _onText() {
    final text = _controller.text;
    if (text == _lastText) return; // сдвиг курсора/выделения — не правка
    _lastText = text;
    if (_confirmed) {
      _confirmed = false;
      widget.onConfirmationChanged?.call(false);
    }
    widget.onChanged?.call(_rate);
    if (mounted) setState(() {});
  }

  void _useReference() {
    final ref = widget.reference;
    if (ref == null) return;
    try {
      final v = ref.valueIn(_pair.$1, _pair.$2);
      final r = Rate.quoted(from: widget.from, to: widget.to, value: v);
      _controller.value = TextEditingValue(
        text: r.inputText,
        selection: TextSelection.collapsed(offset: r.inputText.length),
      );
      _fieldKey.currentState?.didChange(r.inputText);
    } on ArgumentError {
      // Справочник другой пары — игнорируем.
    }
  }

  void _setConfirmed(bool value) {
    setState(() => _confirmed = value);
    widget.onConfirmationChanged?.call(value);
    _fieldKey.currentState?.validate();
  }

  @override
  Widget build(BuildContext context) {
    final (base, quote) = _pair;
    final style = FormKitStyle.amount(context);
    final secondary = FormKitStyle.secondaryText(context);

    if (_same) {
      return TextFormField(
        initialValue: '1',
        enabled: false,
        style: style,
        decoration: InputDecoration(
          labelText: widget.label,
          helperText: 'Одна валюта — пересчёт не нужен',
        ),
      );
    }

    final rate = _rate;
    final ref = widget.reference;
    Decimal? deviation;
    if (rate != null && ref != null) {
      try {
        deviation = rate.deviationPercent(ref);
      } on ArgumentError {
        deviation = null;
      }
    }
    final threshold = widget.deviationThreshold ?? Rate.defaultDeviationThreshold;
    final warn = deviation != null && deviation.abs() > threshold;

    final hint = <String>[
      if (rate != null) '≈ ${rate.inverseLabel}',
      if (ref != null) _referenceText(ref, deviation),
    ].join(' · ');

    Decimal? refValue;
    if (ref != null) {
      try {
        refValue = ref.valueIn(base, quote);
      } on ArgumentError {
        refValue = null;
      }
    }
    final canUseReference = widget.enabled &&
        refValue != null &&
        (rate == null || rate.value != refValue);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextFormField(
          key: _fieldKey,
          controller: _controller,
          focusNode: widget.focusNode,
          autofocus: widget.autofocus,
          enabled: widget.enabled,
          style: style,
          textAlign: TextAlign.end,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textInputAction: widget.textInputAction,
          onFieldSubmitted: widget.onFieldSubmitted,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          inputFormatters: <TextInputFormatter>[
            MoneyInputFormatter(maxFractionDigits: Rate.maxFractionDigits),
          ],
          decoration: InputDecoration(
            labelText: widget.label,
            prefixText: '1 $base = ',
            prefixStyle: style.copyWith(color: secondary),
            suffixText: quote,
            suffixStyle: style.copyWith(color: secondary, fontWeight: FontWeight.w600),
            errorMaxLines: 2,
          ),
          validator: (text) => RateField.validateText(
            text,
            from: widget.from,
            to: widget.to,
            reference: widget.reference,
            deviationThreshold: widget.deviationThreshold,
            requireConfirmation: widget.requireConfirmation,
            confirmed: _confirmed,
            isRequired: widget.isRequired,
          ),
        ),
        // Подсказка отдельной строкой: остаётся видна и при ошибке поля.
        if (hint.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.xs, AppSpacing.md, 0),
            child: Text(
              hint,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: secondary),
            ),
          ),
        if (canUseReference)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: _useReference,
              icon: const Icon(AppIcons.history, size: AppSpacing.iconSm),
              label: Text(
                'Подставить из справочника: ${MoneyFormat.rate(refValue)}',
              ),
            ),
          ),
        if (warn && ref != null && refValue != null)
          _DeviationWarning(
            text: 'Курс отличается от справочного '
                '(${MoneyFormat.rate(refValue)}) на '
                '${MoneyFormat.number(deviation.abs(), maxFractionDigits: 1)}%. '
                'Проверьте или подтвердите.',
            confirmed: _confirmed,
            onConfirmed: widget.enabled ? _setConfirmed : null,
          ),
      ],
    );
  }

  String _referenceText(Rate ref, Decimal? deviation) {
    final (base, quote) = _pair;
    try {
      final v = ref.valueIn(base, quote);
      final d = deviation == null ? '' : ' (${MoneyFormat.percent(deviation)})';
      return '${widget.referenceLabel} ${MoneyFormat.rate(v)}$d';
    } on ArgumentError {
      return '';
    }
  }
}

class _DeviationWarning extends StatelessWidget {
  const _DeviationWarning({
    required this.text,
    required this.confirmed,
    required this.onConfirmed,
  });

  final String text;
  final bool confirmed;
  final ValueChanged<bool>? onConfirmed;

  @override
  Widget build(BuildContext context) {
    final warn = FormKitStyle.warning(context);
    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.sm),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.sm,
        AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: FormKitStyle.warningContainer(context),
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        border: Border.all(color: warn.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(AppIcons.warning_amber, size: AppSpacing.iconSm, color: warn),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(text, style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurface,
                    )),
              ),
            ],
          ),
          CheckboxListTile(
            value: confirmed,
            onChanged: onConfirmed == null ? null : (v) => onConfirmed!(v ?? false),
            title: const Text('Курс подтверждаю'),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            dense: true,
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}
