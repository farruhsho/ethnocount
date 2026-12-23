import 'package:ethnocount/core/utils/currency_utils.dart';
import 'package:ethnocount/presentation/transfers/widgets/live_receipt_preview.dart'
    show flagForBranchCountry;
import 'package:flutter_test/flutter_test.dart';

/// Веб-сборка не грузит Noto Color Emoji (запасные шрифты только локальные,
/// deploy/web/FALLBACK_FONTS.md): emoji-флаги там рисовались бы «□□».
void main() {
  tearDown(() => CurrencyUtils.debugEmojiFlagsOverride = null);

  group('emoji-флаги поддерживаются (мобильные/десктоп)', () {
    setUp(() => CurrencyUtils.debugEmojiFlagsOverride = true);

    test('flag / display / withFlag / pairFlags', () {
      expect(CurrencyUtils.flag('USD'), '🇺🇸');
      expect(CurrencyUtils.display('USD'), '🇺🇸 USD');
      expect(CurrencyUtils.fullDisplay('RUB'), '🇷🇺 RUB — Российский рубль');
      expect(CurrencyUtils.withFlag('UZS', '1 000 UZS'), '🇺🇿 1 000 UZS');
      expect(CurrencyUtils.pairFlags('USD', 'UZS'), '🇺🇸 → 🇺🇿');
    });

    test('страна филиала — emoji-флаг', () {
      expect(flagForBranchCountry('Узбекистан, Ташкент'), '🇺🇿');
      expect(flagForBranchCountry('Россия'), '🇷🇺');
      expect(flagForBranchCountry(null), '🌐');
      expect(flagForBranchCountry('Марс'), '🌐');
    });
  });

  group('веб: emoji-флагов нет', () {
    setUp(() => CurrencyUtils.debugEmojiFlagsOverride = false);

    test('flag пустой, текстовый знак USDT остаётся', () {
      expect(CurrencyUtils.flag('USD'), '');
      expect(CurrencyUtils.flag('XXX'), '');
      expect(CurrencyUtils.flag('USDT'), '₮');
    });

    test('display / withFlag без висящего пробела', () {
      expect(CurrencyUtils.display('USD'), 'USD');
      expect(CurrencyUtils.fullDisplay('RUB'), 'RUB — Российский рубль');
      expect(CurrencyUtils.withFlag('UZS', '1 000 UZS'), '1 000 UZS');
      expect(CurrencyUtils.display('USDT'), '₮ USDT');
    });

    test('pairFlags пустой, если флага нет хотя бы у одной валюты', () {
      expect(CurrencyUtils.pairFlags('USD', 'UZS'), '');
      expect(CurrencyUtils.pairFlags('USDT', 'USD'), '');
    });

    test('страна филиала — ISO-код, различимый как ключ фильтра', () {
      expect(flagForBranchCountry('Узбекистан, Ташкент'), 'UZ');
      expect(flagForBranchCountry('Россия'), 'RU');
      expect(flagForBranchCountry(null), '•');
    });

    test('ни одна строка не содержит emoji-флагов', () {
      for (final c in CurrencyUtils.supported) {
        expect(CurrencyUtils.isEmojiFlag(CurrencyUtils.display(c)), isFalse,
            reason: c);
      }
    });
  });
}
