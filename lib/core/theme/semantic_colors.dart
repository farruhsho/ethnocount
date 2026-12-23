import 'package:flutter/material.dart';

import 'package:ethnocount/core/constants/app_colors.dart';

/// Цвета денежных сумм (ThemeExtension), свои для тёмной и светлой темы.
///
/// Правило проекта: знак суммы определяет цвет напрямую, БЕЗ инверсии
/// (в т. ч. сальдо партнёров): `> 0` → [income], `< 0` → [expense],
/// `0` → [neutral]. Цвет никогда не единственный носитель смысла — рядом
/// всегда знак `+`/`−` и/или иконка.
///
/// Все текстовые цвета проходят WCAG AA (≥ 4.5:1) на карточке и на своём
/// контейнере (проверяется в `test/core/theme_color_scheme_test.dart`).
@immutable
class MoneyColors extends ThemeExtension<MoneyColors> {
  const MoneyColors({
    required this.income,
    required this.incomeContainer,
    required this.expense,
    required this.expenseContainer,
    required this.neutral,
    required this.transit,
  });

  /// Поступление / положительное сальдо (текст, иконка).
  final Color income;

  /// Подложка чипа/плашки поступления (текст на ней — [income]).
  final Color incomeContainer;

  /// Расход / отрицательное сальдо (текст, иконка).
  final Color expense;

  /// Подложка чипа/плашки расхода (текст на ней — [expense]).
  final Color expenseContainer;

  /// Нулевая сумма, «без движения».
  final Color neutral;

  /// Деньги в пути / внутреннее перемещение между своими счетами.
  final Color transit;

  static const MoneyColors dark = MoneyColors(
    income: AppColors.income, // 7.03:1 на darkCard
    incomeContainer: AppColors.darkSuccessContainer,
    expense: AppColors.expense, // 4.77:1 на darkCard
    expenseContainer: AppColors.darkExpenseContainer,
    neutral: AppColors.darkTextSecondary,
    transit: AppColors.secondaryLight, // 6.33:1 на darkCard
  );

  static const MoneyColors light = MoneyColors(
    income: AppColors.lightSuccessText,
    incomeContainer: AppColors.lightSuccessContainer,
    expense: AppColors.lightErrorText,
    expenseContainer: AppColors.lightExpenseContainer,
    neutral: AppColors.lightTextSecondary,
    transit: AppColors.lightSecondaryText,
  );

  /// Расширение из текущей темы; если тема собрана без него — дефолт по
  /// яркости (виджеты не падают в тестах с голым `ThemeData`).
  static MoneyColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<MoneyColors>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  /// Цвет текста суммы по её знаку (без инверсии).
  Color forAmount(num amount) {
    if (amount > 0) return income;
    if (amount < 0) return expense;
    return neutral;
  }

  /// Цвет подложки по знаку суммы; для нуля — прозрачный.
  Color containerForAmount(num amount) {
    if (amount > 0) return incomeContainer;
    if (amount < 0) return expenseContainer;
    return Colors.transparent;
  }

  @override
  MoneyColors copyWith({
    Color? income,
    Color? incomeContainer,
    Color? expense,
    Color? expenseContainer,
    Color? neutral,
    Color? transit,
  }) {
    return MoneyColors(
      income: income ?? this.income,
      incomeContainer: incomeContainer ?? this.incomeContainer,
      expense: expense ?? this.expense,
      expenseContainer: expenseContainer ?? this.expenseContainer,
      neutral: neutral ?? this.neutral,
      transit: transit ?? this.transit,
    );
  }

  @override
  MoneyColors lerp(ThemeExtension<MoneyColors>? other, double t) {
    if (other is! MoneyColors) return this;
    return MoneyColors(
      income: Color.lerp(income, other.income, t)!,
      incomeContainer: Color.lerp(incomeContainer, other.incomeContainer, t)!,
      expense: Color.lerp(expense, other.expense, t)!,
      expenseContainer: Color.lerp(
        expenseContainer,
        other.expenseContainer,
        t,
      )!,
      neutral: Color.lerp(neutral, other.neutral, t)!,
      transit: Color.lerp(transit, other.transit, t)!,
    );
  }
}

/// Семантические цвета, которых нет в `ColorScheme` (ThemeExtension).
///
/// * [accentText] — primary как цвет ТЕКСТА/иконок/фокуса. В тёмной теме это
///   сам primary `#00D1A0`; в светлой — `#007F63`, т. к. `#00D1A0` на белом
///   даёт 1.98:1. Заливки (кнопки, FAB, чекбоксы) остаются `scheme.primary`.
/// * success / warning / info и их контейнеры. Текст на контейнере рисуется
///   тем же цветом, что и сам статус (контраст ≥ 4.5:1 проверен тестом).
@immutable
class SemanticColors extends ThemeExtension<SemanticColors> {
  const SemanticColors({
    required this.accentText,
    required this.success,
    required this.successContainer,
    required this.warning,
    required this.warningContainer,
    required this.info,
    required this.infoContainer,
  });

  final Color accentText;
  final Color success;
  final Color successContainer;
  final Color warning;
  final Color warningContainer;
  final Color info;
  final Color infoContainer;

  static const SemanticColors dark = SemanticColors(
    accentText: AppColors.primary,
    success: AppColors.success,
    successContainer: AppColors.darkSuccessContainer,
    warning: AppColors.warning,
    warningContainer: AppColors.darkWarningContainer,
    info: AppColors.darkInfo,
    infoContainer: AppColors.darkInfoContainer,
  );

  static const SemanticColors light = SemanticColors(
    accentText: AppColors.lightPrimaryText,
    success: AppColors.lightSuccessText,
    successContainer: AppColors.lightSuccessContainer,
    warning: AppColors.lightWarningText,
    warningContainer: AppColors.lightWarningContainer,
    info: AppColors.lightInfoText,
    infoContainer: AppColors.lightInfoContainer,
  );

  /// Расширение из текущей темы; без него — дефолт по яркости.
  static SemanticColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<SemanticColors>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  @override
  SemanticColors copyWith({
    Color? accentText,
    Color? success,
    Color? successContainer,
    Color? warning,
    Color? warningContainer,
    Color? info,
    Color? infoContainer,
  }) {
    return SemanticColors(
      accentText: accentText ?? this.accentText,
      success: success ?? this.success,
      successContainer: successContainer ?? this.successContainer,
      warning: warning ?? this.warning,
      warningContainer: warningContainer ?? this.warningContainer,
      info: info ?? this.info,
      infoContainer: infoContainer ?? this.infoContainer,
    );
  }

  @override
  SemanticColors lerp(ThemeExtension<SemanticColors>? other, double t) {
    if (other is! SemanticColors) return this;
    return SemanticColors(
      accentText: Color.lerp(accentText, other.accentText, t)!,
      success: Color.lerp(success, other.success, t)!,
      successContainer: Color.lerp(
        successContainer,
        other.successContainer,
        t,
      )!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningContainer: Color.lerp(
        warningContainer,
        other.warningContainer,
        t,
      )!,
      info: Color.lerp(info, other.info, t)!,
      infoContainer: Color.lerp(infoContainer, other.infoContainer, t)!,
    );
  }
}
