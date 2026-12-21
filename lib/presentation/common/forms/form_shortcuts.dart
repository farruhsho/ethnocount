import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Клавиатура формы: Ctrl/Cmd+Enter — провести, Esc — отмена.
///
/// Оборачивает форму (это уже делают `AppFormLayout` и `showAppForm`).
/// Обработчики берутся из [onSubmit]/[onCancel] или из вложенного
/// `FormActionBar`, который регистрирует свои кнопки сам. Если отмены нет —
/// Esc делает `Navigator.maybePop` (с учётом `PopScope` «несохранённые
/// изменения»).
class FormShortcuts extends StatefulWidget {
  const FormShortcuts({
    super.key,
    required this.child,
    this.onSubmit,
    this.onCancel,
    this.autofocus = true,
  });

  final Widget child;
  final VoidCallback? onSubmit;
  final VoidCallback? onCancel;

  /// Забрать фокус внутрь формы после первого кадра, если ни одно поле
  /// не получило его через `autofocus` (иначе шорткаты не услышат клавиши).
  final bool autofocus;

  /// Ближайший обработчик шорткатов формы.
  static FormShortcutsState? maybeOf(BuildContext context) =>
      context.findAncestorStateOfType<FormShortcutsState>();

  @override
  State<FormShortcuts> createState() => FormShortcutsState();
}

class FormShortcutsState extends State<FormShortcuts> {
  final FocusNode _node = FocusNode(debugLabel: 'FormShortcuts', skipTraversal: true);
  Object? _owner;
  VoidCallback? _submit;
  VoidCallback? _cancel;

  /// Регистрирует кнопки панели действий. [submit] = `null` — провести
  /// сейчас нельзя (кнопка неактивна или идёт отправка).
  void register(Object owner, {VoidCallback? submit, VoidCallback? cancel}) {
    _owner = owner;
    _submit = submit;
    _cancel = cancel;
  }

  void unregister(Object owner) {
    if (!identical(_owner, owner)) return;
    _owner = null;
    _submit = null;
    _cancel = null;
  }

  @override
  void initState() {
    super.initState();
    if (widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_node.hasFocus) _node.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  /// Ctrl+Enter.
  void submit() {
    final cb = widget.onSubmit ?? _submit;
    cb?.call();
  }

  /// Esc.
  void cancel() {
    final cb = widget.onCancel ?? _cancel;
    if (cb != null) {
      cb();
    } else {
      Navigator.maybePop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.enter, control: true): submit,
        const SingleActivator(LogicalKeyboardKey.numpadEnter, control: true): submit,
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): submit,
        const SingleActivator(LogicalKeyboardKey.numpadEnter, meta: true): submit,
        const SingleActivator(LogicalKeyboardKey.escape): cancel,
      },
      child: Focus(focusNode: _node, child: widget.child),
    );
  }
}
