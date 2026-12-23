import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/icons/app_icons.dart';
import 'package:ethnocount/core/utils/phone_country.dart';
import 'package:ethnocount/presentation/common/forms/form_kit_style.dart';
import 'package:ethnocount/presentation/common/forms/phone_normalizer.dart';

export 'package:ethnocount/presentation/common/forms/phone_normalizer.dart'
    show PhoneCountry, PhoneNormalization, PhoneNormalizer;

/// Поле телефона с выбором страны и нормализацией в E.164.
///
///  • страна по умолчанию — параметр [defaultCountry] (страна филиала,
///    см. `PhoneCountry.forCurrency(branch.baseCurrency)`);
///  • оператор вводит как привык: «90 123 45 67», «8 900 …», «0555 …»,
///    «+998 …» — при потере фокуса номер приводится к международному виду;
///  • длина проверяется по стране (`phone_numbers_parser`);
///  • `onChanged` отдаёт E.164 (`+998901234567`) или `null`, пока номер
///    неполный. Хранить в БД — E.164.
class PhoneField extends StatefulWidget {
  const PhoneField({
    super.key,
    this.controller,
    this.initialValue,
    this.defaultCountry = PhoneCountry.uz,
    this.countries = PhoneCountry.values,
    this.label = 'Телефон',
    this.hint,
    this.isRequired = false,
    this.onChanged,
    this.focusNode,
    this.autofocus = false,
    this.enabled = true,
    this.textInputAction = TextInputAction.next,
    this.onFieldSubmitted,
  });

  final TextEditingController? controller;

  /// Начальное значение (E.164 или как ввели раньше).
  final String? initialValue;
  final PhoneCountry defaultCountry;

  /// Страны в меню выбора.
  final List<PhoneCountry> countries;
  final String? label;
  final String? hint;
  final bool isRequired;

  /// E.164 или `null` (пусто/неполный номер).
  final ValueChanged<String?>? onChanged;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool enabled;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onFieldSubmitted;

  /// E.164 из произвольного текста поля.
  static String? e164Of(String text, {PhoneCountry defaultCountry = PhoneCountry.uz}) =>
      PhoneNormalizer.toE164(text, defaultCountry: defaultCountry);

  /// Проверка: текст ошибки по-русски или `null`.
  static String? validateText(
    String? text, {
    PhoneCountry defaultCountry = PhoneCountry.uz,
    bool isRequired = false,
  }) {
    if (text == null || text.trim().isEmpty) {
      return isRequired ? 'Введите номер телефона' : null;
    }
    final n = PhoneNormalizer.normalize(text, defaultCountry: defaultCountry);
    if (n.isValid) return null;
    final c = n.country ?? defaultCountry;
    return 'Номер для ${c.nameGenitive}: ${c.mask}';
  }

  @override
  State<PhoneField> createState() => _PhoneFieldState();
}

class _PhoneFieldState extends State<PhoneField> {
  TextEditingController? _ownController;
  FocusNode? _ownFocus;
  final _fieldKey = GlobalKey<FormFieldState<String>>();
  late PhoneCountry _country;
  String? _lastEmitted;

  TextEditingController get _controller => widget.controller ?? _ownController!;
  FocusNode get _focus => widget.focusNode ?? _ownFocus!;

  @override
  void initState() {
    super.initState();
    _country = widget.defaultCountry;
    if (widget.controller == null) {
      _ownController = TextEditingController(text: widget.initialValue ?? '');
    } else if (widget.controller!.text.isEmpty && widget.initialValue != null) {
      widget.controller!.text = widget.initialValue!;
    }
    if (widget.focusNode == null) _ownFocus = FocusNode();
    _focus.addListener(_onFocus);
    final n = _normalize(_controller.text);
    if (n.isValid) {
      // Свой контроллер форматируем сразу; чужой — при потере фокуса,
      // чтобы не дёргать слушателей владельца во время build.
      if (_ownController != null) _ownController!.text = n.formatted!;
      _country = n.country ?? _country;
    }
    _lastEmitted = n.e164;
  }

  @override
  void didUpdateWidget(covariant PhoneField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      (oldWidget.focusNode ?? _ownFocus)?.removeListener(_onFocus);
      if (widget.focusNode == null) {
        _ownFocus ??= FocusNode();
      } else {
        _ownFocus?.dispose();
        _ownFocus = null;
      }
      _focus.addListener(_onFocus);
    }
    if (oldWidget.controller != widget.controller && widget.controller == null) {
      _ownController ??= TextEditingController(text: oldWidget.controller?.text ?? '');
    }
    if (oldWidget.defaultCountry != widget.defaultCountry &&
        !_controller.text.trim().startsWith('+')) {
      _country = widget.defaultCountry;
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    _ownController?.dispose();
    _ownFocus?.dispose();
    super.dispose();
  }

  PhoneNormalization _normalize(String text) =>
      PhoneNormalizer.normalize(text, defaultCountry: _country);

  void _onFocus() {
    if (_focus.hasFocus) return;
    // Потеря фокуса: приводим к международной записи.
    final n = _normalize(_controller.text);
    if (n.isValid && n.formatted != _controller.text) {
      _controller.value = TextEditingValue(
        text: n.formatted!,
        selection: TextSelection.collapsed(offset: n.formatted!.length),
      );
      _fieldKey.currentState?.didChange(n.formatted);
    }
    if (n.country != null && n.country != _country) {
      setState(() => _country = n.country!);
    }
    _emit(n.e164);
  }

  void _onChanged(String text) {
    final n = _normalize(text);
    if (text.trim().startsWith('+') && n.country != null && n.country != _country) {
      setState(() => _country = n.country!);
    }
    _emit(n.e164);
  }

  void _emit(String? e164) {
    if (e164 == _lastEmitted) return;
    _lastEmitted = e164;
    widget.onChanged?.call(e164);
  }

  void _selectCountry(PhoneCountry c) {
    setState(() => _country = c);
    final text = _controller.text.trim();
    if (text.startsWith('+')) {
      // Номер уже международный другой страны — меняем только код.
      final n = PhoneNormalizer.normalize(text, defaultCountry: c);
      if (n.country != c) {
        _controller.clear();
        _fieldKey.currentState?.didChange('');
        _emit(null);
      }
    } else {
      _onChanged(_controller.text);
    }
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return TextFormField(
      key: _fieldKey,
      controller: _controller,
      focusNode: _focus,
      autofocus: widget.autofocus,
      enabled: widget.enabled,
      keyboardType: TextInputType.phone,
      textInputAction: widget.textInputAction,
      onFieldSubmitted: widget.onFieldSubmitted,
      autofillHints: const [AutofillHints.telephoneNumber],
      style: FormKitStyle.amount(context),
      autovalidateMode: AutovalidateMode.onUserInteraction,
      inputFormatters: <TextInputFormatter>[
        FilteringTextInputFormatter.allow(RegExp(r'[\d\s\-()+]')),
        LengthLimitingTextInputFormatter(24),
      ],
      decoration: InputDecoration(
        labelText: widget.label,
        hintText: widget.hint ?? _country.mask.substring(_country.dialCode.length + 2),
        helperText: null,
        errorMaxLines: 2,
        prefixIcon: _CountryButton(
          country: _country,
          countries: widget.countries,
          enabled: widget.enabled,
          onSelected: _selectCountry,
          textStyle: textTheme.labelLarge,
        ),
      ),
      onChanged: _onChanged,
      validator: (text) => PhoneField.validateText(
        text,
        defaultCountry: _country,
        isRequired: widget.isRequired,
      ),
    );
  }
}

class _CountryButton extends StatelessWidget {
  const _CountryButton({
    required this.country,
    required this.countries,
    required this.enabled,
    required this.onSelected,
    this.textStyle,
  });

  final PhoneCountry country;
  final List<PhoneCountry> countries;
  final bool enabled;
  final ValueChanged<PhoneCountry> onSelected;
  final TextStyle? textStyle;

  static CountryMatch? _match(PhoneCountry c) =>
      PhoneCountryDetector.detect('+${c == PhoneCountry.kz ? '77' : c.dialCode}');

  static Widget badge(PhoneCountry c, {double size = 22}) {
    final m = _match(c);
    if (m == null) return SizedBox(width: size, child: Text(c.iso));
    return CountryBadge(match: m, size: size);
  }

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<PhoneCountry>(
      enabled: enabled,
      tooltip: 'Страна номера',
      initialValue: country,
      onSelected: onSelected,
      itemBuilder: (context) => [
        for (final c in countries)
          PopupMenuItem<PhoneCountry>(
            value: c,
            child: Row(
              children: [
                badge(c),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: Text(c.name)),
                const SizedBox(width: AppSpacing.sm),
                Text('+${c.dialCode}', style: FormKitStyle.amount(context, fontSize: 13)),
              ],
            ),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.only(left: AppSpacing.md, right: AppSpacing.xs),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            badge(country),
            const SizedBox(width: AppSpacing.xs),
            Text('+${country.dialCode}', style: textStyle),
            const Icon(AppIcons.arrow_drop_down, size: AppSpacing.iconSm),
          ],
        ),
      ),
    );
  }
}
