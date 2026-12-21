import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ethnocount/presentation/approvals/widgets/reason_confirm_dialog.dart';
import 'package:ethnocount/presentation/common/forms/form_kit.dart';

/// Хост с кнопкой, открывающей диалог; результат кладётся в [results].
Widget host(
  List<String?> results, {
  Future<void> Function(String reason)? onConfirm,
  List<String> quickReasons = const <String>[],
}) => MaterialApp(
  theme: ThemeData.dark(useMaterial3: true),
  home: Scaffold(
    body: Builder(
      builder: (context) => Center(
        child: ElevatedButton(
          onPressed: () async {
            results.add(
              await showReasonConfirmDialog(
                context,
                title: 'Удалить сотрудника?',
                consequences: const ['Войти больше не сможет'],
                confirmLabel: 'Удалить',
                destructive: true,
                minLength: 5,
                quickReasons: quickReasons,
                onConfirm: onConfirm,
                errorTitle: 'Сотрудник не удалён',
              ),
            );
          },
          child: const Text('open'),
        ),
      ),
    ),
  ),
);

Future<void> openDialog(WidgetTester tester) async {
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void setWidth(WidgetTester tester, double width, [double height = 900]) {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('пустая причина не проходит, диалог остаётся открытым', (
    tester,
  ) async {
    setWidth(tester, 900);
    final results = <String?>[];
    await tester.pumpWidget(host(results));
    await openDialog(tester);

    expect(find.text('Удалить сотрудника?'), findsOneWidget);
    expect(find.text('•  Войти больше не сможет'), findsOneWidget);

    await tester.tap(find.text('Удалить'));
    await tester.pumpAndSettle();

    expect(find.text('Укажите причину — она попадёт в журнал'), findsOneWidget);
    expect(find.text('Удалить сотрудника?'), findsOneWidget);
    expect(results, isEmpty);
  });

  testWidgets('короткая причина — ошибка с минимальной длиной', (tester) async {
    setWidth(tester, 900);
    final results = <String?>[];
    await tester.pumpWidget(host(results));
    await openDialog(tester);

    await tester.enterText(find.byType(TextFormField), 'abc');
    await tester.tap(find.text('Удалить'));
    await tester.pumpAndSettle();

    expect(find.textContaining('минимум 5'), findsOneWidget);
    expect(results, isEmpty);
  });

  testWidgets('причина обрезается и возвращается', (tester) async {
    setWidth(tester, 900);
    final results = <String?>[];
    await tester.pumpWidget(host(results));
    await openDialog(tester);

    await tester.enterText(find.byType(TextFormField), '  Увольнение  ');
    await tester.tap(find.text('Удалить'));
    await tester.pumpAndSettle();

    expect(find.text('Удалить сотрудника?'), findsNothing);
    expect(results, ['Увольнение']);
  });

  testWidgets('быстрая причина подставляется чипом', (tester) async {
    setWidth(tester, 900);
    final results = <String?>[];
    await tester.pumpWidget(
      host(results, quickReasons: const ['Дубль учётной записи']),
    );
    await openDialog(tester);

    await tester.tap(find.text('Дубль учётной записи'));
    await tester.pump();
    await tester.tap(find.text('Удалить'));
    await tester.pumpAndSettle();

    expect(results, ['Дубль учётной записи']);
  });

  testWidgets('Esc отменяет — результат null', (tester) async {
    setWidth(tester, 900);
    final results = <String?>[];
    await tester.pumpWidget(host(results));
    await openDialog(tester);

    await tester.tap(find.byType(TextFormField));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.text('Удалить сотрудника?'), findsNothing);
    expect(results, [null]);
  });

  testWidgets('ошибка onConfirm показывается в форме, диалог не закрывается', (
    tester,
  ) async {
    setWidth(tester, 900);
    final results = <String?>[];
    var calls = 0;
    await tester.pumpWidget(
      host(
        results,
        onConfirm: (reason) async {
          calls++;
          throw const HumanError(
            message: 'Нет прав на удаление сотрудника.',
            kind: HumanErrorKind.permission,
          );
        },
      ),
    );
    await openDialog(tester);

    await tester.enterText(find.byType(TextFormField), 'Увольнение');
    await tester.tap(find.text('Удалить'));
    await tester.pumpAndSettle();

    expect(calls, 1);
    expect(find.text('Сотрудник не удалён'), findsOneWidget);
    expect(find.text('Нет прав на удаление сотрудника.'), findsOneWidget);
    expect(find.text('Удалить сотрудника?'), findsOneWidget);
    expect(results, isEmpty);
  });

  testWidgets('успешный onConfirm получает причину и закрывает диалог', (
    tester,
  ) async {
    setWidth(tester, 900);
    final results = <String?>[];
    String? got;
    await tester.pumpWidget(
      host(results, onConfirm: (reason) async => got = reason),
    );
    await openDialog(tester);

    await tester.enterText(
      find.byType(TextFormField),
      'Перевод в другой филиал',
    );
    await tester.tap(find.text('Удалить'));
    await tester.pumpAndSettle();

    expect(got, 'Перевод в другой филиал');
    expect(results, ['Перевод в другой филиал']);
  });
}
