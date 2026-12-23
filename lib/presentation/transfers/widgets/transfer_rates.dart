import 'package:ethnocount/core/di/injection.dart';
import 'package:ethnocount/core/money/money.dart';
import 'package:ethnocount/domain/entities/exchange_rate.dart';
import 'package:ethnocount/domain/repositories/exchange_rate_repository.dart';

/// Курсы из справочника для форм переводов.
///
/// Справочник хранит множитель «from → to» (`exchange_rates.rate`); пара
/// может быть записана в любую сторону. Здесь — общий поиск «прямо, иначе
/// обратная пара», чтобы формы не дублировали его.
class TransferRates {
  TransferRates._();

  /// Котировка пары [from]/[to] из справочника (для `RateField.reference`)
  /// или `null`, если пары нет / одна валюта / ошибка сети.
  static Future<Rate?> reference(String from, String to) async {
    final f = from.trim().toUpperCase();
    final t = to.trim().toUpperCase();
    if (f.isEmpty || t.isEmpty || f == t) return null;
    final direct = await _latest(f, t);
    if (direct != null) {
      return Rate.fromMultiplierDouble(from: f, to: t, multiplier: direct.rate);
    }
    final inverse = await _latest(t, f);
    if (inverse != null) {
      return Rate.fromMultiplierDouble(from: t, to: f, multiplier: inverse.rate);
    }
    return null;
  }

  /// Множитель «[from] → [to]» (как `private.fx_rate` на сервере) или
  /// `null`, если пары нет. Для одной валюты — 1.
  static Future<Decimal?> multiplier(String from, String to) async {
    final f = from.trim().toUpperCase();
    final t = to.trim().toUpperCase();
    if (f.isEmpty || t.isEmpty) return null;
    if (f == t) return Decimal.one;
    final rate = await reference(f, t);
    return rate?.multiplier(f, t);
  }

  static Future<ExchangeRate?> _latest(String from, String to) async {
    try {
      final res = await sl<ExchangeRateRepository>().getLatestRate(from, to);
      final rate = res.fold((_) => null, (v) => v);
      if (rate == null || !rate.rate.isFinite || rate.rate <= 0) return null;
      return rate;
    } catch (_) {
      return null;
    }
  }
}
