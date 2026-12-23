import 'package:flutter/material.dart';

import 'package:ethnocount/core/constants/app_durations.dart';
import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/icons/app_icons.dart';
import 'package:ethnocount/presentation/common/forms/form_kit_style.dart';
import 'package:ethnocount/presentation/common/forms/form_shortcuts.dart';

/// Ширина формы в диалоге / панели.
enum AppFormSize {
  small(420, 440),
  medium(560, 480),
  large(720, 560);

  const AppFormSize(this.dialogWidth, this.panelWidth);

  /// Максимальная ширина диалога (600–1199).
  final double dialogWidth;

  /// Ширина правой панели (≥1200).
  final double panelWidth;
}

/// Как показана форма (решает [showAppForm] по ширине окна).
enum AppFormPresentation {
  /// < 600: полноэкранная страница со sticky-панелью внизу.
  page,

  /// 600–1199: диалог по центру.
  dialog,

  /// ≥ 1200: правая боковая панель во всю высоту.
  sidePanel,

  /// Форма встроена в страницу (не через [showAppForm]).
  inline,
}

/// Режим показа текущей формы (для вёрстки внутри).
class AppFormScope extends InheritedWidget {
  const AppFormScope({super.key, required this.presentation, required super.child});

  final AppFormPresentation presentation;

  static AppFormPresentation of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppFormScope>()?.presentation ??
      AppFormPresentation.inline;

  @override
  bool updateShouldNotify(AppFormScope oldWidget) =>
      oldWidget.presentation != presentation;
}

/// Выбор контейнера по ширине окна.
AppFormPresentation appFormPresentationFor(double width, {bool sidePanelOnDesktop = true}) {
  if (width < FormKitStyle.dialogBreakpoint) return AppFormPresentation.page;
  if (width >= FormKitStyle.sidePanelBreakpoint && sidePanelOnDesktop) {
    return AppFormPresentation.sidePanel;
  }
  return AppFormPresentation.dialog;
}

/// Открывает форму в контейнере по ширине окна:
///  • < 600 — полноэкранная страница (✕ в шапке, sticky-панель внизу);
///  • 600–1199 — диалог шириной [size];
///  • ≥ 1200 — правая боковая панель (или диалог при `sidePanelOnDesktop:
///    false`).
///
/// [builder] обычно возвращает виджет формы, внутри которого
/// `AppFormLayout(child: поля, actionBar: FormActionBar(...))`.
/// Закрывайте форму `Navigator.pop(context, result)` только после успеха.
Future<T?> showAppForm<T>({
  required BuildContext context,
  required String title,
  String? subtitle,
  required WidgetBuilder builder,
  AppFormSize size = AppFormSize.medium,
  bool sidePanelOnDesktop = true,
  bool barrierDismissible = false,
  bool useRootNavigator = true,
}) {
  final width = MediaQuery.sizeOf(context).width;
  final mode = appFormPresentationFor(width, sidePanelOnDesktop: sidePanelOnDesktop);
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);

  // Builder — чтобы контекст, который получает [builder], уже видел
  // AppFormScope (режим показа).
  Widget body(BuildContext ctx) =>
      AppFormScope(presentation: mode, child: Builder(builder: builder));

  switch (mode) {
    case AppFormPresentation.page:
    case AppFormPresentation.inline:
      return navigator.push<T>(
        MaterialPageRoute<T>(
          fullscreenDialog: true,
          builder: (ctx) => Scaffold(
            appBar: AppBar(
              automaticallyImplyLeading: false,
              leading: const _CloseButton(),
              titleSpacing: 0,
              title: _Title(title: title, subtitle: subtitle),
            ),
            body: SafeArea(top: false, bottom: false, child: body(ctx)),
          ),
        ),
      );
    case AppFormPresentation.dialog:
      return showDialog<T>(
        context: context,
        useRootNavigator: useRootNavigator,
        barrierDismissible: barrierDismissible,
        builder: (ctx) {
          final h = MediaQuery.sizeOf(ctx).height;
          return Dialog(
            clipBehavior: Clip.antiAlias,
            insetPadding: const EdgeInsets.all(AppSpacing.xxl),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: size.dialogWidth, maxHeight: h * 0.9),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Header(title: title, subtitle: subtitle),
                  Flexible(child: body(ctx)),
                ],
              ),
            ),
          );
        },
      );
    case AppFormPresentation.sidePanel:
      return showGeneralDialog<T>(
        context: context,
        useRootNavigator: useRootNavigator,
        barrierDismissible: barrierDismissible,
        barrierLabel: 'Закрыть',
        barrierColor: Colors.black54,
        transitionDuration: AppDurations.normal,
        pageBuilder: (ctx, _, _) {
          final theme = Theme.of(ctx);
          return Align(
            alignment: Alignment.centerRight,
            child: SizedBox(
              width: size.panelWidth,
              height: double.infinity,
              child: Material(
                color: theme.dialogTheme.backgroundColor ?? theme.colorScheme.surface,
                elevation: 8,
                child: SafeArea(
                  left: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Header(title: title, subtitle: subtitle),
                      Expanded(child: body(ctx)),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
        transitionBuilder: (ctx, animation, _, child) => SlideTransition(
          position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero).animate(
            CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
          ),
          child: child,
        ),
      );
  }
}

/// Тело формы: прокручиваемые поля + (баннер ошибки) + sticky-панель.
///
///  • Ctrl/Cmd+Enter / Esc — через [FormShortcuts] и `FormActionBar`;
///  • [isDirty] — при закрытии (✕, Esc, «Назад», жест) спросит
///    «Отменить изменения?»;
///  • работает и внутри [showAppForm], и встроенной в страницу.
class AppFormLayout extends StatefulWidget {
  const AppFormLayout({
    super.key,
    required this.child,
    this.actionBar,
    this.banner,
    this.isDirty = false,
    this.padding,
    this.scrollController,
    this.maxContentWidth,
  });

  /// Поля формы (обычно `Form(child: Column(...))`).
  final Widget child;

  /// Обычно `FormActionBar`.
  final Widget? actionBar;

  /// Обычно `FormErrorBanner` — над панелью действий, всегда на виду.
  final Widget? banner;
  final bool isDirty;
  final EdgeInsetsGeometry? padding;
  final ScrollController? scrollController;

  /// Ограничение ширины полей на широкой странице (по умолчанию 720 для
  /// страницы и встроенной формы).
  final double? maxContentWidth;

  @override
  State<AppFormLayout> createState() => _AppFormLayoutState();
}

class _AppFormLayoutState extends State<AppFormLayout> {
  bool _closing = false;

  Future<void> _onPopInvoked(bool didPop, Object? result) async {
    if (didPop || _closing) return;
    final discard = await confirmDiscardChanges(context);
    if (!discard || !mounted) return;
    setState(() => _closing = true);
    // Даём PopScope перестроиться с canPop: true.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(result);
    });
  }

  @override
  Widget build(BuildContext context) {
    final mode = AppFormScope.of(context);
    final fill = mode != AppFormPresentation.dialog;
    final maxWidth = widget.maxContentWidth ??
        (mode == AppFormPresentation.page || mode == AppFormPresentation.inline ? 720.0 : double.infinity);

    final scroll = SingleChildScrollView(
      controller: widget.scrollController,
      padding: widget.padding ??
          const EdgeInsets.fromLTRB(
            AppSpacing.xl,
            AppSpacing.lg,
            AppSpacing.xl,
            AppSpacing.xl,
          ),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.manual,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: widget.child,
        ),
      ),
    );

    final column = Column(
      mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (fill) Expanded(child: scroll) else Flexible(child: scroll),
        if (widget.banner != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.sm),
            child: widget.banner,
          ),
        ?widget.actionBar,
      ],
    );

    return PopScope<Object?>(
      canPop: !widget.isDirty || _closing,
      onPopInvokedWithResult: _onPopInvoked,
      child: FormShortcuts(child: column),
    );
  }
}

/// Проверяет форму, прокручивает к верхнему полю с ошибкой и ставит в него
/// фокус. `true` — ошибок нет. Замена `formKey.currentState!.validate()`
/// в обработчике кнопки «Провести».
bool validateAppForm(GlobalKey<FormState> formKey) {
  final state = formKey.currentState;
  if (state == null) return false;
  final invalid = state.validateGranularly();
  if (invalid.isEmpty) return true;

  FormFieldState<Object?>? first;
  double? topY;
  for (final field in invalid) {
    final box = field.context.findRenderObject();
    if (box is! RenderBox || !box.attached) continue;
    final y = box.localToGlobal(Offset.zero).dy;
    if (topY == null || y < topY) {
      topY = y;
      first = field;
    }
  }
  final target = first ?? invalid.first;
  Scrollable.ensureVisible(
    target.context,
    alignment: 0.1,
    duration: AppDurations.normal,
    curve: Curves.easeOutCubic,
  );
  // Фокус — в текст поля, а если его нет (выбор из списка) — в первый
  // фокусируемый элемент поля.
  _focusTarget(target.context)?.requestFocus();
  return false;
}

FocusNode? _focusTarget(BuildContext context) {
  FocusNode? editable;
  FocusNode? any;
  void visit(Element element) {
    if (editable != null) return;
    final widget = element.widget;
    if (widget is EditableText) {
      editable = widget.focusNode;
      return;
    }
    if (any == null && widget is Focus) {
      Element? child;
      element.visitChildren((c) => child ??= c);
      final node = child == null ? null : Focus.maybeOf(child!, scopeOk: true);
      if (node != null && node is! FocusScopeNode && node.canRequestFocus && !node.skipTraversal) {
        any = node;
      }
    }
    element.visitChildren(visit);
  }

  context.visitChildElements(visit);
  return editable ?? any;
}

/// Диалог «Отменить изменения?». `true` — можно закрывать.
Future<bool> confirmDiscardChanges(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Отменить изменения?'),
      content: const Text('Введённые данные не сохранятся.'),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Продолжить ввод'),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Отменить изменения'),
        ),
      ],
    ),
  );
  return ok ?? false;
}

class _Title extends StatelessWidget {
  const _Title({required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title, style: theme.textTheme.titleLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
        if (subtitle != null)
          Text(
            subtitle!,
            style: theme.textTheme.bodySmall?.copyWith(color: FormKitStyle.secondaryText(context)),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: FormKitStyle.border(context))),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.md, AppSpacing.sm, AppSpacing.md),
        child: Row(
          children: [
            Expanded(child: _Title(title: title, subtitle: subtitle)),
            const _CloseButton(),
          ],
        ),
      ),
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton();

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'Закрыть (Esc)',
      icon: const Icon(AppIcons.close),
      onPressed: () => Navigator.maybePop(context),
    );
  }
}
