import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ethnocount/presentation/common/forms/money_input_formatter.dart';

const g = '\u202F';

/// Текст с курсором «|», разделитель разрядов показан как «_».
String show(TextEditingValue v) {
  final t = v.text;
  final c = v.selection.extentOffset.clamp(0, t.length);
  return '${t.substring(0, c)}|${t.substring(c)}'.replaceAll(g, '_');
}

/// Обратное к [show]: «1_234|.5» → значение с курсором.
TextEditingValue parse(String s) {
  final c = s.indexOf('|');
  final text = s.replaceAll('|', '').replaceAll('_', g);
  return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: c));
}

TextEditingValue typeChar(TextInputFormatter f, TextEditingValue old, String ch) {
  final valid = old.selection.isValid;
  final s = valid ? old.selection.start : old.text.length;
  final e = valid ? old.selection.end : old.text.length;
  final text = old.text.replaceRange(s, e, ch);
  return f.formatEditUpdate(
    old,
    TextEditingValue(text: text, selection: TextSelection.collapsed(offset: s + ch.length)),
  );
}

TextEditingValue typeAll(TextInputFormatter f, String chars, {TextEditingValue? from}) {
  var v = from ?? const TextEditingValue();
  for (final ch in chars.split('')) {
    v = typeChar(f, v, ch);
  }
  return v;
}

TextEditingValue backspace(TextInputFormatter f, TextEditingValue old) {
  final c = old.selection.extentOffset;
  if (c == 0) return old;
  final text = old.text.substring(0, c - 1) + old.text.substring(c);
  return f.formatEditUpdate(
    old,
    TextEditingValue(text: text, selection: TextSelection.collapsed(offset: c - 1)),
  );
}

TextEditingValue deleteForward(TextInputFormatter f, TextEditingValue old) {
  final c = old.selection.extentOffset;
  if (c >= old.text.length) return old;
  final text = old.text.substring(0, c) + old.text.substring(c + 1);
  return f.formatEditUpdate(
    old,
    TextEditingValue(text: text, selection: TextSelection.collapsed(offset: c)),
  );
}

TextEditingValue paste(TextInputFormatter f, TextEditingValue old, String clip) =>
    typeChar(f, old, clip);

void main() {
  group('Группировка на лету', () {
    final f = MoneyInputFormatter(maxFractionDigits: 2);

    test('набор 1234567 → 1 234 567, курсор в конце', () {
      expect(show(typeAll(f, '1234567')), '1_234_567|');
    });
    test('после каждой цифры курсор остаётся в конце', () {
      var v = const TextEditingValue();
      const steps = ['1|', '12|', '123|', '1_234|', '12_345|', '123_456|', '1_234_567|'];
      for (var i = 0; i < steps.length; i++) {
        v = typeChar(f, v, '${i + 1}');
        expect(show(v), steps[i]);
      }
    });
    test('копейки: «,» с клавиатуры становится «.»', () {
      expect(show(typeAll(f, '1234,56')), '1_234.56|');
    });
    test('«.5» → «0.5»', () {
      expect(show(typeAll(f, '.5')), '0.5|');
    });
    test('ведущие нули убираются', () {
      expect(show(typeAll(f, '0005')), '5|');
      expect(show(typeAll(f, '0,5')), '0.5|');
    });
  });

  group('Позиция курсора при правке в середине', () {
    final f = MoneyInputFormatter(maxFractionDigits: 2);

    test('вставка цифры после первой цифры', () {
      // 1|_234 + «5» → 15|_234
      expect(show(typeChar(f, parse('1|_234'), '5')), '15|_234');
    });
    test('вставка цифры, создающая новую группу', () {
      // 12|3_456 + «9» → 1_29|3_456
      expect(show(typeChar(f, parse('12|3_456'), '9')), '1_29|3_456');
    });
    test('удаление цифры, схлопывающее группу', () {
      // 1_2|34 ⌫ → 1|34
      expect(show(backspace(f, parse('1_2|34'))), '1|34');
    });
    test('Backspace по разделителю удаляет цифру перед ним', () {
      // 1_|234 ⌫ → |234
      expect(show(backspace(f, parse('1_|234'))), '|234');
      // 12_345_|678 ⌫ → 1_234_|678
      expect(show(backspace(f, parse('12_345_|678'))), '1_234|_678');
    });
    test('Delete по разделителю удаляет цифру после него', () {
      // 1|_234 Del → 1|34
      expect(show(deleteForward(f, parse('1|_234'))), '1|34');
    });
    test('курсор в начале остаётся в начале', () {
      expect(show(typeChar(f, parse('|234'), '1')), '1|_234');
    });
  });

  group('Ограничения при наборе', () {
    test('третий знак после точки для USD не вводится', () {
      final f = MoneyInputFormatter(maxFractionDigits: 2);
      expect(show(typeAll(f, '12.345')), '12.34|');
    });
    test('второй разделитель не вводится', () {
      final f = MoneyInputFormatter(maxFractionDigits: 2);
      expect(show(typeAll(f, '1.2.3')), '1.23|');
      expect(show(typeAll(f, '1,2,')), '1.2|');
    });
    test('буквы и пробелы игнорируются', () {
      final f = MoneyInputFormatter();
      expect(show(typeAll(f, '1a2 3b')), '123|');
    });
    test('не больше 13 цифр в целой части', () {
      final f = MoneyInputFormatter();
      expect(show(typeAll(f, '12345678901234')), '1_234_567_890_123|');
    });
    test('минус — только если разрешён и только первым', () {
      expect(show(typeAll(MoneyInputFormatter(), '-5')), '5|');
      final neg = MoneyInputFormatter(allowNegative: true);
      expect(show(typeAll(neg, '-1234')), '-1_234|');
      expect(show(typeAll(neg, '12-3')), '123|');
    });
    test('без лимита точности (UZS) разделитель вводится — ошибку покажет валидатор', () {
      final f = MoneyInputFormatter();
      expect(show(typeAll(f, '100,5')), '100.5|');
    });
  });

  group('Вставка из буфера', () {
    final f = MoneyInputFormatter(maxFractionDigits: 2);

    test('«1 234 567,89 ₽» → 1 234 567.89', () {
      expect(show(paste(f, const TextEditingValue(), '1 234 567,89 ₽')), '1_234_567.89|');
    });
    test('«1,234.56» → 1 234.56', () {
      expect(show(paste(f, const TextEditingValue(), '1,234.56')), '1_234.56|');
    });
    test('«12 500,00 сум» → 12 500.00', () {
      expect(show(paste(f, const TextEditingValue(), '12 500,00 сум')), '12_500.00|');
    });
    test('NBSP-группы', () {
      expect(show(paste(f, const TextEditingValue(), '1\u00A0000\u00A0000')), '1_000_000|');
    });
    test('мусор не вставляется', () {
      final old = parse('12|');
      expect(show(paste(f, old, 'abc')), '12|');
    });
    test('вставка в середину', () {
      expect(show(paste(f, parse('1|5'), '234')), '12_34|5');
    });
    test('лишние знаки при вставке не обрезаются молча', () {
      expect(show(paste(f, const TextEditingValue(), '1.2345')), '1.2345|');
    });
    test('выделить всё и напечатать — замена', () {
      const old = TextEditingValue(
        text: '1${g}234',
        selection: TextSelection(baseOffset: 0, extentOffset: 5),
      );
      expect(show(typeChar(f, old, '7')), '7|');
    });
  });
}
