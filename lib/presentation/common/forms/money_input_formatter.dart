import 'package:flutter/services.dart';

import 'package:ethnocount/core/money/money.dart';

/// Форматер поля суммы: группирует разряды на лету и не сбивает курсор.
///
/// Поведение (forms_money.md §3.2 MoneyField, oss.md §2.3):
///  • «,» и «.» с клавиатуры — десятичный разделитель (в поле всегда «.»);
///    второй разделитель не вводится;
///  • разряды разделяются узким неразрывным пробелом U+202F на лету;
///  • курсор остаётся после той же цифры, что и до форматирования;
///    Backspace по пробелу-разделителю удаляет цифру перед ним;
///  • вставка «1 234 567,89 ₽», «1,234.56», «12 500,00 сум» нормализуется;
///    вставка мусора игнорируется;
///  • при наборе нельзя превысить [maxFractionDigits] знаков после точки и
///    [maxIntegerDigits] цифр целой части; вставку не обрезаем (лишние знаки
///    покажет валидатор поля, а не молча съест форматер);
///  • ведущие нули убираются («05» → «5»), «.5» → «0.5»;
///  • минус — только если [allowNegative] и только первым символом.
class MoneyInputFormatter extends TextInputFormatter {
  MoneyInputFormatter({
    this.maxFractionDigits,
    this.allowNegative = false,
    this.maxIntegerDigits = 13,
  }) : assert(maxFractionDigits == null || maxFractionDigits >= 0);

  /// Лимит знаков после точки при наборе. `null` — без лимита.
  final int? maxFractionDigits;
  final bool allowNegative;

  /// Лимит цифр целой части при наборе (13 — это 1 000 000 000 000).
  final int maxIntegerDigits;

  static const String _group = MoneyFormat.groupSeparator;
  static const String _dot = MoneyFormat.decimalSeparator;

  static bool _isDigit(String ch) {
    final c = ch.codeUnitAt(0);
    return c >= 0x30 && c <= 0x39;
  }

  static bool _isSpace(String ch) =>
      ch == _group ||
      ch == ' ' ||
      ch == '\u00A0' ||
      ch == '\u2009' ||
      ch == '\u2007' ||
      ch == '\u200B';

  static bool _isMinus(String ch) => ch == '-' || ch == '\u2212';

  static final RegExp _allSpaces = RegExp('[\\s\u00A0\u2007\u2009\u202F\u200B]');

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final oldText = oldValue.text;
    var text = newValue.text;
    if (text == oldText) return newValue;
    if (text.isEmpty) {
      return const TextEditingValue(selection: TextSelection.collapsed(offset: 0));
    }

    // ── 1. Что изменилось: общий префикс/суффикс ──
    var prefix = 0;
    final minLen = oldText.length < text.length ? oldText.length : text.length;
    while (prefix < minLen && oldText[prefix] == text[prefix]) {
      prefix++;
    }
    var suffix = 0;
    while (suffix < minLen - prefix &&
        oldText[oldText.length - 1 - suffix] == text[text.length - 1 - suffix]) {
      suffix++;
    }
    final removed = oldText.substring(prefix, oldText.length - suffix);
    final inserted = text.substring(prefix, text.length - suffix);

    var cursor = newValue.selection.isValid
        ? newValue.selection.extentOffset.clamp(0, text.length)
        : text.length;
    var typing = false;

    if (inserted.isEmpty) {
      // ── 2. Удаление разделителя разрядов: удаляем соседнюю цифру ──
      if (removed.length == 1 && _isSpace(removed)) {
        final oldCursor = oldValue.selection.isValid
            ? oldValue.selection.extentOffset
            : oldText.length;
        final backspace = oldCursor == prefix + 1;
        if (backspace && prefix > 0) {
          text = text.substring(0, prefix - 1) + text.substring(prefix);
          cursor = prefix - 1;
        } else if (!backspace && prefix < text.length) {
          text = text.substring(0, prefix) + text.substring(prefix + 1);
          cursor = prefix;
        }
      }
    } else if (inserted.length == 1) {
      // ── 3. Набор одного символа ──
      final ch = inserted;
      final before = text.substring(0, prefix);
      final after = text.substring(prefix + 1);
      if (_isDigit(ch)) {
        typing = true;
      } else if (ch == '.' || ch == ',' || ch == '\u066B') {
        if (before.contains(_dot) || after.contains(_dot)) return oldValue;
        text = '$before$_dot$after';
        typing = true;
      } else if (_isMinus(ch)) {
        final rest = '$before$after';
        if (!allowNegative || before.trim().isNotEmpty || rest.startsWith('-')) {
          return oldValue;
        }
        text = '-$rest';
        cursor = 1;
      } else {
        // Буквы, пробелы и прочее с клавиатуры — игнорируем.
        return oldValue;
      }
    } else {
      // ── 4. Вставка / автозамена нескольких символов ──
      final compact = inserted.replaceAll(_allSpaces, '');
      String segment;
      if (compact.isNotEmpty && RegExp(r'^\d+$').hasMatch(compact)) {
        segment = compact;
      } else {
        final norm = MoneyParser.normalize(inserted);
        if (norm == null) return oldValue;
        segment = norm;
        if (segment.startsWith('-') && prefix > 0) return oldValue;
      }
      final before = text.substring(0, prefix);
      final after = text.substring(text.length - suffix);
      text = '$before$segment$after';
      cursor = prefix + segment.length;
    }

    // ── 5. Канонизация: только цифры, одна точка, минус первым ──
    final raw = StringBuffer();
    var rawCursor = 0;
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      final keep = _isDigit(ch) || ch == _dot || (_isMinus(ch) && raw.isEmpty);
      if (keep) {
        raw.write(_isMinus(ch) ? '-' : ch);
        if (i < cursor) rawCursor++;
      } else if (_isSpace(ch)) {
        continue;
      } else {
        return oldValue;
      }
    }
    var s = raw.toString();
    if (_dot.allMatches(s).length > 1) return oldValue;

    final sign = s.startsWith('-') ? '-' : '';
    var body = s.substring(sign.length);
    var bodyCursor = rawCursor - sign.length;
    if (bodyCursor < 0) bodyCursor = 0;

    final dotIndex = body.indexOf(_dot);
    var intPart = dotIndex < 0 ? body : body.substring(0, dotIndex);
    final frac = dotIndex < 0 ? '' : body.substring(dotIndex + 1);
    final hasDot = dotIndex >= 0;

    // ── 6. Ведущие нули и «.5» → «0.5» ──
    while (intPart.length > 1 && intPart.startsWith('0')) {
      intPart = intPart.substring(1);
      if (bodyCursor > 0) bodyCursor--;
    }
    if (hasDot && intPart.isEmpty) {
      intPart = '0';
      bodyCursor++;
    }

    // ── 7. Лимиты при наборе (сравниваем с тем, что было, чтобы после
    // вставки «лишнего» можно было править другие разряды) ──
    if (typing) {
      final maxFrac = maxFractionDigits;
      final oldDot = oldText.indexOf(_dot);
      final oldFrac = oldDot < 0 ? 0 : oldText.length - oldDot - 1;
      final oldInt = (oldDot < 0 ? oldText : oldText.substring(0, oldDot))
          .split('')
          .where(_isDigit)
          .length;
      if (maxFrac != null && frac.length > maxFrac && frac.length > oldFrac) {
        return oldValue;
      }
      if (intPart.length > maxIntegerDigits && intPart.length > oldInt) {
        return oldValue;
      }
    }

    // ── 8. Сборка и курсор ──
    final out = StringBuffer(sign)..write(MoneyFormat.group(intPart));
    if (hasDot) out.write('$_dot$frac');
    final formatted = out.toString();
    if (formatted == '-' && sign.isNotEmpty && intPart.isEmpty) {
      return const TextEditingValue(
        text: '-',
        selection: TextSelection.collapsed(offset: 1),
      );
    }

    final target = sign.length + bodyCursor;
    var pos = 0;
    var count = 0;
    while (count < target && pos < formatted.length) {
      if (formatted[pos] != _group) count++;
      pos++;
    }

    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: pos),
    );
  }
}
