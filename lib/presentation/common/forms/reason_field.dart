import 'package:flutter/material.dart';

import 'package:ethnocount/core/constants/app_spacing.dart';

/// Обязательная причина для отмены, отката, правки, корректировки.
/// Текст попадает в журнал аудита, поэтому «пустышки» не принимаются.
class ReasonField extends StatefulWidget {
  const ReasonField({
    super.key,
    this.controller,
    this.initialValue,
    this.label = 'Причина',
    this.hint,
    this.minLength = 3,
    this.maxLength = 500,
    this.isRequired = true,
    this.quickReasons = const <String>[],
    this.onChanged,
    this.focusNode,
    this.autofocus = false,
    this.enabled = true,
    this.textInputAction,
    this.onFieldSubmitted,
  });

  final TextEditingController? controller;
  final String? initialValue;
  final String? label;
  final String? hint;

  /// Минимальная длина без пробелов по краям.
  final int minLength;
  final int maxLength;
  final bool isRequired;

  /// Чипы-шаблоны («Ошибка в сумме», «Клиент отказался»…). Нажатие
  /// подставляет текст в поле.
  final List<String> quickReasons;
  final ValueChanged<String>? onChanged;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool enabled;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onFieldSubmitted;

  /// Проверка причины: текст ошибки по-русски или `null`.
  static String? validateText(
    String? text, {
    int minLength = 3,
    bool isRequired = true,
  }) {
    final t = (text ?? '').trim();
    if (t.isEmpty) {
      return isRequired ? 'Укажите причину — она попадёт в журнал' : null;
    }
    if (t.length < minLength) {
      return 'Укажите причину (минимум $minLength '
          '${_symbols(minLength)}) — она попадёт в журнал';
    }
    return null;
  }

  static String _symbols(int n) {
    final mod10 = n % 10;
    final mod100 = n % 100;
    if (mod10 == 1 && mod100 != 11) return 'символ';
    if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) return 'символа';
    return 'символов';
  }

  @override
  State<ReasonField> createState() => _ReasonFieldState();
}

class _ReasonFieldState extends State<ReasonField> {
  TextEditingController? _own;
  final _fieldKey = GlobalKey<FormFieldState<String>>();

  TextEditingController get _controller => widget.controller ?? _own!;

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) {
      _own = TextEditingController(text: widget.initialValue ?? '');
    }
  }

  @override
  void didUpdateWidget(covariant ReasonField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller && widget.controller == null) {
      _own ??= TextEditingController(text: oldWidget.controller?.text ?? '');
    }
  }

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  void _applyQuick(String reason) {
    _controller.value = TextEditingValue(
      text: reason,
      selection: TextSelection.collapsed(offset: reason.length),
    );
    _fieldKey.currentState?.didChange(reason);
    widget.onChanged?.call(reason);
  }

  @override
  Widget build(BuildContext context) {
    final field = TextFormField(
      key: _fieldKey,
      controller: _controller,
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      enabled: widget.enabled,
      minLines: 2,
      maxLines: 4,
      maxLength: widget.maxLength,
      textCapitalization: TextCapitalization.sentences,
      textInputAction: widget.textInputAction,
      onFieldSubmitted: widget.onFieldSubmitted,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      decoration: InputDecoration(
        labelText: widget.label,
        hintText: widget.hint ?? 'Коротко: что произошло и почему',
        alignLabelWithHint: true,
        errorMaxLines: 2,
      ),
      onChanged: widget.onChanged,
      validator: (text) => ReasonField.validateText(
        text,
        minLength: widget.minLength,
        isRequired: widget.isRequired,
      ),
    );
    if (widget.quickReasons.isEmpty) return field;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            for (final r in widget.quickReasons)
              ActionChip(
                label: Text(r),
                onPressed: widget.enabled ? () => _applyQuick(r) : null,
                visualDensity: VisualDensity.compact,
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        field,
      ],
    );
  }
}
