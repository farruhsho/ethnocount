import 'package:phone_numbers_parser/phone_numbers_parser.dart';

/// Страны, для которых поле телефона знает местные форматы.
enum PhoneCountry {
  uz('UZ', '998', 'Узбекистан', 'Узбекистана', 9, '8', '+998 XX XXX XX XX'),
  ru('RU', '7', 'Россия', 'России', 10, '8', '+7 XXX XXX XX XX'),
  kz('KZ', '7', 'Казахстан', 'Казахстана', 10, '8', '+7 7XX XXX XX XX'),
  kg('KG', '996', 'Кыргызстан', 'Кыргызстана', 9, '0', '+996 XXX XXX XXX'),
  tj('TJ', '992', 'Таджикистан', 'Таджикистана', 9, '8', '+992 XX XXX XXXX'),
  tr('TR', '90', 'Турция', 'Турции', 10, '0', '+90 5XX XXX XX XX'),
  ae('AE', '971', 'ОАЭ', 'ОАЭ', 9, '0', '+971 5X XXX XXXX'),
  cn('CN', '86', 'Китай', 'Китая', 11, '0', '+86 1XX XXXX XXXX');

  const PhoneCountry(
    this.iso,
    this.dialCode,
    this.name,
    this.nameGenitive,
    this.nsnLength,
    this.trunkPrefix,
    this.mask,
  );

  /// ISO-3166 alpha-2.
  final String iso;

  /// Код страны без «+».
  final String dialCode;

  /// Название по-русски.
  final String name;

  /// Для текстов «Номер для Узбекистана: …».
  final String nameGenitive;

  /// Длина национального (мобильного) номера без кода страны.
  final int nsnLength;

  /// Местный префикс выхода на межгород («8» в РФ/КЗ/УЗ, «0» в КР/ТР/ОАЭ/КНР).
  final String trunkPrefix;

  /// Маска для подсказки и текста ошибки.
  final String mask;

  IsoCode get isoCode => IsoCode.values.byName(iso);

  /// Страна по ISO-коду (регистр не важен), `null` — не из списка.
  static PhoneCountry? fromIso(String? iso) {
    if (iso == null) return null;
    final up = iso.trim().toUpperCase();
    for (final c in values) {
      if (c.iso == up) return c;
    }
    return null;
  }

  /// Страна по базовой валюте филиала (у филиала нет поля «страна»).
  static PhoneCountry? forCurrency(String? currency) {
    switch (currency?.trim().toUpperCase()) {
      case 'UZS':
        return uz;
      case 'RUB':
        return ru;
      case 'KZT':
        return kz;
      case 'KGS':
        return kg;
      case 'TJS':
        return tj;
      case 'TRY':
        return tr;
      case 'AED':
        return ae;
      case 'CNY':
        return cn;
    }
    return null;
  }
}

/// Результат нормализации телефона.
class PhoneNormalization {
  const PhoneNormalization({
    required this.input,
    this.e164,
    this.country,
    this.isoCode,
    this.formatted,
    this.isValid = false,
  });

  /// Исходная строка.
  final String input;

  /// Номер в E.164 (`+998901234567`) — только если номер валиден.
  final String? e164;

  /// Страна номера, если она из [PhoneCountry].
  final PhoneCountry? country;

  /// ISO страны номера (может быть вне [PhoneCountry]).
  final String? isoCode;

  /// Международная запись для показа: `+998 90 123 45 67`.
  final String? formatted;

  /// Длина номера корректна для его страны.
  final bool isValid;

  bool get isEmpty => input.trim().isEmpty;
}

/// Приведение телефонов к E.164 с учётом местных привычек ввода.
///
///  • «8 900 123 45 67» (привычка РФ) → `+79001234567` в любом филиале;
///  • 9 цифр в филиале UZ → `+998…`, в KG → `+996…`, в TJ → `+992…`;
///  • местный формат с префиксом («0555 123 456» в KG, «0532…» в TR,
///    «8 90 123 45 67» в UZ) → международный;
///  • номер без «+», но с кодом страны («998901234567») → `+998…`;
///  • длина проверяется по метаданным libphonenumber (`phone_numbers_parser`).
class PhoneNormalizer {
  PhoneNormalizer._();

  static final RegExp _allowed = RegExp(r'^[\d\s\-()+.\u00A0\u202F]+$');

  static PhoneNormalization normalize(
    String raw, {
    PhoneCountry defaultCountry = PhoneCountry.uz,
  }) {
    final input = raw;
    final trimmed = raw.trim();
    if (trimmed.isEmpty || !_allowed.hasMatch(trimmed)) {
      return PhoneNormalization(input: input);
    }
    var digits = trimmed.replaceAll(RegExp(r'\D'), '');
    var international = trimmed.startsWith('+');
    if (!international && digits.startsWith('00') && digits.length > 4) {
      international = true;
      digits = digits.substring(2);
    }
    if (digits.isEmpty) return PhoneNormalization(input: input);

    final candidate = international ? '+$digits' : _localToInternational(digits, defaultCountry);
    if (candidate == null) return PhoneNormalization(input: input);

    try {
      final p = PhoneNumber.parse(
        candidate,
        callerCountry: candidate.startsWith('+') ? null : defaultCountry.isoCode,
      );
      final valid = p.nsn.isNotEmpty && p.isValidLength();
      return PhoneNormalization(
        input: input,
        e164: valid ? p.international : null,
        country: PhoneCountry.fromIso(p.isoCode.name),
        isoCode: p.isoCode.name,
        formatted: valid ? p.format() : null,
        isValid: valid,
      );
    } on Object {
      return PhoneNormalization(input: input);
    }
  }

  /// Только E.164 или `null`.
  static String? toE164(String raw, {PhoneCountry defaultCountry = PhoneCountry.uz}) =>
      normalize(raw, defaultCountry: defaultCountry).e164;

  static String? _localToInternational(String digits, PhoneCountry def) {
    // Привычка РФ/КЗ: «8» + 10 цифр.
    if (digits.length == 11 && digits.startsWith('8') && def != PhoneCountry.cn) {
      return '+7${digits.substring(1)}';
    }
    // Национальный номер без префикса: 9 цифр в UZ/KG/TJ/AE, 10 в RU/KZ/TR…
    if (digits.length == def.nsnLength) return '+${def.dialCode}$digits';
    // Местный префикс + национальный номер.
    if (digits.length == def.nsnLength + 1 && digits.startsWith(def.trunkPrefix)) {
      return '+${def.dialCode}${digits.substring(1)}';
    }
    // Код страны без «+».
    for (final c in PhoneCountry.values) {
      if (digits.startsWith(c.dialCode) &&
          digits.length == c.dialCode.length + c.nsnLength) {
        return '+$digits';
      }
    }
    // Остальное — на усмотрение libphonenumber относительно страны филиала.
    return digits;
  }
}
