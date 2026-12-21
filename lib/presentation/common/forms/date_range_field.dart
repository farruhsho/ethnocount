import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/icons/app_icons.dart';
import 'package:ethnocount/presentation/common/forms/date_range.dart';

export 'package:ethnocount/presentation/common/forms/date_range.dart';

/// Поле периода: пресеты чипами + календарь на русском (неделя с понедельника).
///
/// Значение — [DateRange] (целые дни). Для запроса к серверу берите
/// `range.toUtcHalfOpen()` и фильтруйте `gte(from)` / `lt(toExclusive)`.
class DateRangeField extends StatelessWidget {
  const DateRangeField({
    super.key,
    required this.value,
    required this.onChanged,
    this.label = 'Период',
    this.presets = DateRangePreset.values,
    this.firstDate,
    this.lastDate,
    this.allowClear = true,
    this.showPresets = true,
    this.enabled = true,
    this.now,
  });

  final DateRange? value;
  final ValueChanged<DateRange?> onChanged;
  final String? label;
  final List<DateRangePreset> presets;

  /// Самая ранняя дата в календаре (по умолчанию — 5 лет назад).
  final DateTime? firstDate;

  /// Самая поздняя дата (по умолчанию — сегодня).
  final DateTime? lastDate;
  final bool allowClear;
  final bool showPresets;
  final bool enabled;

  /// Часы для тестов.
  final DateTime Function()? now;

  /// Русская локаль для системного календаря, даже если у приложения
  /// не подключены `localizationsDelegates`.
  static Widget ruLocalizations(BuildContext context, Widget? child) {
    return Localizations.override(
      context: context,
      locale: const Locale('ru'),
      delegates: const <LocalizationsDelegate<Object>>[
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      child: child,
    );
  }

  /// Открыть календарь выбора периода (можно вызывать и без поля).
  static Future<DateRange?> pick(
    BuildContext context, {
    DateRange? initial,
    DateTime? firstDate,
    DateTime? lastDate,
    DateTime? now,
  }) async {
    final n = now ?? DateTime.now();
    final last = lastDate ?? DateTime(n.year, n.month, n.day);
    final first = firstDate ?? DateTime(n.year - 5, n.month, n.day);
    DateTimeRange? init;
    if (initial != null) {
      var s = initial.start;
      var e = initial.end;
      if (s.isBefore(first)) s = first;
      if (e.isAfter(last)) e = last;
      if (!s.isAfter(e)) init = DateTimeRange(start: s, end: e);
    }
    final picked = await showDateRangePicker(
      context: context,
      firstDate: first,
      lastDate: last,
      initialDateRange: init,
      currentDate: n,
      helpText: 'Выберите период',
      saveText: 'Готово',
      cancelText: 'Отмена',
      confirmText: 'Готово',
      fieldStartLabelText: 'С',
      fieldEndLabelText: 'По',
      fieldStartHintText: 'дд.мм.гггг',
      fieldEndHintText: 'дд.мм.гггг',
      errorFormatText: 'Неверный формат даты',
      errorInvalidText: 'Дата вне допустимого диапазона',
      errorInvalidRangeText: 'Начало позже конца',
      builder: ruLocalizations,
    );
    if (picked == null) return null;
    return DateRange(picked.start, picked.end);
  }

  Future<void> _openCalendar(BuildContext context) async {
    final r = await pick(
      context,
      initial: value,
      firstDate: firstDate,
      lastDate: lastDate,
      now: now?.call(),
    );
    if (r != null) onChanged(r);
  }

  @override
  Widget build(BuildContext context) {
    final current = now?.call();
    final preset = DateRangePreset.match(value, current);
    final text = value == null
        ? null
        : preset == null
            ? value!.format()
            : '${preset.label} · ${value!.format()}';

    final field = InkWell(
      onTap: enabled ? () => _openCalendar(context) : null,
      borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
      child: InputDecorator(
        isEmpty: value == null,
        decoration: InputDecoration(
          labelText: label,
          hintText: 'Весь период',
          enabled: enabled,
          prefixIcon: const Icon(AppIcons.date_range, size: AppSpacing.iconMd),
          suffixIcon: allowClear && value != null && enabled
              ? IconButton(
                  tooltip: 'Сбросить период',
                  icon: const Icon(AppIcons.close, size: AppSpacing.iconSm),
                  onPressed: () => onChanged(null),
                )
              : null,
        ),
        child: text == null ? null : Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );

    if (!showPresets || presets.isEmpty) return field;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        field,
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            for (final p in presets)
              ChoiceChip(
                label: Text(p.label),
                selected: preset == p,
                onSelected: enabled ? (_) => onChanged(p.resolve(current)) : null,
                visualDensity: VisualDensity.compact,
              ),
          ],
        ),
      ],
    );
  }
}
