import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/money/money.dart';
import 'package:ethnocount/presentation/common/forms/form_kit_style.dart';
import 'package:ethnocount/presentation/common/forms/money_input_formatter.dart';

/// Контроллер поля суммы: хранит текст в виде «1 234.56» и отдаёт [decimal].
class MoneyEditingController extends TextEditingController {
  MoneyEditingController({Decimal? value})
      : super(text: value == null ? '' : MoneyFormat.forInput(value));

  static final Decimal _noLimit = Decimal.parse('1e30');

  /// Введённое значение или `null`, если поле пустое или там не число.
  /// Ограничения поля (точность, максимум) здесь не проверяются —
  /// за это отвечает валидатор [MoneyField].
  Decimal? get decimal =>
      MoneyParser.tryParse(text, allowNegative: true, max: _noLimit);

  /// Подставить значение (форматируется с группировкой, курсор — в конец).
  set decimal(Decimal? value) {
    final t = value == null ? '' : MoneyFormat.forInput(value);
    this.value = TextEditingValue(
      text: t,
      selection: TextSelection.collapsed(offset: t.length),
    );
  }

  /// Для старого кода на `double` (блоки, RPC).
  double? get doubleValue => decimal?.toDouble();

  /// Значение как [Money] в валюте [currency].
  Money? money(String currency) {
    final d = decimal;
    return d == null ? null : Money(d, currency);
  }
}

/// Поле ввода суммы.
///
///  • валюта — суффиксом; точность — по валюте (`CurrencyCatalog`);
///  • цифровая клавиатура с десятичным разделителем, «,» и «.» равноправны;
///  • группировка разрядов на лету, курсор не прыгает ([MoneyInputFormatter]);
///  • цифры — JetBrains Mono с табличными цифрами;
///  • ошибки — у поля, по-русски ([validateText]);
///  • [available] — строка «Доступно: …» и кнопка «Макс.».
///
/// Значение: `onChanged(Decimal?)` или `MoneyEditingController.decimal`.
class MoneyField extends StatefulWidget {
  const MoneyField({
    super.key,
    required this.currency,
    this.controller,
    this.initialValue,
    this.label = 'Сумма',
    this.hint,
    this.helperText,
    this.available,
    this.max,
    this.maxErrorText,
    this.min,
    this.allowZero = false,
    this.allowNegative = false,
    this.isRequired = true,
    this.fractionDigits,
    this.onChanged,
    this.validator,
    this.errorText,
    this.focusNode,
    this.autofocus = false,
    this.enabled = true,
    this.textInputAction = TextInputAction.next,
    this.onFieldSubmitted,
    this.showCurrencySuffix = true,
    this.textAlign = TextAlign.end,
    this.fontSize = 16,
  });

  /// Код валюты (USD, UZS…). Задаёт точность и суффикс.
  final String currency;

  /// Рекомендуется [MoneyEditingController]; подойдёт и обычный.
  final TextEditingController? controller;

  /// Начальное значение, если [controller] не передан.
  final Decimal? initialValue;

  final String? label;
  final String? hint;
  final String? helperText;

  /// Доступный остаток: показывается под полем, кнопка «Макс.» подставляет
  /// его в поле. Если [max] не задан, он же служит верхней границей
  /// («Недостаточно средств: доступно …»).
  final Decimal? available;

  /// Верхняя граница (включительно).
  final Decimal? max;

  /// Текст ошибки при превышении [max] (по умолчанию «Не больше …»).
  final String? maxErrorText;

  /// Нижняя граница (включительно).
  final Decimal? min;

  final bool allowZero;
  final bool allowNegative;
  final bool isRequired;

  /// Точность вместо `CurrencyCatalog.minorUnits(currency)`.
  final int? fractionDigits;

  /// Значение после каждого изменения (`null` — пусто или не число).
  final ValueChanged<Decimal?>? onChanged;

  /// Дополнительная проверка поверх встроенных (вызывается для валидного
  /// числа).
  final String? Function(Decimal value)? validator;

  /// Внешняя ошибка (например, от сервера) — показывается у поля.
  final String? errorText;

  final FocusNode? focusNode;
  final bool autofocus;
  final bool enabled;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onFieldSubmitted;
  final bool showCurrencySuffix;
  final TextAlign textAlign;
  final double fontSize;

  /// Проверка текста поля суммы. Возвращает текст ошибки по-русски или `null`.
  static String? validateText(
    String? text, {
    required String currency,
    bool isRequired = true,
    bool allowZero = false,
    bool allowNegative = false,
    int? fractionDigits,
    Decimal? min,
    Decimal? max,
    Decimal? available,
    String? maxErrorText,
  }) {
    final cur = currency.toUpperCase();
    final digits = fractionDigits ?? CurrencyCatalog.minorUnits(cur);
    final r = MoneyParser.parse(
      text,
      allowNegative: allowNegative,
      maxFractionDigits: digits,
    );
    switch (r.error) {
      case MoneyParseError.empty:
        return isRequired ? 'Введите сумму' : null;
      case MoneyParseError.invalid:
        return 'Введите число, например 1 250.50';
      case MoneyParseError.negative:
        return 'Сумма не может быть отрицательной';
      case MoneyParseError.tooLarge:
        return 'Слишком большая сумма: не больше '
            '${MoneyFormat.number(MoneyParser.maxAmount, maxFractionDigits: 0)}';
      case MoneyParseError.tooPrecise:
        if (digits == 0) return 'Для $cur копейки не используются';
        return 'Не больше $digits ${_plural(digits, 'знака', 'знаков', 'знаков')} после точки';
      case null:
        break;
    }
    final v = r.value!;
    if (v == Decimal.zero && !allowZero) return 'Сумма должна быть больше нуля';
    if (min != null && v < min) {
      return 'Не меньше ${MoneyFormat.format(min, cur, exact: true)}';
    }
    final upper = max ?? available;
    if (upper != null && v > upper) {
      if (maxErrorText != null) return maxErrorText;
      if (max == null) {
        return 'Недостаточно средств: доступно ${MoneyFormat.format(upper, cur, exact: true)}';
      }
      return 'Не больше ${MoneyFormat.format(upper, cur, exact: true)}';
    }
    return null;
  }

  static String _plural(int n, String one, String few, String many) {
    final mod10 = n % 10;
    final mod100 = n % 100;
    if (mod10 == 1 && mod100 != 11) return one;
    if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) return few;
    return many;
  }

  @override
  State<MoneyField> createState() => _MoneyFieldState();
}

class _MoneyFieldState extends State<MoneyField> {
  TextEditingController? _ownController;
  FocusNode? _ownFocus;

  TextEditingController get _controller => widget.controller ?? _ownController!;
  FocusNode get _focus => widget.focusNode ?? _ownFocus!;

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) {
      _ownController = MoneyEditingController(value: widget.initialValue);
    }
    if (widget.focusNode == null) _ownFocus = FocusNode();
    _focus.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(covariant MoneyField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      if (widget.controller == null) {
        _ownController = MoneyEditingController(
          value: MoneyParser.tryParse(oldWidget.controller?.text, allowNegative: true),
        );
      } else {
        _ownController?.dispose();
        _ownController = null;
      }
    }
    if (oldWidget.focusNode != widget.focusNode) {
      (oldWidget.focusNode ?? _ownFocus)?.removeListener(_onFocusChange);
      if (widget.focusNode == null) {
        _ownFocus ??= FocusNode();
      } else {
        _ownFocus?.dispose();
        _ownFocus = null;
      }
      _focus.addListener(_onFocusChange);
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChange);
    _ownController?.dispose();
    _ownFocus?.dispose();
    super.dispose();
  }

  /// «0» при фокусе выделяется целиком — сразу печатаем поверх.
  void _onFocusChange() {
    if (!_focus.hasFocus) return;
    final v = MoneyParser.tryParse(_controller.text, allowNegative: true);
    if (v != null && v == Decimal.zero) {
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _controller.text.length,
      );
    }
  }

  int get _digits =>
      widget.fractionDigits ?? CurrencyCatalog.minorUnits(widget.currency);

  void _emit(String text) {
    widget.onChanged?.call(
      MoneyParser.tryParse(text, allowNegative: true, max: Decimal.parse('1e30')),
    );
  }

  void _fillMax() {
    final a = widget.available;
    if (a == null) return;
    final t = MoneyFormat.forInput(a);
    _controller.value = TextEditingValue(
      text: t,
      selection: TextSelection.collapsed(offset: t.length),
    );
    _emit(t);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final cur = widget.currency.toUpperCase();
    final style = FormKitStyle.amount(context, fontSize: widget.fontSize);
    final available = widget.available;

    String? helper = widget.helperText;
    if (available != null) {
      final a = 'Доступно: ${MoneyFormat.format(available, cur, exact: true)}';
      helper = helper == null ? a : '$a · $helper';
    }

    final suffix = <Widget>[
      if (available != null && widget.enabled)
        Padding(
          padding: const EdgeInsets.only(right: AppSpacing.xs),
          child: TextButton(
            onPressed: _fillMax,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 32),
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
              visualDensity: VisualDensity.compact,
            ),
            child: const Text('Макс.'),
          ),
        ),
      if (widget.showCurrencySuffix)
        Padding(
          padding: const EdgeInsets.only(right: AppSpacing.md),
          child: Text(
            cur,
            style: style.copyWith(
              color: FormKitStyle.secondaryText(context),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
    ];

    return TextFormField(
      controller: _controller,
      focusNode: _focus,
      autofocus: widget.autofocus,
      enabled: widget.enabled,
      style: style,
      textAlign: widget.textAlign,
      keyboardType: TextInputType.numberWithOptions(
        decimal: true,
        signed: widget.allowNegative,
      ),
      textInputAction: widget.textInputAction,
      onFieldSubmitted: widget.onFieldSubmitted,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      forceErrorText: widget.errorText,
      inputFormatters: <TextInputFormatter>[
        MoneyInputFormatter(
          maxFractionDigits: _digits == 0 ? null : _digits,
          allowNegative: widget.allowNegative,
        ),
      ],
      decoration: InputDecoration(
        labelText: widget.label,
        hintText: widget.hint ?? (_digits == 0 ? '0' : '0.${'0' * _digits}'),
        hintStyle: style.copyWith(color: cs.onSurface.withValues(alpha: 0.35)),
        helperText: helper,
        helperMaxLines: 2,
        errorMaxLines: 3,
        suffixIcon: suffix.isEmpty
            ? null
            : Row(mainAxisSize: MainAxisSize.min, children: suffix),
        suffixIconConstraints: const BoxConstraints(minHeight: 40),
      ),
      onChanged: _emit,
      validator: (text) {
        final err = MoneyField.validateText(
          text,
          currency: cur,
          isRequired: widget.isRequired,
          allowZero: widget.allowZero,
          allowNegative: widget.allowNegative,
          fractionDigits: widget.fractionDigits,
          min: widget.min,
          max: widget.max,
          available: widget.available,
          maxErrorText: widget.maxErrorText,
        );
        if (err != null) return err;
        final extra = widget.validator;
        if (extra == null) return null;
        final v = MoneyParser.tryParse(text, allowNegative: widget.allowNegative);
        return v == null ? null : extra(v);
      },
    );
  }
}
