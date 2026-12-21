import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ethnocount/presentation/common/forms/form_kit.dart';

const g = '\u202F';

Widget host(Widget child, {GlobalKey<FormState>? formKey}) => MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(
        body: Form(
          key: formKey,
          child: Padding(padding: const EdgeInsets.all(16), child: child),
        ),
      ),
    );

void setWidth(WidgetTester tester, double width, [double height = 900]) {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<void> pressCtrlEnter(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pump();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('MoneyField', () {
    testWidgets('вставка «1 234 567,5» → группировка и Decimal', (tester) async {
      setWidth(tester, 800);
      final ctrl = MoneyEditingController();
      Decimal? last;
      await tester.pumpWidget(host(
        MoneyField(currency: 'USD', controller: ctrl, onChanged: (v) => last = v),
      ));
      await tester.enterText(find.byType(TextFormField), '1 234 567,5');
      await tester.pump();
      expect(ctrl.text, '1${g}234${g}567.5');
      expect(ctrl.decimal, Decimal.parse('1234567.5'));
      expect(last, Decimal.parse('1234567.5'));
      expect(find.text('USD'), findsOneWidget);
    });

    testWidgets('ошибки по-русски у поля; «Макс.» подставляет остаток', (tester) async {
      setWidth(tester, 800);
      final formKey = GlobalKey<FormState>();
      final ctrl = MoneyEditingController();
      await tester.pumpWidget(host(
        MoneyField(currency: 'USD', controller: ctrl, available: Decimal.parse('99.5')),
        formKey: formKey,
      ));
      expect(find.text('Доступно: 99.50\u00A0USD'), findsOneWidget);

      await tester.enterText(find.byType(TextFormField), '100');
      await tester.pump();
      expect(find.text('Недостаточно средств: доступно 99.50\u00A0USD'), findsOneWidget);

      await tester.tap(find.text('Макс.'));
      await tester.pump();
      expect(ctrl.decimal, Decimal.parse('99.5'));
      expect(formKey.currentState!.validate(), isTrue);
    });

    testWidgets('UZS: копейки — ошибка у поля', (tester) async {
      setWidth(tester, 800);
      await tester.pumpWidget(host(const MoneyField(currency: 'UZS')));
      await tester.enterText(find.byType(TextFormField), '100,5');
      await tester.pump();
      expect(find.text('Для UZS копейки не используются'), findsOneWidget);
    });

    testWidgets('MoneyEditingController.decimal = … форматирует', (tester) async {
      final ctrl = MoneyEditingController(value: Decimal.parse('120000000'));
      expect(ctrl.text, '120${g}000${g}000');
      ctrl.decimal = Decimal.parse('0.5');
      expect(ctrl.text, '0.5');
      expect(ctrl.doubleValue, 0.5);
      ctrl.dispose();
    });
  });

  group('RateField', () {
    testWidgets('нотация «1 USD = … UZS», обратный курс, отклонение и галочка', (tester) async {
      setWidth(tester, 800);
      final formKey = GlobalKey<FormState>();
      Rate? rate;
      bool? confirmed;
      await tester.pumpWidget(host(
        RateField(
          from: 'UZS',
          to: 'USD',
          reference: Rate.quoted(from: 'USD', to: 'UZS', value: Decimal.parse('12500')),
          onChanged: (r) => rate = r,
          onConfirmationChanged: (c) => confirmed = c,
        ),
        formKey: formKey,
      ));
      expect(find.text('1 USD = '), findsOneWidget);
      expect(find.text('UZS'), findsOneWidget);

      await tester.enterText(find.byType(TextFormField), '13750');
      await tester.pump();
      expect(rate!.multiplier('UZS', 'USD'), Decimal.parse('0.00007272727272727273'));
      expect(find.textContaining('1 UZS = 0.0000727273 USD'), findsOneWidget);
      expect(find.textContaining('справочник 12${g}500 (+10%)'), findsOneWidget);
      expect(find.textContaining('Курс отличается от справочного'), findsOneWidget);
      expect(formKey.currentState!.validate(), isFalse);

      await tester.tap(find.text('Курс подтверждаю'));
      await tester.pump();
      expect(confirmed, isTrue);
      expect(formKey.currentState!.validate(), isTrue);

      await tester.tap(find.textContaining('Подставить из справочника'));
      await tester.pump();
      expect(rate!.value, Decimal.parse('12500'));
      expect(find.textContaining('Курс отличается от справочного'), findsNothing);
    });

    testWidgets('правка: сырой множитель показывается как «1 RUB = 138 UZS»', (tester) async {
      setWidth(tester, 800);
      await tester.pumpWidget(host(
        RateField(
          from: 'UZS',
          to: 'RUB',
          initialRate: Rate.fromMultiplier(from: 'UZS', to: 'RUB', multiplier: Decimal.parse('0.00724637681')),
        ),
      ));
      expect(find.text('1 RUB = '), findsOneWidget);
      final field = tester.widget<EditableText>(find.byType(EditableText));
      expect(field.controller.text, '138');
      expect(find.textContaining('1 UZS = 0.00724638 RUB'), findsOneWidget);
    });
  });

  group('PhoneField', () {
    testWidgets('UZ: «90 123 45 67» → +998 при потере фокуса', (tester) async {
      setWidth(tester, 800);
      String? value;
      final ctrl = TextEditingController();
      await tester.pumpWidget(host(Column(
        children: [
          PhoneField(controller: ctrl, defaultCountry: PhoneCountry.uz, onChanged: (v) => value = v),
          const TextField(key: Key('other')),
        ],
      )));
      await tester.enterText(find.byType(TextFormField), '90 123 45 67');
      await tester.pump();
      expect(value, '+998901234567');
      await tester.tap(find.byKey(const Key('other')));
      await tester.pump();
      expect(ctrl.text, '+998 90 123 45 67');
      ctrl.dispose();
    });
  });

  group('SearchSelect', () {
    const branches = ['Ташкент', 'Бишкек', 'Москва', 'Алматы', 'Душанбе'];

    testWidgets('поиск, ↓, Enter; «Недавние» сверху', (tester) async {
      setWidth(tester, 900);
      String? picked;
      await tester.pumpWidget(host(
        SearchSelect<String>(
          label: 'Филиал',
          items: branches,
          itemLabel: (s) => s,
          recentItems: const ['Москва'],
          requiredMessage: 'Выберите филиал',
          onChanged: (v) => picked = v,
        ),
      ));
      await tester.tap(find.text('Филиал'));
      await tester.pumpAndSettle();
      expect(find.text('НЕДАВНИЕ'), findsOneWidget);
      // «Москва» — первая в списке (недавние сверху).
      final moscowY = tester.getTopLeft(find.text('Москва').last).dy;
      final tashkentY = tester.getTopLeft(find.text('Ташкент').last).dy;
      expect(moscowY < tashkentY, isTrue);

      await tester.enterText(find.byType(TextField).last, 'ш');
      await tester.pump();
      // «Ташкент», «Бишкек», «Душанбе» содержат «ш» — подсвечен первый.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(picked, 'Бишкек');
      expect(find.text('Бишкек'), findsOneWidget);
    });

    testWidgets('обязательное поле — ошибка «Выберите филиал»', (tester) async {
      setWidth(tester, 900);
      final formKey = GlobalKey<FormState>();
      await tester.pumpWidget(host(
        SearchSelect<String>(
          label: 'Филиал',
          items: branches,
          itemLabel: (s) => s,
          requiredMessage: 'Выберите филиал',
        ),
        formKey: formKey,
      ));
      expect(formKey.currentState!.validate(), isFalse);
      await tester.pump();
      expect(find.text('Выберите филиал'), findsOneWidget);
    });

    testWidgets('недавние сохраняются в SharedPreferences', (tester) async {
      setWidth(tester, 900);
      await tester.pumpWidget(host(
        SearchSelect<String>(
          label: 'Филиал',
          items: branches,
          itemLabel: (s) => s,
          recentKey: 'test_branch',
        ),
      ));
      await tester.tap(find.text('Филиал'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Алматы'));
      await tester.pumpAndSettle();
      expect(await SearchSelect.loadRecent('test_branch'), ['Алматы']);
    });
  });

  group('FormActionBar + шорткаты', () {
    testWidgets('Ctrl+Enter — провести, Esc — отмена', (tester) async {
      setWidth(tester, 1000);
      var submitted = 0;
      var cancelled = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: AppFormLayout(
            actionBar: FormActionBar(
              primaryLabel: 'Провести',
              onPrimary: () => submitted++,
              onSecondary: () => cancelled++,
            ),
            child: const TextField(autofocus: true),
          ),
        ),
      ));
      await tester.pump();
      await pressCtrlEnter(tester);
      expect(submitted, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(cancelled, 1);
    });

    testWidgets('во время отправки шорткаты не срабатывают; причина недоступности видна', (tester) async {
      setWidth(tester, 1000);
      var submitted = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: AppFormLayout(
            actionBar: FormActionBar(
              primaryLabel: 'Провести',
              onPrimary: () => submitted++,
              loading: true,
            ),
            child: const TextField(autofocus: true),
          ),
        ),
      ));
      await tester.pump();
      await pressCtrlEnter(tester);
      expect(submitted, 0);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: AppFormLayout(
            actionBar: const FormActionBar(
              primaryLabel: 'Провести',
              onPrimary: null,
              disabledReason: 'Выберите счёт списания',
            ),
            child: const TextField(),
          ),
        ),
      ));
      expect(find.text('Выберите счёт списания'), findsOneWidget);
    });
  });

  group('showAppForm — контейнер по ширине', () {
    Future<AppFormPresentation?> open(WidgetTester tester, double width) async {
      setWidth(tester, width);
      AppFormPresentation? seen;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showAppForm<void>(
                  context: context,
                  title: 'Новый клиент',
                  builder: (ctx) {
                    seen = AppFormScope.of(ctx);
                    return const AppFormLayout(
                      actionBar: FormActionBar(primaryLabel: 'Сохранить', onPrimary: null),
                      child: Text('поля'),
                    );
                  },
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Новый клиент'), findsOneWidget);
      expect(find.text('Сохранить'), findsOneWidget);
      return seen;
    }

    testWidgets('< 600 — страница', (tester) async {
      expect(await open(tester, 400), AppFormPresentation.page);
      expect(find.byType(AppBar), findsOneWidget);
    });
    testWidgets('600–1199 — диалог', (tester) async {
      expect(await open(tester, 800), AppFormPresentation.dialog);
      expect(find.byType(Dialog), findsOneWidget);
    });
    testWidgets('≥ 1200 — правая панель; Esc закрывает', (tester) async {
      expect(await open(tester, 1400), AppFormPresentation.sidePanel);
      final panel = tester.getRect(find.text('поля'));
      expect(panel.left > 1400 / 2, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Новый клиент'), findsNothing);
    });

    testWidgets('несохранённые изменения — вопрос перед закрытием', (tester) async {
      setWidth(tester, 800);
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () => showAppForm<void>(
                context: context,
                title: 'Правка',
                builder: (_) => const AppFormLayout(
                  isDirty: true,
                  actionBar: FormActionBar(primaryLabel: 'Сохранить', onPrimary: null),
                  child: Text('поля'),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();
      expect(find.text('Отменить изменения?'), findsOneWidget);
      await tester.tap(find.text('Продолжить ввод'));
      await tester.pumpAndSettle();
      expect(find.text('Правка'), findsOneWidget);
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Отменить изменения'));
      await tester.pumpAndSettle();
      expect(find.text('Правка'), findsNothing);
    });
  });

  group('validateAppForm', () {
    testWidgets('прокрутка и фокус к верхнему полю с ошибкой', (tester) async {
      setWidth(tester, 800, 600);
      final formKey = GlobalKey<FormState>();
      final reasonFocus = FocusNode();
      addTearDown(reasonFocus.dispose);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                children: [
                  MoneyField(currency: 'USD', initialValue: Decimal.parse('10')),
                  const SizedBox(height: 1200),
                  ReasonField(focusNode: reasonFocus),
                  const SizedBox(height: 400),
                  const MoneyField(currency: 'UZS', label: 'Вторая сумма'),
                ],
              ),
            ),
          ),
        ),
      ));
      expect(tester.getTopLeft(find.byType(ReasonField)).dy > 600, isTrue);
      final ok = validateAppForm(formKey);
      await tester.pumpAndSettle();
      expect(ok, isFalse);
      expect(reasonFocus.hasFocus, isTrue);
      final y = tester.getTopLeft(find.byType(ReasonField)).dy;
      expect(y >= 0 && y < 600, isTrue);
    });

    testWidgets('без ошибок — true', (tester) async {
      setWidth(tester, 800);
      final formKey = GlobalKey<FormState>();
      await tester.pumpWidget(host(
        MoneyField(currency: 'USD', initialValue: Decimal.parse('10')),
        formKey: formKey,
      ));
      expect(validateAppForm(formKey), isTrue);
    });
  });

  group('confirmMoneyOp', () {
    MoneyOpSummary summary() => MoneyOpSummary(
          lines: [
            MoneySummaryLine.money('Спишем со счёта', Money(Decimal.parse('99.5'), 'USD')),
            MoneySummaryLine.text('Курс', '1 USD = 12 780 UZS'),
            MoneySummaryLine.money('Получатель получит', Money(Decimal.parse('1271610'), 'UZS'), emphasis: true),
          ],
          balances: [
            BalanceChange(
              label: 'Касса USD',
              before: Money(Decimal.parse('1000'), 'USD'),
              after: Money(Decimal.parse('900.5'), 'USD'),
            ),
          ],
          warnings: const ['Сумма выше порога AML — проверьте документы'],
        );

    testWidgets('суммы полностью; ошибка оставляет окно открытым; успех → true', (tester) async {
      setWidth(tester, 900);
      var attempts = 0;
      bool? result;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () async {
                result = await confirmMoneyOp(
                  context,
                  title: 'Провести перевод?',
                  summary: summary(),
                  onConfirm: () async {
                    attempts++;
                    if (attempts == 1) {
                      throw Exception('ClientException: Failed host lookup');
                    }
                  },
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('99.50\u00A0USD'), findsOneWidget);
      expect(find.text('1${g}271${g}610\u00A0UZS'), findsOneWidget);
      expect(find.text('(\u221299.50\u00A0USD)'), findsOneWidget);
      expect(find.textContaining('AML'), findsOneWidget);

      await tester.tap(find.text('Провести'));
      await tester.pumpAndSettle();
      expect(find.text('Операция не проведена'), findsOneWidget);
      expect(find.textContaining('Нет связи с сервером'), findsOneWidget);
      expect(result, isNull);

      await tester.tap(find.text('Провести'));
      await tester.pumpAndSettle();
      expect(result, isTrue);
      expect(find.text('Провести перевод?'), findsNothing);
    });

    testWidgets('«Назад» → false', (tester) async {
      setWidth(tester, 900);
      bool? result;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () async {
                result = await confirmMoneyOp(context, title: 'Провести?', summary: summary());
              },
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Назад'));
      await tester.pumpAndSettle();
      expect(result, isFalse);
    });
  });

  group('DateRangeField', () {
    testWidgets('пресет «Вчера» и календарь на русском', (tester) async {
      setWidth(tester, 900);
      DateRange? value;
      final now = DateTime(2026, 12, 21, 12);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => DateRangeField(
              value: value,
              now: () => now,
              onChanged: (v) => setState(() => value = v),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('Вчера'));
      await tester.pump();
      expect(value, DateRange.day(DateTime(2026, 12, 20)));
      expect(find.text('Вчера · 20.12.2026'), findsOneWidget);
      expect(value!.toHalfOpen().toExclusive, DateTime(2026, 12, 21));

      await tester.tap(find.text('Вчера · 20.12.2026'));
      await tester.pumpAndSettle();
      expect(find.text('Выберите период'), findsOneWidget);
      expect(find.textContaining('декабр'), findsWidgets);
    });
  });

  group('ReasonField', () {
    testWidgets('чип-шаблон подставляет причину', (tester) async {
      setWidth(tester, 800);
      final formKey = GlobalKey<FormState>();
      final ctrl = TextEditingController();
      await tester.pumpWidget(host(
        ReasonField(controller: ctrl, quickReasons: const ['Ошибка в сумме']),
        formKey: formKey,
      ));
      expect(formKey.currentState!.validate(), isFalse);
      await tester.tap(find.text('Ошибка в сумме'));
      await tester.pump();
      expect(ctrl.text, 'Ошибка в сумме');
      expect(formKey.currentState!.validate(), isTrue);
      ctrl.dispose();
    });
  });

  group('FormErrorBanner', () {
    testWidgets('сырой текст скрыт под «Подробнее»', (tester) async {
      setWidth(tester, 800);
      await tester.pumpWidget(host(
        const FormErrorBanner(error: 'ClientException: Failed host lookup: api.example'),
      ));
      expect(find.textContaining('Нет связи с сервером'), findsOneWidget);
      expect(find.textContaining('Failed host lookup'), findsNothing);
      await tester.tap(find.text('Подробнее'));
      await tester.pump();
      expect(find.textContaining('Failed host lookup'), findsOneWidget);
    });
  });
}
