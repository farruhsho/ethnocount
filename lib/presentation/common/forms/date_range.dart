import 'package:intl/intl.dart';

/// Период из целых дней `[start .. end]` (обе даты включительно, местное
/// время). Для запросов к серверу превращается в полуинтервал
/// `[start 00:00, end+1d 00:00)` — тогда последний день попадает целиком
/// (сейчас `lte <полночь>` его отрезает, forms_money.md §1.9).
class DateRange {
  DateRange(DateTime start, DateTime end)
      : start = _day(start.isAfter(end) ? end : start),
        end = _day(start.isAfter(end) ? start : end);

  /// Один день.
  DateRange.day(DateTime day) : this(day, day);

  final DateTime start;
  final DateTime end;

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Начало периода: `start` 00:00 местного времени.
  DateTime get from => start;

  /// Конец периода, не включая: 00:00 дня, следующего за `end`.
  /// Через конструктор с днём + 1 — корректно на переходе на летнее время.
  DateTime get toExclusive => DateTime(end.year, end.month, end.day + 1);

  /// Полуинтервал `[from, toExclusive)` в местном времени.
  ({DateTime from, DateTime toExclusive}) toHalfOpen() =>
      (from: from, toExclusive: toExclusive);

  /// Полуинтервал в UTC — для фильтров `gte`/`lt` по `timestamptz`.
  /// Используйте `toIso8601String()` у результата: в нём будет «Z».
  ({DateTime from, DateTime toExclusive}) toUtcHalfOpen() =>
      (from: from.toUtc(), toExclusive: toExclusive.toUtc());

  /// Попадает ли момент [t] в период (сравнение в местном времени).
  bool contains(DateTime t) {
    final local = t.toLocal();
    return !local.isBefore(from) && local.isBefore(toExclusive);
  }

  /// Число дней в периоде.
  int get days => DateTime.utc(end.year, end.month, end.day)
          .difference(DateTime.utc(start.year, start.month, start.day))
          .inDays +
      1;

  /// «01.12.2026 — 21.12.2026» или «21.12.2026» для одного дня.
  String format() {
    final f = DateFormat('dd.MM.yyyy');
    if (start == end) return f.format(start);
    return '${f.format(start)} — ${f.format(end)}';
  }

  @override
  bool operator ==(Object other) =>
      other is DateRange && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'DateRange(${format()})';
}

/// Быстрые периоды для фильтров.
enum DateRangePreset {
  today('Сегодня'),
  yesterday('Вчера'),
  last7Days('7 дней'),
  thisMonth('Месяц'),
  lastMonth('Прошлый месяц');

  const DateRangePreset(this.label);

  final String label;

  /// Период пресета относительно [now] (по умолчанию — сейчас).
  DateRange resolve([DateTime? now]) {
    final n = now ?? DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    switch (this) {
      case DateRangePreset.today:
        return DateRange.day(today);
      case DateRangePreset.yesterday:
        return DateRange.day(DateTime(n.year, n.month, n.day - 1));
      case DateRangePreset.last7Days:
        return DateRange(DateTime(n.year, n.month, n.day - 6), today);
      case DateRangePreset.thisMonth:
        return DateRange(DateTime(n.year, n.month, 1), today);
      case DateRangePreset.lastMonth:
        return DateRange(
          DateTime(n.year, n.month - 1, 1),
          DateTime(n.year, n.month, 0),
        );
    }
  }

  /// Какой пресет совпадает с [range] (или `null`).
  static DateRangePreset? match(DateRange? range, [DateTime? now]) {
    if (range == null) return null;
    for (final p in values) {
      if (p.resolve(now) == range) return p;
    }
    return null;
  }
}
