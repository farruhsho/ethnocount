import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:ethnocount/core/constants/app_colors.dart';
import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/presentation/common/forms/form_kit_style.dart';
import 'package:ethnocount/presentation/common/forms/form_shortcuts.dart';

/// Панель действий формы, прилипающая к низу (над клавиатурой).
///
///  • первичное действие — справа, со спиннером на время отправки;
///  • вторичное («Отмена») — слева от него; по умолчанию закрывает форму
///    через `Navigator.maybePop` (с вопросом о несохранённых изменениях);
///  • Ctrl/Cmd+Enter — первичное действие, Esc — отмена: работает внутри
///    `AppFormLayout` / `showAppForm` / `FormShortcuts`;
///  • [disabledReason] объясняет, почему кнопка неактивна;
///  • на телефоне кнопки во всю ширину, высота 52.
class FormActionBar extends StatefulWidget {
  const FormActionBar({
    super.key,
    required this.primaryLabel,
    required this.onPrimary,
    this.secondaryLabel = 'Отмена',
    this.onSecondary,
    this.showSecondary = true,
    this.loading = false,
    this.destructive = false,
    this.primaryIcon,
    this.disabledReason,
    this.status,
    this.showShortcutHints = true,
  });

  /// «Провести», «Сохранить», «Отправить на согласование»…
  final String primaryLabel;

  /// `null` — кнопка неактивна (см. [disabledReason]).
  final VoidCallback? onPrimary;
  final String secondaryLabel;

  /// По умолчанию — `Navigator.maybePop`.
  final VoidCallback? onSecondary;
  final bool showSecondary;

  /// Идёт отправка: спиннер, кнопки и шорткаты заблокированы.
  final bool loading;

  /// Красная первичная кнопка (удаление, откат).
  final bool destructive;
  final IconData? primaryIcon;

  /// Почему нельзя провести (показывается рядом и в подсказке).
  final String? disabledReason;

  /// Левая часть панели: итог, «Черновик сохранён 12:04» и т.п.
  final Widget? status;
  final bool showShortcutHints;

  static bool get _isApple =>
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.iOS;

  /// «Ctrl+Enter» или «⌘+Enter».
  static String get submitShortcutLabel => _isApple ? '⌘+Enter' : 'Ctrl+Enter';

  @override
  State<FormActionBar> createState() => _FormActionBarState();
}

class _FormActionBarState extends State<FormActionBar> {
  FormShortcutsState? _scope;

  VoidCallback? get _primary =>
      widget.loading ? null : widget.onPrimary;

  void _cancel() {
    if (widget.loading) return;
    final cb = widget.onSecondary;
    if (cb != null) {
      cb();
    } else {
      Navigator.maybePop(context);
    }
  }

  void _register() {
    _scope?.register(
      this,
      submit: _primary,
      cancel: widget.loading ? () {} : _cancel,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = FormShortcuts.maybeOf(context);
    if (!identical(scope, _scope)) {
      _scope?.unregister(this);
      _scope = scope;
    }
    _register();
  }

  @override
  void didUpdateWidget(covariant FormActionBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _register();
  }

  @override
  void dispose() {
    _scope?.unregister(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final wide = MediaQuery.sizeOf(context).width >= FormKitStyle.dialogBreakpoint;
    final secondaryColor = FormKitStyle.secondaryText(context);
    final reason = widget.onPrimary == null && !widget.loading ? widget.disabledReason : null;

    Widget? statusLine = widget.status;
    if (statusLine == null && reason != null) {
      statusLine = Text(
        reason,
        style: theme.textTheme.bodySmall?.copyWith(color: secondaryColor),
      );
    } else if (statusLine == null && wide && widget.showShortcutHints && _primary != null) {
      statusLine = Text(
        '${FormActionBar.submitShortcutLabel} — ${widget.primaryLabel.toLowerCase()} · Esc — ${widget.secondaryLabel.toLowerCase()}',
        style: theme.textTheme.labelSmall?.copyWith(color: secondaryColor),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }

    final primaryStyle = ElevatedButton.styleFrom(
      minimumSize: Size(wide ? 140 : 0, wide ? 44 : 52),
      backgroundColor: widget.destructive ? AppColors.error : null,
      foregroundColor: widget.destructive ? Colors.white : null,
    );
    Widget primary = ElevatedButton(
      onPressed: _primary,
      style: primaryStyle,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (widget.loading) ...[
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: AppSpacing.sm),
          ] else if (widget.primaryIcon != null) ...[
            Icon(widget.primaryIcon, size: AppSpacing.iconMd),
            const SizedBox(width: AppSpacing.sm),
          ],
          Flexible(
            child: Text(
              widget.primaryLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
    final tooltip = reason ??
        (wide && widget.showShortcutHints ? FormActionBar.submitShortcutLabel : null);
    if (tooltip != null) primary = Tooltip(message: tooltip, child: primary);

    Widget? secondary;
    if (widget.showSecondary) {
      secondary = OutlinedButton(
        onPressed: widget.loading ? null : _cancel,
        style: OutlinedButton.styleFrom(minimumSize: Size(wide ? 100 : 0, wide ? 44 : 52)),
        child: Text(widget.secondaryLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
      );
      if (wide && widget.showShortcutHints) {
        secondary = Tooltip(message: 'Esc', child: secondary);
      }
    }

    final Widget content;
    if (wide) {
      content = Row(
        children: [
          Expanded(child: statusLine ?? const SizedBox.shrink()),
          const SizedBox(width: AppSpacing.md),
          if (secondary != null) ...[secondary, const SizedBox(width: AppSpacing.md)],
          primary,
        ],
      );
    } else {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (statusLine != null) ...[
            statusLine,
            const SizedBox(height: AppSpacing.sm),
          ],
          Row(
            children: [
              if (secondary != null) ...[
                Expanded(child: secondary),
                const SizedBox(width: AppSpacing.md),
              ],
              Expanded(flex: 2, child: primary),
            ],
          ),
        ],
      );
    }

    return Material(
      color: theme.colorScheme.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: FormKitStyle.border(context))),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.md,
            ),
            child: content,
          ),
        ),
      ),
    );
  }
}
