import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:ethnocount/app.dart';

void main() {
  test('локаль приложения — ru, поддерживаются ru/en/uz', () {
    expect(kAppLocale, const Locale('ru'));
    expect(
      kSupportedLocales.map((l) => l.languageCode),
      containsAll(<String>['ru', 'en', 'uz']),
    );
    for (final locale in kSupportedLocales) {
      expect(GlobalMaterialLocalizations.delegate.isSupported(locale), isTrue);
      expect(GlobalCupertinoLocalizations.delegate.isSupported(locale), isTrue);
      expect(GlobalWidgetsLocalizations.delegate.isSupported(locale), isTrue);
    }
  });

  test('Intl.defaultLocale = ru → русские месяцы в DateFormat', () async {
    final previous = Intl.defaultLocale;
    addTearDown(() => Intl.defaultLocale = previous);
    await initializeDateFormatting('ru');
    applyAppIntlLocale();
    expect(Intl.defaultLocale, 'ru');
    expect(DateFormat.MMMM().format(DateTime(2026, 12, 1)), 'декабрь');
  });

  testWidgets('Material/Cupertino-локализации на русском, неделя с пн', (
    tester,
  ) async {
    late MaterialLocalizations material;
    late CupertinoLocalizations cupertino;
    await tester.pumpWidget(
      MaterialApp(
        locale: kAppLocale,
        supportedLocales: kSupportedLocales,
        localizationsDelegates: kAppLocalizationsDelegates,
        home: Builder(
          builder: (context) {
            material = MaterialLocalizations.of(context);
            cupertino = CupertinoLocalizations.of(context);
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(material.cancelButtonLabel, 'Отмена');
    // Понедельник — первый день недели в календаре DatePicker.
    expect(material.firstDayOfWeekIndex, 1);
    expect(
      material.formatMonthYear(DateTime(2026, 12, 1)).toLowerCase(),
      contains('декабрь'),
    );
    expect(cupertino.datePickerMinuteSemanticsLabel(5), isNotEmpty);
    expect(cupertino, isA<CupertinoLocalizationRu>());
  });

  testWidgets('showDatePicker рисуется по-русски', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: kAppLocale,
        supportedLocales: kSupportedLocales,
        localizationsDelegates: kAppLocalizationsDelegates,
        home: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showDatePicker(
                context: context,
                initialDate: DateTime(2026, 12, 21),
                firstDate: DateTime(2020),
                lastDate: DateTime(2030),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Отмена'), findsOneWidget);
    expect(find.textContaining('декабрь', findRichText: true), findsWidgets);
  });
}
