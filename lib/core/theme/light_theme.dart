import 'package:flutter/material.dart';
import 'package:ethnocount/core/constants/app_colors.dart';
import 'package:ethnocount/core/constants/app_typography.dart';
import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/theme/app_text_theme.dart';
import 'package:ethnocount/core/theme/semantic_colors.dart';

/// Light theme configuration for EthnoCount.
///
/// Характер «тёплой бумаги» сохранён, контраст исправлен (WCAG AA):
/// * текст на заливке primary `#00D1A0` — тёмный `#06251C` (8.24:1), а не
///   белый (1.98:1);
/// * primary как цвет ТЕКСТА/иконок/фокуса — `#007F63` (4.98:1), см.
///   `SemanticColors.accentText`; заливки остаются `#00D1A0`;
/// * error `#C42A38` (5.62:1), третичный текст `#687083`, граница полей
///   `#878E9C` (3:1+).
class LightTheme {
  LightTheme._();

  static const ColorScheme colorScheme = ColorScheme(
    brightness: Brightness.light,
    primary: AppColors.primary,
    onPrimary: AppColors.lightOnPrimary, // 8.24:1
    primaryContainer: AppColors.lightPrimaryContainer,
    onPrimaryContainer: AppColors.lightOnPrimaryContainer, // 7.93:1
    secondary: AppColors.secondary,
    // Белый на #4C7CF5 — 3.81:1; тёмный — 5.06:1.
    onSecondary: AppColors.darkBg,
    secondaryContainer: AppColors.lightSecondaryContainer,
    onSecondaryContainer: AppColors.lightOnSecondaryContainer, // 7.54:1
    tertiary: AppColors.lightTertiaryText,
    onTertiary: Colors.white, // 6.95:1
    tertiaryContainer: AppColors.lightTertiaryContainer,
    onTertiaryContainer: AppColors.lightOnTertiaryContainer, // 8.27:1
    error: AppColors.lightErrorText,
    onError: Colors.white, // 5.62:1
    errorContainer: AppColors.lightErrorContainer,
    onErrorContainer: AppColors.lightOnErrorContainer, // 7.45:1
    surface: AppColors.lightSurface,
    onSurface: AppColors.lightTextPrimary, // 14.5:1
    onSurfaceVariant: AppColors.lightTextSecondary, // 5.81:1 на белом
    surfaceDim: AppColors.lightSurfaceDim,
    surfaceBright: AppColors.lightCard,
    surfaceContainerLowest: AppColors.lightCard,
    surfaceContainerLow: AppColors.lightSurfaceLow,
    surfaceContainer: AppColors.lightBg,
    surfaceContainerHigh: AppColors.lightCardHover,
    surfaceContainerHighest: AppColors.lightSurfaceHighest,
    outline: AppColors.lightOutline, // поля ввода, 3:1+
    outlineVariant: AppColors.lightBorder, // декоративные рамки/разделители
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: AppColors.lightTextPrimary,
    onInverseSurface: AppColors.lightBg,
    inversePrimary: AppColors.primary, // 7.61:1 на inverseSurface
    surfaceTint: Colors.transparent,
  );

  static ThemeData get theme {
    const scheme = colorScheme;
    const accent =
        AppColors.lightPrimaryText; // SemanticColors.light.accentText
    final fieldRadius = BorderRadius.circular(AppSpacing.radiusMd);

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      scaffoldBackgroundColor: AppColors.lightBg,
      colorScheme: scheme,
      extensions: const <ThemeExtension<dynamic>>[
        MoneyColors.light,
        SemanticColors.light,
      ],
      textTheme: AppTextTheme.build(
        primary: AppColors.lightTextPrimary,
        secondary: AppColors.lightTextSecondary,
        tertiary: AppColors.lightTextTertiary,
      ),
      cardTheme: CardThemeData(
        color: AppColors.lightCard,
        elevation: 2,
        shadowColor: AppColors.primary.withValues(alpha: 0.05),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
          side: const BorderSide(color: AppColors.lightBorder, width: 1),
        ),
        margin: EdgeInsets.zero,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: AppColors.lightBg,
        foregroundColor: AppColors.lightTextPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: AppTypography.headlineSmall.copyWith(
          color: AppColors.lightTextPrimary,
        ),
      ),
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: AppColors.lightSurface,
        selectedItemColor: accent,
        unselectedItemColor: AppColors.lightTextTertiary,
        type: BottomNavigationBarType.fixed,
        elevation: 0,
      ),
      navigationRailTheme: const NavigationRailThemeData(
        backgroundColor: AppColors.lightSurface,
        selectedIconTheme: IconThemeData(color: accent),
        unselectedIconTheme: IconThemeData(color: AppColors.lightTextTertiary),
        indicatorColor: AppColors.primarySurface,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.lightSurface,
        border: OutlineInputBorder(
          borderRadius: fieldRadius,
          borderSide: const BorderSide(color: AppColors.lightOutline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: fieldRadius,
          borderSide: const BorderSide(color: AppColors.lightOutline),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: fieldRadius,
          borderSide: const BorderSide(color: AppColors.lightBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: fieldRadius,
          borderSide: const BorderSide(color: accent, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: fieldRadius,
          borderSide: const BorderSide(color: AppColors.lightErrorText),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: fieldRadius,
          borderSide: const BorderSide(
            color: AppColors.lightErrorText,
            width: 1.5,
          ),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.formFieldGap,
        ),
        hintStyle: AppTypography.bodyMedium.copyWith(
          color: AppColors.lightTextTertiary,
        ),
        floatingLabelStyle: WidgetStateTextStyle.resolveWith((states) {
          final color = states.contains(WidgetState.error)
              ? AppColors.lightErrorText
              : states.contains(WidgetState.focused)
              ? accent
              : AppColors.lightTextSecondary;
          return AppTypography.bodyMedium.copyWith(color: color);
        }),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.primary,
          foregroundColor: AppColors.lightOnPrimary,
          elevation: 0,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xxl,
            vertical: AppSpacing.md,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
          ),
          textStyle: AppTypography.labelLarge.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: accent,
          side: const BorderSide(color: AppColors.lightBorder),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xxl,
            vertical: AppSpacing.md,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
          ),
        ),
      ),
      // Раньше в светлой теме textButtonTheme отсутствовал → teal-текст 1.98:1.
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: accent,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.sm,
          ),
        ),
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: AppColors.primary,
        foregroundColor: AppColors.lightOnPrimary,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? AppColors.primary.withValues(alpha: 0.16)
                : Colors.transparent,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? accent
                : AppColors.lightTextSecondary,
          ),
          side: const WidgetStatePropertyAll(
            BorderSide(color: AppColors.lightBorder),
          ),
        ),
      ),
      tabBarTheme: const TabBarThemeData(
        labelColor: accent,
        unselectedLabelColor: AppColors.lightTextSecondary,
        indicatorColor: accent,
        dividerColor: AppColors.lightDivider,
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: accent,
        selectionColor: AppColors.primary.withValues(alpha: 0.28),
        selectionHandleColor: accent,
      ),
      listTileTheme: const ListTileThemeData(
        contentPadding: EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.xs,
        ),
        minVerticalPadding: 14,
        selectedColor: accent,
        iconColor: AppColors.lightTextSecondary,
      ),
      dividerTheme: const DividerThemeData(
        color: AppColors.lightDivider,
        thickness: 1,
        space: 0,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: AppColors.lightSurface,
        selectedColor: AppColors.primarySurface,
        side: const BorderSide(color: AppColors.lightBorder),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusFull),
        ),
        labelStyle: AppTypography.labelMedium.copyWith(
          color: AppColors.lightTextSecondary,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.lightSurface,
        elevation: 8,
        shadowColor: AppColors.primary.withValues(alpha: 0.1),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusXl),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.lightSurface,
        modalBackgroundColor: AppColors.lightSurface,
        surfaceTintColor: Colors.transparent,
        dragHandleColor: AppColors.lightTextTertiary,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: AppColors.lightCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
          side: const BorderSide(color: AppColors.lightBorder),
        ),
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: AppColors.lightCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusXl),
        ),
      ),
      timePickerTheme: TimePickerThemeData(
        backgroundColor: AppColors.lightCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusXl),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: AppColors.lightTextPrimary,
        contentTextStyle: AppTypography.bodyMedium.copyWith(
          color: AppColors.lightSurface,
        ),
        // На тёмной плашке — светлый teal (7.61:1).
        actionTextColor: AppColors.primary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        ),
        behavior: SnackBarBehavior.floating,
      ),
      dataTableTheme: DataTableThemeData(
        headingRowHeight: 48,
        dataRowMinHeight: 56,
        dataRowMaxHeight: 72,
        headingRowColor: WidgetStateProperty.all(AppColors.lightSurface),
        headingTextStyle: withTabularFigures(
          AppTypography.labelMedium.copyWith(
            color: AppColors.lightTextSecondary,
            fontWeight: FontWeight.w600,
          ),
        ),
        dataTextStyle: withTabularFigures(
          AppTypography.bodyMedium.copyWith(color: AppColors.lightTextPrimary),
        ),
      ),
      focusColor: AppColors.primarySurface,
      hoverColor: AppColors.primary.withValues(alpha: 0.06),
      splashColor: AppColors.primary.withValues(alpha: 0.10),
      highlightColor: AppColors.primary.withValues(alpha: 0.06),
    );
  }
}
