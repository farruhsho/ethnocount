import 'package:flutter/material.dart';

import 'package:ethnocount/core/constants/app_typography.dart';

/// Табличные цифры (OpenType `tnum`): все цифры одной ширины, колонки сумм
/// ровные без моноширинного шрифта. Inter поддерживает `tnum`.
const List<FontFeature> kTabularFigures = [FontFeature.tabularFigures()];

/// Возвращает [style] с `tnum`, сохраняя уже заданные OpenType-фичи.
TextStyle withTabularFigures(TextStyle style) {
  final existing = style.fontFeatures ?? const <FontFeature>[];
  if (existing.any((f) => f.feature == 'tnum')) return style;
  return style.copyWith(fontFeatures: [...existing, ...kTabularFigures]);
}

/// Сборка `TextTheme` для обеих тем: шкала из [AppTypography] + цвета
/// иерархии текста + `tnum` во ВСЕХ стилях. Приложение в основном про
/// цифры (суммы, курсы, даты, коды), поэтому табличные цифры глобально —
/// суммы в списках, KPI и таблицах выравниваются по разрядам.
class AppTextTheme {
  AppTextTheme._();

  static TextTheme build({
    required Color primary,
    required Color secondary,
    required Color tertiary,
  }) {
    TextStyle s(TextStyle base, Color color) =>
        withTabularFigures(base.copyWith(color: color));

    return TextTheme(
      displayLarge: s(AppTypography.displayLarge, primary),
      displayMedium: s(AppTypography.displayMedium, primary),
      displaySmall: s(AppTypography.displaySmall, primary),
      headlineLarge: s(AppTypography.headlineLarge, primary),
      headlineMedium: s(AppTypography.headlineMedium, primary),
      headlineSmall: s(AppTypography.headlineSmall, primary),
      titleLarge: s(AppTypography.titleLarge, primary),
      titleMedium: s(AppTypography.titleMedium, primary),
      titleSmall: s(AppTypography.titleSmall, secondary),
      bodyLarge: s(AppTypography.bodyLarge, primary),
      bodyMedium: s(AppTypography.bodyMedium, secondary),
      bodySmall: s(AppTypography.bodySmall, tertiary),
      labelLarge: s(AppTypography.labelLarge, primary),
      labelMedium: s(AppTypography.labelMedium, secondary),
      labelSmall: s(AppTypography.labelSmall, tertiary),
    );
  }
}

/// Стили денежных сумм (Inter + `tnum`), без цвета: цвет задаёт вызывающий
/// (`MoneyColors.of(context).forAmount(x)` или onSurface).
///
/// Шкала из редизайн-брифа: amountXL 40/600 (hero), amountL 24/600 (KPI,
/// баланс карточки), amountM 16/600 (строки списков, поле суммы),
/// amountS 13/500 (таблицы, вторичные суммы).
class AppAmountStyles {
  AppAmountStyles._();

  static TextStyle get xl => withTabularFigures(
    AppTypography.displayMedium.copyWith(
      fontSize: 40,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.8,
      height: 1.15,
    ),
  );

  static TextStyle get l => withTabularFigures(
    AppTypography.headlineLarge.copyWith(
      fontSize: 24,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.3,
      height: 1.25,
    ),
  );

  static TextStyle get m => withTabularFigures(
    AppTypography.titleLarge.copyWith(
      fontSize: 16,
      fontWeight: FontWeight.w600,
      height: 1.4,
    ),
  );

  static TextStyle get s => withTabularFigures(
    AppTypography.bodySmall.copyWith(
      fontSize: 13,
      fontWeight: FontWeight.w500,
      height: 1.4,
    ),
  );
}
