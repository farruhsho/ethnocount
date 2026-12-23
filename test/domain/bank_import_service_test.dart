import 'package:flutter_test/flutter_test.dart';
import 'package:ethnocount/domain/services/bank_import_service.dart';

void main() {
  group('BankImportService.normalizeCurrency', () {
    test('пусто / null → "" (сервер возьмёт валюту счёта)', () {
      expect(BankImportService.normalizeCurrency(null), '');
      expect(BankImportService.normalizeCurrency(''), '');
      expect(BankImportService.normalizeCurrency('   '), '');
    });

    test('RUR и цифровые коды рубля → RUB', () {
      expect(BankImportService.normalizeCurrency('RUR'), 'RUB');
      expect(BankImportService.normalizeCurrency(' rur '), 'RUB');
      expect(BankImportService.normalizeCurrency('810'), 'RUB');
      expect(BankImportService.normalizeCurrency('643'), 'RUB');
    });

    test('цифровые ISO-коды других валют', () {
      expect(BankImportService.normalizeCurrency('840'), 'USD');
      expect(BankImportService.normalizeCurrency('978'), 'EUR');
      expect(BankImportService.normalizeCurrency('860'), 'UZS');
      expect(BankImportService.normalizeCurrency('398'), 'KZT');
    });

    test('буквенный код приводится к верхнему регистру', () {
      expect(BankImportService.normalizeCurrency('usd'), 'USD');
      expect(BankImportService.normalizeCurrency('UZS'), 'UZS');
    });
  });

  group('BankImportService.parseCsv — валюта', () {
    final service = BankImportService();

    test('без колонки валюты — валюта пустая, а не RUB', () {
      final txs = service.parseCsv(
        'Дата;Сумма;Описание\n'
        '01.12.2026;100,50;Поступление\n',
      );
      expect(txs, hasLength(1));
      expect(txs.single.currency, '');
      expect(txs.single.amount, 100.5);
    });

    test('колонка валюты с RUR / 810 нормализуется в RUB', () {
      final txs = service.parseCsv(
        'Дата;Сумма;Описание;Валюта\n'
        '01.12.2026;100;a;RUR\n'
        '02.12.2026;200;b;810\n'
        '03.12.2026;300;c;\n',
      );
      expect(txs.map((t) => t.currency).toList(), ['RUB', 'RUB', '']);
    });
  });
}
