import 'package:flutter/material.dart';

import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/icons/app_icons.dart';
import 'package:ethnocount/core/money/money.dart';
import 'package:ethnocount/presentation/common/forms/form_action_bar.dart';
import 'package:ethnocount/presentation/common/forms/form_error.dart';
import 'package:ethnocount/presentation/common/forms/form_kit_style.dart';
import 'package:ethnocount/presentation/common/forms/form_shortcuts.dart';

/// Строка сводки: подпись + сумма (или текст).
class MoneySummaryLine {
  /// Денежная строка: сумма показывается полностью (`exact`), без
  /// округления до целых.
  const MoneySummaryLine.money(
    this.label,
    Money this.money, {
    this.emphasis = false,
    this.signed = false,
    this.hint,
  }) : text = null;

  /// Текстовая строка: маршрут, счёт, курс «1 USD = 12 780 UZS».
  const MoneySummaryLine.text(
    this.label,
    String this.text, {
    this.emphasis = false,
    this.hint,
  })  : money = null,
        signed = false;

  final String label;
  final Money? money;
  final String? text;

  /// Итоговая строка (крупнее и жирнее).
  final bool emphasis;

  /// Показывать знак +/− и цвет (для сальдо).
  final bool signed;

  /// Мелкая подпись под строкой.
  final String? hint;
}

/// «Было → стало» по счёту, кошельку или сальдо.
class BalanceChange {
  BalanceChange({
    required this.label,
    required this.before,
    required this.after,
  }) : assert(before.currency == after.currency, 'Валюты «было» и «стало» должны совпадать');

  final String label;
  final Money before;
  final Money after;

  Money get delta => after - before;
}

/// Универсальная сводка денежной операции: строки сумм, «было → стало»,
/// предупреждения и фраза о последствиях. Суммы — с полной точностью
/// валюты; сальдо — со знаком и цветом, без инверсии.
///
/// Используется и как правая панель «Итог» формы, и как тело
/// [confirmMoneyOp].
class MoneyOpSummary extends StatelessWidget {
  const MoneyOpSummary({
    super.key,
    this.title,
    this.lines = const <MoneySummaryLine>[],
    this.balances = const <BalanceChange>[],
    this.warnings = const <String>[],
    this.footnote,
  });

  final String? title;
  final List<MoneySummaryLine> lines;
  final List<BalanceChange> balances;

  /// Мягкие предупреждения (AML, курс, уход в минус) — не блокируют.
  final List<String> warnings;

  /// Например: «Отменить операцию можно только через согласование».
  final String? footnote;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = FormKitStyle.secondaryText(context);
    final children = <Widget>[];

    if (title != null) {
      children.add(Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
        child: Text(title!, style: theme.textTheme.titleMedium),
      ));
    }

    for (final line in lines) {
      children.add(_LineRow(line: line));
    }

    if (balances.isNotEmpty) {
      if (lines.isNotEmpty) children.add(Divider(height: AppSpacing.xl, color: FormKitStyle.border(context)));
      children.add(Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.xs),
        child: Text('Было → станет', style: theme.textTheme.labelMedium?.copyWith(color: secondary)),
      ));
      for (final b in balances) {
        children.add(_BalanceRow(change: b));
      }
    }

    for (final w in warnings) {
      children.add(_Warning(text: w));
    }

    if (footnote != null) {
      children.add(Padding(
        padding: const EdgeInsets.only(top: AppSpacing.md),
        child: Text(footnote!, style: theme.textTheme.bodySmall?.copyWith(color: secondary)),
      ));
    }

    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: FormKitStyle.panel(context),
        borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
        border: Border.all(color: FormKitStyle.border(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }
}

class _LineRow extends StatelessWidget {
  const _LineRow({required this.line});

  final MoneySummaryLine line;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = FormKitStyle.secondaryText(context);
    final money = line.money;
    final size = line.emphasis ? 18.0 : 14.0;
    final weight = line.emphasis ? FontWeight.w700 : FontWeight.w500;

    Color? color;
    if (money != null && line.signed && !money.isZero) {
      color = money.isNegative ? FormKitStyle.negative(context) : FormKitStyle.positive(context);
    }
    final value = money != null
        ? Text(
            money.format(exact: true, signed: line.signed),
            textAlign: TextAlign.end,
            style: FormKitStyle.amount(context, fontSize: size, fontWeight: weight, color: color),
          )
        : Text(
            line.text ?? '',
            textAlign: TextAlign.end,
            style: (line.emphasis ? theme.textTheme.titleMedium : theme.textTheme.bodyMedium)
                ?.copyWith(color: theme.colorScheme.onSurface),
          );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                flex: 4,
                child: Text(
                  line.label,
                  style: (line.emphasis ? theme.textTheme.titleSmall : theme.textTheme.bodyMedium)
                      ?.copyWith(color: line.emphasis ? theme.colorScheme.onSurface : secondary),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(flex: 6, child: value),
            ],
          ),
          if (line.hint != null)
            Text(
              line.hint!,
              textAlign: TextAlign.end,
              style: theme.textTheme.bodySmall?.copyWith(color: secondary),
            ),
        ],
      ),
    );
  }
}

class _BalanceRow extends StatelessWidget {
  const _BalanceRow({required this.change});

  final BalanceChange change;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = FormKitStyle.secondaryText(context);
    final delta = change.delta;
    final deltaColor = delta.isZero
        ? secondary
        : delta.isNegative
            ? FormKitStyle.negative(context)
            : FormKitStyle.positive(context);
    final afterColor = change.after.isNegative ? FormKitStyle.negative(context) : null;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(change.label, style: theme.textTheme.bodyMedium?.copyWith(color: secondary)),
          const SizedBox(height: 2),
          Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppSpacing.sm,
            children: [
              Text(
                change.before.format(exact: true),
                style: FormKitStyle.amount(context, fontSize: 14, color: secondary),
              ),
              Icon(AppIcons.arrow_forward, size: AppSpacing.iconSm, color: secondary),
              Text(
                change.after.format(exact: true),
                style: FormKitStyle.amount(context, fontSize: 14, fontWeight: FontWeight.w700, color: afterColor),
              ),
              Text(
                '(${delta.format(exact: true, signed: true)})',
                style: FormKitStyle.amount(context, fontSize: 13, color: deltaColor),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Warning extends StatelessWidget {
  const _Warning({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final warn = FormKitStyle.warning(context);
    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: FormKitStyle.warningContainer(context),
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(AppIcons.warning_amber, size: AppSpacing.iconSm, color: warn),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Подтверждение денежной операции со сводкой.
///
///  • на телефоне — шторка снизу, на ПК — диалог; Enter/Ctrl+Enter —
///    провести, Esc — назад;
///  • если передан [onConfirm], он выполняется прямо в окне: кнопка со
///    спиннером, окно нельзя закрыть до ответа сервера; при ошибке окно
///    остаётся открытым с [FormErrorBanner]; `true` возвращается только
///    после успеха — тогда и закрывайте форму;
///  • без [onConfirm] просто возвращает выбор пользователя.
Future<bool> confirmMoneyOp(
  BuildContext context, {
  required String title,
  required MoneyOpSummary summary,
  String confirmLabel = 'Провести',
  String cancelLabel = 'Назад',
  bool destructive = false,
  Future<void> Function()? onConfirm,
}) async {
  final body = _ConfirmMoneyOp(
    title: title,
    summary: summary,
    confirmLabel: confirmLabel,
    cancelLabel: cancelLabel,
    destructive: destructive,
    onConfirm: onConfirm,
  );
  final wide = MediaQuery.sizeOf(context).width >= FormKitStyle.dialogBreakpoint;
  final bool? result;
  if (wide) {
    result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 560,
            maxHeight: MediaQuery.sizeOf(context).height * 0.9,
          ),
          child: body,
        ),
      ),
    );
  } else {
    result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => body,
    );
  }
  return result ?? false;
}

class _ConfirmMoneyOp extends StatefulWidget {
  const _ConfirmMoneyOp({
    required this.title,
    required this.summary,
    required this.confirmLabel,
    required this.cancelLabel,
    required this.destructive,
    required this.onConfirm,
  });

  final String title;
  final MoneyOpSummary summary;
  final String confirmLabel;
  final String cancelLabel;
  final bool destructive;
  final Future<void> Function()? onConfirm;

  @override
  State<_ConfirmMoneyOp> createState() => _ConfirmMoneyOpState();
}

class _ConfirmMoneyOpState extends State<_ConfirmMoneyOp> {
  bool _busy = false;
  Object? _error;

  Future<void> _confirm() async {
    if (_busy) return;
    final action = widget.onConfirm;
    if (action == null) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (!mounted) return;
      Navigator.of(context).pop(true);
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
    Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope<Object?>(
      canPop: !_busy,
      child: FormShortcuts(
        autofocus: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.lg, AppSpacing.xl, AppSpacing.sm),
              child: Text(widget.title, style: theme.textTheme.titleLarge),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(AppSpacing.xl, 0, AppSpacing.xl, AppSpacing.md),
                child: widget.summary,
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.sm),
                child: FormErrorBanner(
                  error: _error,
                  title: 'Операция не проведена',
                ),
              ),
            _AutofocusPrimary(
              child: FormActionBar(
                primaryLabel: widget.confirmLabel,
                onPrimary: _confirm,
                secondaryLabel: widget.cancelLabel,
                onSecondary: _cancel,
                loading: _busy,
                destructive: widget.destructive,
                showShortcutHints: false,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Ставит фокус на первичную кнопку панели, чтобы Enter сразу проводил.
class _AutofocusPrimary extends StatefulWidget {
  const _AutofocusPrimary({required this.child});

  final Widget child;

  @override
  State<_AutofocusPrimary> createState() => _AutofocusPrimaryState();
}

class _AutofocusPrimaryState extends State<_AutofocusPrimary> {
  final _node = FocusNode(
    debugLabel: 'ConfirmActions',
    canRequestFocus: false,
    skipTraversal: true,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Порядок обхода: «Назад», затем «Провести» — берём последнюю кнопку.
      final nodes = _node.traversalDescendants.where((n) => n.canRequestFocus).toList();
      if (nodes.isNotEmpty) nodes.last.requestFocus();
    });
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(focusNode: _node, child: widget.child);
  }
}
