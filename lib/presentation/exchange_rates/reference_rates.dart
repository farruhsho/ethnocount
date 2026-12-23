import 'package:ethnocount/core/di/injection.dart';
import 'package:ethnocount/core/money/money.dart';
import 'package:ethnocount/domain/entities/exchange_rate.dart';
import 'package:ethnocount/domain/repositories/exchange_rate_repository.dart';

/// Справочный курс пары — ровно так, как его берёт сервер
/// (`private.fx_rate`, миграция 007): последняя запись `from → to`, а если
/// её нет — последняя обратная запись `to → from` (множитель `1 / rate`).
class ReferenceRate {
  const ReferenceRate({
    required this.from,
    required this.to,
    required this.record,
  });

  /// Направление, для которого запрошен курс.
  final String from;
  final String to;

  /// Запись справочника, из которой взят курс.
  final ExchangeRate record;

  /// `true` — запись обратного направления (`to → from`).
  bool get isInverse => record.fromCurrency != from;

  /// Множитель `from → to`, как его считает сервер (double-арифметика
  /// `rate` или `1.0 / rate`). Нужен там, где сервер сверяет итог
  /// с допуском 0.01 (сумма покупки в валюте расчёта).
  Decimal get serverMultiplier {
    final m = isInverse ? 1.0 / record.rate : record.rate;
    return Decimal.parse(m.toString());
  }

  /// Котировка в нотации проекта («1 USD = 12 780 UZS») для `RateField`.
  Rate get rate => Rate.fromMultiplierDouble(
        from: record.fromCurrency,
        to: record.toCurrency,
        multiplier: record.rate,
      );

  DateTime get effectiveAt => record.effectiveAt;
}

/// Поиск справочных курсов для форм (конвертация клиента, покупка,
/// перемещение между счетами, установка курса).
class ReferenceRates {
  ReferenceRates([ExchangeRateRepository? repository])
      : _repository = repository ?? sl<ExchangeRateRepository>();

  final ExchangeRateRepository _repository;
  final Map<String, ReferenceRate?> _cache = {};

  /// Курс `from → to` из справочника или `null`, если пары нет.
  /// Ошибки сети не пробрасываются: справочник — подсказка, а не условие.
  Future<ReferenceRate?> lookup(String from, String to, {bool refresh = false}) async {
    final f = from.trim().toUpperCase();
    final t = to.trim().toUpperCase();
    if (f.isEmpty || t.isEmpty || f == t) return null;
    final key = '$f>$t';
    if (!refresh && _cache.containsKey(key)) return _cache[key];

    ReferenceRate? result;
    final direct = await _repository.getLatestRate(f, t);
    final directRate = direct.fold((_) => null, (r) => r);
    if (directRate != null && directRate.rate > 0) {
      result = ReferenceRate(from: f, to: t, record: directRate);
    } else {
      final inverse = await _repository.getLatestRate(t, f);
      final inverseRate = inverse.fold((_) => null, (r) => r);
      if (inverseRate != null && inverseRate.rate > 0) {
        result = ReferenceRate(from: f, to: t, record: inverseRate);
      }
    }
    _cache[key] = result;
    return result;
  }

  /// Последние записи по обоим направлениям пары (для формы установки курса).
  Future<({ExchangeRate? direct, ExchangeRate? inverse})> latestBoth(
    String from,
    String to,
  ) async {
    final f = from.trim().toUpperCase();
    final t = to.trim().toUpperCase();
    final direct = await _repository.getLatestRate(f, t);
    final inverse = await _repository.getLatestRate(t, f);
    return (
      direct: direct.fold((_) => null, (r) => r),
      inverse: inverse.fold((_) => null, (r) => r),
    );
  }

  /// То же, что [lookup], но по уже загруженному списку записей.
  static ReferenceRate? fromList(Iterable<ExchangeRate> rates, String from, String to) {
    final f = from.trim().toUpperCase();
    final t = to.trim().toUpperCase();
    if (f == t) return null;
    ExchangeRate? latest(String a, String b) {
      ExchangeRate? best;
      for (final r in rates) {
        if (r.fromCurrency != a || r.toCurrency != b || r.rate <= 0) continue;
        if (best == null || r.effectiveAt.isAfter(best.effectiveAt)) best = r;
      }
      return best;
    }

    final direct = latest(f, t);
    if (direct != null) return ReferenceRate(from: f, to: t, record: direct);
    final inverse = latest(t, f);
    if (inverse != null) return ReferenceRate(from: f, to: t, record: inverse);
    return null;
  }
}
