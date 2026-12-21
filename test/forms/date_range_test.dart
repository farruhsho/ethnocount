import 'package:flutter_test/flutter_test.dart';
import 'package:ethnocount/presentation/common/forms/date_range.dart';

void main() {
  group('DateRange — полуинтервал [start, end+1d)', () {
    test('один день включает весь день до 23:59:59.999', () {
      final r = DateRange.day(DateTime(2026, 12, 15, 14, 30));
      expect(r.from, DateTime(2026, 12, 15));
      expect(r.toExclusive, DateTime(2026, 12, 16));
      expect(r.contains(DateTime(2026, 12, 15, 23, 59, 59, 999)), isTrue);
      expect(r.contains(DateTime(2026, 12, 16)), isFalse);
      expect(r.contains(DateTime(2026, 12, 14, 23, 59)), isFalse);
    });
    test('конец месяца и года', () {
      expect(DateRange(DateTime(2026, 12, 1), DateTime(2026, 12, 31)).toExclusive, DateTime(2027, 1, 1));
      expect(DateRange.day(DateTime(2028, 2, 28)).toExclusive, DateTime(2028, 2, 29));
    });
    test('даты в обратном порядке меняются местами', () {
      final r = DateRange(DateTime(2026, 12, 20), DateTime(2026, 12, 1));
      expect(r.start, DateTime(2026, 12, 1));
      expect(r.end, DateTime(2026, 12, 20));
      expect(r.days, 20);
    });
    test('время отбрасывается', () {
      final r = DateRange(DateTime(2026, 12, 1, 18), DateTime(2026, 12, 2, 3));
      expect(r.start, DateTime(2026, 12, 1));
      expect(r.end, DateTime(2026, 12, 2));
    });
    test('toUtcHalfOpen — те же моменты в UTC', () {
      final r = DateRange.day(DateTime(2026, 12, 15));
      final h = r.toUtcHalfOpen();
      expect(h.from.isUtc, isTrue);
      expect(h.toExclusive.isUtc, isTrue);
      expect(h.from, DateTime(2026, 12, 15).toUtc());
      expect(h.toExclusive.difference(h.from), const Duration(days: 1));
      expect(h.from.toIso8601String(), endsWith('Z'));
    });
    test('format', () {
      expect(DateRange.day(DateTime(2026, 12, 21)).format(), '21.12.2026');
      expect(DateRange(DateTime(2026, 12, 1), DateTime(2026, 12, 21)).format(), '01.12.2026 — 21.12.2026');
    });
  });

  group('DateRangePreset', () {
    final now = DateTime(2026, 3, 1, 10, 30); // 1 марта: проверяем переходы через месяц

    test('Сегодня / Вчера', () {
      expect(DateRangePreset.today.resolve(now), DateRange.day(DateTime(2026, 3, 1)));
      expect(DateRangePreset.yesterday.resolve(now), DateRange.day(DateTime(2026, 2, 28)));
    });
    test('7 дней — включая сегодня', () {
      final r = DateRangePreset.last7Days.resolve(now);
      expect(r.start, DateTime(2026, 2, 23));
      expect(r.end, DateTime(2026, 3, 1));
      expect(r.days, 7);
    });
    test('Месяц — с 1-го числа по сегодня', () {
      expect(DateRangePreset.thisMonth.resolve(DateTime(2026, 12, 21)),
          DateRange(DateTime(2026, 12, 1), DateTime(2026, 12, 21)));
    });
    test('Прошлый месяц — целиком, в т.ч. через год', () {
      expect(DateRangePreset.lastMonth.resolve(now), DateRange(DateTime(2026, 2, 1), DateTime(2026, 2, 28)));
      expect(DateRangePreset.lastMonth.resolve(DateTime(2027, 1, 10)),
          DateRange(DateTime(2026, 12, 1), DateTime(2026, 12, 31)));
    });
    test('match распознаёт пресет', () {
      final r = DateRangePreset.yesterday.resolve(now);
      expect(DateRangePreset.match(r, now), DateRangePreset.yesterday);
      expect(DateRangePreset.match(DateRange.day(DateTime(2020)), now), isNull);
      expect(DateRangePreset.match(null, now), isNull);
    });
  });
}
