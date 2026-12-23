import 'package:flutter/material.dart';

import 'package:ethnocount/core/constants/app_colors.dart';
import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/icons/app_icons.dart';
import 'package:ethnocount/presentation/common/forms/form_kit.dart';

/// Подтверждение учётно значимого действия с обязательной причиной (F6):
/// удаление, отклонение заявки, корректировка баланса, смена кода филиала.
///
/// Возвращает введённую причину (без пробелов по краям) или `null`, если
/// пользователь передумал.
///
/// Если задан [onConfirm], окно не закрывается, пока действие не выполнено:
/// идёт индикатор, ошибка показывается [FormErrorBanner] внутри окна
/// (человеческим текстом, без имён RPC), и можно повторить. Тогда
/// результат не `null` только при успехе.
///
/// Клавиши: Ctrl/⌘+Enter — подтвердить, Esc — отмена.
Future<String?> showReasonConfirmDialog(
  BuildContext context, {
  required String title,
  String? message,
  List<String> consequences = const <String>[],
  Widget? extra,
  String confirmLabel = 'Подтвердить',
  IconData? confirmIcon,
  bool destructive = false,
  IconData? icon,
  String reasonLabel = 'Причина',
  String? reasonHint,
  int minLength = 3,
  List<String> quickReasons = const <String>[],
  Future<void> Function(String reason)? onConfirm,
  String? errorTitle,
}) {
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ReasonConfirmDialog(
      title: title,
      message: message,
      consequences: consequences,
      extra: extra,
      confirmLabel: confirmLabel,
      confirmIcon: confirmIcon,
      destructive: destructive,
      icon: icon,
      reasonLabel: reasonLabel,
      reasonHint: reasonHint,
      minLength: minLength,
      quickReasons: quickReasons,
      onConfirm: onConfirm,
      errorTitle: errorTitle,
    ),
  );
}

/// Окно подтверждения с обязательной причиной. Обычно вызывается через
/// [showReasonConfirmDialog].
class ReasonConfirmDialog extends StatefulWidget {
  const ReasonConfirmDialog({
    super.key,
    required this.title,
    this.message,
    this.consequences = const <String>[],
    this.extra,
    this.confirmLabel = 'Подтвердить',
    this.confirmIcon,
    this.destructive = false,
    this.icon,
    this.reasonLabel = 'Причина',
    this.reasonHint,
    this.minLength = 3,
    this.quickReasons = const <String>[],
    this.onConfirm,
    this.errorTitle,
  });

  final String title;

  /// Главная строка: что именно будет сделано.
  final String? message;

  /// «Что произойдёт» — список последствий.
  final List<String> consequences;

  /// Дополнительный блок над причиной (сводка, предупреждение).
  final Widget? extra;
  final String confirmLabel;
  final IconData? confirmIcon;

  /// Красная кнопка подтверждения.
  final bool destructive;
  final IconData? icon;
  final String reasonLabel;
  final String? reasonHint;
  final int minLength;
  final List<String> quickReasons;
  final Future<void> Function(String reason)? onConfirm;

  /// Заголовок плашки ошибки («Перевод не удалён»).
  final String? errorTitle;

  @override
  State<ReasonConfirmDialog> createState() => _ReasonConfirmDialogState();
}

class _ReasonConfirmDialogState extends State<ReasonConfirmDialog> {
  final _formKey = GlobalKey<FormState>();
  final _reason = TextEditingController();
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_busy) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final reason = _reason.text.trim();
    final action = widget.onConfirm;
    if (action == null) {
      Navigator.of(context).pop(reason);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action(reason);
      if (!mounted) return;
      Navigator.of(context).pop(reason);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e;
      });
    }
  }

  void _cancel() {
    if (_busy) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final accent = widget.destructive ? AppColors.error : cs.primary;
    return FormShortcuts(
      onSubmit: _confirm,
      onCancel: _cancel,
      autofocus: false,
      child: AlertDialog(
        title: Row(
          children: [
            Icon(
              widget.icon ??
                  (widget.destructive
                      ? AppIcons.warning_amber
                      : AppIcons.edit_note),
              color: accent,
              size: 22,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: Text(widget.title)),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460, minWidth: 280),
          child: SingleChildScrollView(
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.message != null)
                    Text(
                      widget.message!,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  if (widget.consequences.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      'Что произойдёт:',
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    for (final c in widget.consequences)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Text(
                          '•  $c',
                          style: const TextStyle(fontSize: 12.5, height: 1.35),
                        ),
                      ),
                  ],
                  if (widget.extra != null) ...[
                    const SizedBox(height: AppSpacing.sm),
                    widget.extra!,
                  ],
                  const SizedBox(height: AppSpacing.md),
                  ReasonField(
                    controller: _reason,
                    label: '${widget.reasonLabel} *',
                    hint: widget.reasonHint,
                    minLength: widget.minLength,
                    quickReasons: widget.quickReasons,
                    autofocus: true,
                    enabled: !_busy,
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: AppSpacing.sm),
                    FormErrorBanner(
                      error: _error,
                      title: widget.errorTitle,
                      onRetry: _confirm,
                      onDismiss: () => setState(() => _error = null),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : _cancel,
            child: const Text('Отмена'),
          ),
          FilledButton.icon(
            style: widget.destructive
                ? FilledButton.styleFrom(backgroundColor: AppColors.error)
                : null,
            onPressed: _busy ? null : _confirm,
            icon: _busy
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    widget.confirmIcon ??
                        (widget.destructive ? AppIcons.delete : AppIcons.check),
                    size: 18,
                  ),
            label: Text(widget.confirmLabel),
          ),
        ],
      ),
    );
  }
}
