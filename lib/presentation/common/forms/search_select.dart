import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/icons/app_icons.dart';
import 'package:ethnocount/presentation/common/forms/form_kit_style.dart';

/// Выбор из списка с поиском — замена `DropdownButtonFormField`.
///
///  • поле выглядит как обычный `TextFormField`, участвует в `Form`
///    (валидация, [requiredMessage]);
///  • открывается кликом, Enter/Пробелом, Alt+↓ или просто началом набора —
///    первая буква сразу уходит в строку поиска;
///  • окно поиска: на телефоне — шторка почти на весь экран, на ПК —
///    диалог; ↑/↓ — выбор, Enter — подтвердить, Esc — закрыть;
///  • «Недавние» (до [maxRecent]) показываются сверху; хранятся в
///    SharedPreferences по [recentKey] (или передаются через [recentItems]);
///  • [onCreateNew] — пункт «+ Создать «…»» для ненайденного значения.
class SearchSelect<T extends Object> extends StatefulWidget {
  const SearchSelect({
    super.key,
    required this.items,
    required this.itemLabel,
    this.value,
    this.onChanged,
    this.itemSubtitle,
    this.itemLeading,
    this.itemKey,
    this.recentKey,
    this.recentItems,
    this.maxRecent = 5,
    this.label,
    this.hint = 'Выберите',
    this.searchHint = 'Поиск',
    this.emptyText = 'Ничего не найдено',
    this.dialogTitle,
    this.requiredMessage,
    this.validator,
    this.matcher,
    this.onCreateNew,
    this.createNewLabel = 'Создать',
    this.enabled = true,
    this.allowClear = false,
    this.focusNode,
    this.autofocus = false,
  });

  final List<T> items;

  /// Основной текст пункта (по нему же поиск).
  final String Function(T item) itemLabel;
  final T? value;
  final ValueChanged<T?>? onChanged;

  /// Вторая строка пункта (тоже участвует в поиске): код, баланс, телефон…
  final String? Function(T item)? itemSubtitle;
  final Widget Function(T item)? itemLeading;

  /// Стабильный ключ пункта (id) для «недавних» и сравнения.
  /// По умолчанию — [itemLabel].
  final String Function(T item)? itemKey;

  /// Ключ хранения «недавних» (например, `'branch'`). `null` — не хранить.
  final String? recentKey;

  /// Явный список недавних (перекрывает хранилище).
  final List<T>? recentItems;
  final int maxRecent;

  final String? label;
  final String? hint;
  final String searchHint;
  final String emptyText;
  final String? dialogTitle;

  /// Если задано — поле обязательное с этим текстом («Выберите филиал»).
  final String? requiredMessage;
  final String? Function(T? value)? validator;

  /// Свой поиск. По умолчанию — все слова запроса входят в label/subtitle
  /// без учёта регистра и «ё».
  final bool Function(T item, String query)? matcher;

  /// Создание нового значения из строки поиска.
  final Future<T?> Function(String query)? onCreateNew;
  final String createNewLabel;

  final bool enabled;

  /// Показывать крестик «очистить», когда значение выбрано.
  final bool allowClear;
  final FocusNode? focusNode;
  final bool autofocus;

  /// Ключ в SharedPreferences, под которым хранятся недавние.
  static String storageKey(String recentKey) => 'form_kit.recent.$recentKey';

  /// Запомнить выбор (то же делает поле само при выборе).
  static Future<void> rememberRecent(String recentKey, String itemKey, {int max = 5}) async {
    final prefs = await SharedPreferences.getInstance();
    final k = storageKey(recentKey);
    final list = prefs.getStringList(k) ?? <String>[];
    list.remove(itemKey);
    list.insert(0, itemKey);
    await prefs.setStringList(k, list.take(max).toList());
  }

  /// Ключи недавних по порядку.
  static Future<List<String>> loadRecent(String recentKey) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(storageKey(recentKey)) ?? const <String>[];
  }

  @override
  State<SearchSelect<T>> createState() => _SearchSelectState<T>();
}

class _SearchSelectState<T extends Object> extends State<SearchSelect<T>> {
  final _fieldKey = GlobalKey<FormFieldState<T>>();
  FocusNode? _ownFocus;
  List<String> _recentKeys = const [];
  bool _open = false;

  FocusNode get _focus => widget.focusNode ?? _ownFocus!;

  String _keyOf(T item) => (widget.itemKey ?? widget.itemLabel)(item);

  @override
  void initState() {
    super.initState();
    if (widget.focusNode == null) _ownFocus = FocusNode();
    _focus.addListener(_onFocus);
    _loadRecent();
  }

  @override
  void didUpdateWidget(covariant SearchSelect<T> oldWidget) {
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
    if (oldWidget.value != widget.value) {
      final v = widget.value;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final field = _fieldKey.currentState;
        if (mounted && field != null && field.value != v) field.didChange(v);
      });
    }
    if (oldWidget.recentKey != widget.recentKey) _loadRecent();
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    _ownFocus?.dispose();
    super.dispose();
  }

  void _onFocus() {
    if (mounted) setState(() {});
  }

  Future<void> _loadRecent() async {
    final key = widget.recentKey;
    if (key == null) return;
    try {
      final keys = await SearchSelect.loadRecent(key);
      if (mounted) setState(() => _recentKeys = keys);
    } on Object {
      // Хранилище недоступно (например, в тестах без моков) — без недавних.
    }
  }

  List<T> get _recent {
    final explicit = widget.recentItems;
    if (explicit != null) return explicit.take(widget.maxRecent).toList();
    if (_recentKeys.isEmpty) return const [];
    final byKey = {for (final i in widget.items) _keyOf(i): i};
    return [
      for (final k in _recentKeys)
        if (byKey[k] != null) byKey[k]!,
    ].take(widget.maxRecent).toList();
  }

  Future<void> _openPicker([String initialQuery = '']) async {
    if (!widget.enabled || _open) return;
    _open = true;
    final panel = _SearchPanel<T>(
      items: widget.items,
      recent: _recent,
      selected: _fieldKey.currentState?.value ?? widget.value,
      itemLabel: widget.itemLabel,
      itemSubtitle: widget.itemSubtitle,
      itemLeading: widget.itemLeading,
      keyOf: _keyOf,
      matcher: widget.matcher,
      initialQuery: initialQuery,
      searchHint: widget.searchHint,
      emptyText: widget.emptyText,
      title: widget.dialogTitle ?? widget.label,
      createNewLabel: widget.onCreateNew == null ? null : widget.createNewLabel,
    );
    final width = MediaQuery.sizeOf(context).width;
    _Pick<T>? pick;
    try {
      if (width < FormKitStyle.dialogBreakpoint) {
        pick = await showModalBottomSheet<_Pick<T>>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          showDragHandle: true,
          builder: (_) => FractionallySizedBox(heightFactor: 0.92, child: panel),
        );
      } else {
        pick = await showDialog<_Pick<T>>(
          context: context,
          builder: (_) => Dialog(
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520, maxHeight: 600),
              child: panel,
            ),
          ),
        );
      }
    } finally {
      _open = false;
    }
    if (!mounted || pick == null) return;

    T? chosen = pick.item;
    final create = widget.onCreateNew;
    if (chosen == null && pick.createQuery != null && create != null) {
      chosen = await create(pick.createQuery!);
      if (!mounted) return;
    }
    if (chosen == null) return;
    _select(chosen);
  }

  void _select(T? item) {
    _fieldKey.currentState?.didChange(item);
    widget.onChanged?.call(item);
    final key = widget.recentKey;
    if (item != null && key != null) {
      final k = _keyOf(item);
      setState(() {
        _recentKeys = [k, ..._recentKeys.where((e) => e != k)].take(widget.maxRecent).toList();
      });
      unawaited(
        SearchSelect.rememberRecent(key, k, max: widget.maxRecent).catchError((Object _) {}),
      );
    }
    _focus.requestFocus();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || !widget.enabled) return KeyEventResult.ignored;
    final kb = HardwareKeyboard.instance;
    if (kb.isAltPressed && event.logicalKey == LogicalKeyboardKey.arrowDown) {
      _openPicker();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown && !kb.isShiftPressed) {
      _openPicker();
      return KeyEventResult.handled;
    }
    final ch = event.character;
    if (ch != null &&
        ch.isNotEmpty &&
        !kb.isControlPressed &&
        !kb.isMetaPressed &&
        !kb.isAltPressed) {
      final code = ch.codeUnitAt(0);
      if (code > 0x20 && code != 0x7F) {
        _openPicker(ch);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return FormField<T>(
      key: _fieldKey,
      initialValue: widget.value,
      enabled: widget.enabled,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      validator: (v) {
        if (v == null && widget.requiredMessage != null) return widget.requiredMessage;
        return widget.validator?.call(v);
      },
      builder: (field) {
        final value = field.value;
        final theme = Theme.of(context);
        final subtitle = value == null ? null : widget.itemSubtitle?.call(value);
        return Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _onKey,
          child: InkWell(
            focusNode: _focus,
            autofocus: widget.autofocus,
            canRequestFocus: widget.enabled,
            onTap: widget.enabled ? _openPicker : null,
            borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
            child: InputDecorator(
              isEmpty: value == null,
              isFocused: _focus.hasFocus,
              decoration: InputDecoration(
                labelText: widget.label,
                hintText: widget.hint,
                errorText: field.errorText,
                errorMaxLines: 2,
                enabled: widget.enabled,
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.allowClear && value != null && widget.enabled)
                      IconButton(
                        tooltip: 'Очистить',
                        icon: const Icon(AppIcons.close, size: AppSpacing.iconSm),
                        onPressed: () => _select(null),
                      ),
                    const Padding(
                      padding: EdgeInsets.only(right: AppSpacing.sm),
                      child: Icon(AppIcons.expand_more, size: AppSpacing.iconMd),
                    ),
                  ],
                ),
              ),
              child: value == null
                  ? null
                  : Row(
                      children: [
                        if (widget.itemLeading != null) ...[
                          widget.itemLeading!(value),
                          const SizedBox(width: AppSpacing.sm),
                        ],
                        Expanded(
                          child: Text.rich(
                            TextSpan(
                              text: widget.itemLabel(value),
                              children: [
                                if (subtitle != null && subtitle.isNotEmpty)
                                  TextSpan(
                                    text: '  $subtitle',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: FormKitStyle.secondaryText(context),
                                    ),
                                  ),
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyLarge,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        );
      },
    );
  }
}

/// Результат окна поиска: выбранный пункт или запрос на создание.
class _Pick<T> {
  const _Pick.item(T this.item) : createQuery = null;
  const _Pick.create(String this.createQuery) : item = null;
  final T? item;
  final String? createQuery;
}

sealed class _Entry<T> {
  const _Entry();
}

class _Header<T> extends _Entry<T> {
  const _Header(this.text);
  final String text;
}

class _Item<T> extends _Entry<T> {
  const _Item(this.item);
  final T item;
}

class _Create<T> extends _Entry<T> {
  const _Create(this.query);
  final String query;
}

class _SearchPanel<T extends Object> extends StatefulWidget {
  const _SearchPanel({
    required this.items,
    required this.recent,
    required this.selected,
    required this.itemLabel,
    required this.itemSubtitle,
    required this.itemLeading,
    required this.keyOf,
    required this.matcher,
    required this.initialQuery,
    required this.searchHint,
    required this.emptyText,
    required this.title,
    required this.createNewLabel,
  });

  final List<T> items;
  final List<T> recent;
  final T? selected;
  final String Function(T) itemLabel;
  final String? Function(T)? itemSubtitle;
  final Widget Function(T)? itemLeading;
  final String Function(T) keyOf;
  final bool Function(T, String)? matcher;
  final String initialQuery;
  final String searchHint;
  final String emptyText;
  final String? title;
  final String? createNewLabel;

  @override
  State<_SearchPanel<T>> createState() => _SearchPanelState<T>();
}

class _SearchPanelState<T extends Object> extends State<_SearchPanel<T>> {
  static const double _headerExtent = 36;
  late final TextEditingController _query;
  final _scroll = ScrollController();
  int _highlight = -1;
  bool _done = false;
  late List<_Entry<T>> _entries;

  bool get _hasSubtitles => widget.itemSubtitle != null;
  double get _itemExtent => _hasSubtitles ? 60 : 48;

  @override
  void initState() {
    super.initState();
    _query = TextEditingController(text: widget.initialQuery)
      ..selection = TextSelection.collapsed(offset: widget.initialQuery.length);
    _rebuild();
  }

  @override
  void dispose() {
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  static String _fold(String s) => s.toLowerCase().replaceAll('ё', 'е');

  bool _matches(T item, String q) {
    final custom = widget.matcher;
    if (custom != null) return custom(item, q);
    final hay = _fold('${widget.itemLabel(item)} ${widget.itemSubtitle?.call(item) ?? ''}');
    return _fold(q).split(RegExp(r'\s+')).where((w) => w.isNotEmpty).every(hay.contains);
  }

  void _rebuild() {
    final q = _query.text.trim();
    final entries = <_Entry<T>>[];
    if (q.isEmpty) {
      final recentKeys = widget.recent.map(widget.keyOf).toSet();
      if (widget.recent.isNotEmpty) {
        entries.add(const _Header('Недавние'));
        entries.addAll(widget.recent.map(_Item<T>.new));
        entries.add(const _Header('Все'));
      }
      entries.addAll(
        widget.items.where((i) => !recentKeys.contains(widget.keyOf(i))).map(_Item<T>.new),
      );
    } else {
      final recentKeys = widget.recent.map(widget.keyOf).toSet();
      final found = widget.items.where((i) => _matches(i, q)).toList();
      found.sort((a, b) {
        final ar = recentKeys.contains(widget.keyOf(a)) ? 0 : 1;
        final br = recentKeys.contains(widget.keyOf(b)) ? 0 : 1;
        return ar.compareTo(br);
      });
      entries.addAll(found.map(_Item<T>.new));
      if (widget.createNewLabel != null) entries.add(_Create<T>(q));
    }
    _entries = entries;
    // Подсветка: выбранный пункт или первый подходящий.
    var h = -1;
    final sel = widget.selected;
    if (q.isEmpty && sel != null) {
      final selKey = widget.keyOf(sel);
      h = _entries.indexWhere((e) => e is _Item<T> && widget.keyOf(e.item) == selKey);
    }
    if (h < 0) h = _entries.indexWhere((e) => e is! _Header<T>);
    _highlight = h;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureVisible());
  }

  double _offsetOf(int index) {
    var y = 0.0;
    for (var i = 0; i < index; i++) {
      y += _entries[i] is _Header<T> ? _headerExtent : _itemExtent;
    }
    return y;
  }

  void _ensureVisible() {
    if (!mounted || !_scroll.hasClients || _highlight < 0) return;
    final top = _offsetOf(_highlight);
    final bottom = top + _itemExtent;
    final view = _scroll.position.viewportDimension;
    final cur = _scroll.offset;
    double? target;
    if (top < cur) {
      target = top;
    } else if (bottom > cur + view) {
      target = bottom - view;
    }
    if (target != null) {
      _scroll.jumpTo(target.clamp(0.0, _scroll.position.maxScrollExtent));
    }
  }

  void _move(int delta) {
    if (_entries.isEmpty) return;
    var i = _highlight;
    for (var step = 0; step < _entries.length; step++) {
      i = (i + delta) % _entries.length;
      if (i < 0) i += _entries.length;
      if (_entries[i] is! _Header<T>) break;
    }
    setState(() => _highlight = i);
    _ensureVisible();
  }

  void _pick(int index) {
    if (_done || index < 0 || index >= _entries.length) return;
    final e = _entries[index];
    switch (e) {
      case _Header<T>():
        return;
      case _Item<T>(:final item):
        _done = true;
        Navigator.of(context).pop(_Pick<T>.item(item));
      case _Create<T>(:final query):
        _done = true;
        Navigator.of(context).pop(_Pick<T>.create(query));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Material(
      type: MaterialType.transparency,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.lg,
                AppSpacing.lg,
                AppSpacing.xs,
              ),
              child: Text(widget.title!, style: theme.textTheme.titleLarge),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.lg,
              AppSpacing.sm,
            ),
            child: CallbackShortcuts(
              bindings: <ShortcutActivator, VoidCallback>{
                const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
                const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
                const SingleActivator(LogicalKeyboardKey.enter): () => _pick(_highlight),
                const SingleActivator(LogicalKeyboardKey.numpadEnter): () => _pick(_highlight),
              },
              child: TextField(
                controller: _query,
                autofocus: true,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  hintText: widget.searchHint,
                  prefixIcon: const Icon(AppIcons.search, size: AppSpacing.iconMd),
                  isDense: true,
                ),
                onChanged: (_) => setState(_rebuild),
                onSubmitted: (_) => _pick(_highlight),
              ),
            ),
          ),
          Flexible(
            child: _entries.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(AppSpacing.xxl),
                    child: Text(
                      widget.emptyText,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: FormKitStyle.secondaryText(context),
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scroll,
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                    itemCount: _entries.length,
                    itemBuilder: (context, i) {
                      final e = _entries[i];
                      return switch (e) {
                        _Header<T>(:final text) => SizedBox(
                            height: _headerExtent,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(
                                AppSpacing.lg,
                                AppSpacing.md,
                                AppSpacing.lg,
                                0,
                              ),
                              child: Text(
                                text.toUpperCase(),
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: FormKitStyle.secondaryText(context),
                                ),
                              ),
                            ),
                          ),
                        _Item<T>(:final item) => _row(
                            context,
                            index: i,
                            leading: widget.itemLeading?.call(item),
                            title: widget.itemLabel(item),
                            subtitle: widget.itemSubtitle?.call(item),
                            selected: widget.selected != null &&
                                widget.keyOf(widget.selected as T) == widget.keyOf(item),
                          ),
                        _Create<T>(:final query) => _row(
                            context,
                            index: i,
                            leading: Icon(AppIcons.add, size: AppSpacing.iconMd, color: cs.primary),
                            title: '${widget.createNewLabel} «$query»',
                            subtitle: null,
                            selected: false,
                          ),
                      };
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context, {
    required int index,
    required Widget? leading,
    required String title,
    required String? subtitle,
    required bool selected,
  }) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final highlighted = index == _highlight;
    return SizedBox(
      height: _itemExtent,
      child: Material(
        color: highlighted ? cs.primary.withValues(alpha: 0.12) : Colors.transparent,
        child: InkWell(
          canRequestFocus: false,
          onTap: () => _pick(index),
          onHover: (h) {
            if (h && _highlight != index) setState(() => _highlight = index);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            child: Row(
              children: [
                if (leading != null) ...[leading, const SizedBox(width: AppSpacing.md)],
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyLarge),
                      if (subtitle != null && subtitle.isNotEmpty)
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: FormKitStyle.secondaryText(context),
                          ),
                        ),
                    ],
                  ),
                ),
                if (selected) Icon(AppIcons.check, size: AppSpacing.iconMd, color: cs.primary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
