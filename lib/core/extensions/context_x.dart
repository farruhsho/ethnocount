import 'package:flutter/material.dart';
import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/theme/semantic_colors.dart';
import 'package:ethnocount/core/utils/window_size.dart';

import 'package:ethnocount/core/icons/app_icons.dart';

export 'package:ethnocount/core/utils/window_size.dart'
    show WindowSizeClass, WindowSizeConstraintsX;

/// Convenience extensions on BuildContext.
extension ContextX on BuildContext {
  // ─── Theme shortcuts ───
  ThemeData get theme => Theme.of(this);
  TextTheme get textTheme => Theme.of(this).textTheme;
  ColorScheme get colorScheme => Theme.of(this).colorScheme;
  bool get isDark => Theme.of(this).brightness == Brightness.dark;

  /// Цвета денежных сумм текущей темы (знак → цвет, без инверсии).
  MoneyColors get moneyColors => MoneyColors.of(this);

  /// Доп. семантика: accentText, success/warning/info и контейнеры.
  SemanticColors get semanticColors => SemanticColors.of(this);

  // ─── Media query ───
  Size get screenSize => MediaQuery.sizeOf(this);
  double get screenWidth => MediaQuery.sizeOf(this).width;
  double get screenHeight => MediaQuery.sizeOf(this).height;
  EdgeInsets get padding => MediaQuery.paddingOf(this);
  EdgeInsets get viewInsets => MediaQuery.viewInsetsOf(this);

  // ─── Window size classes (Material 3) ───
  /// compact < 600 ≤ medium < 840 ≤ expanded < 1200 ≤ large < 1600 ≤ xlarge.
  /// По ширине ОКНА. Для раскладки контента внутри оболочки предпочтительнее
  /// `LayoutBuilder` + `constraints.windowSize` (ширина области контента).
  WindowSizeClass get windowSize => WindowSizeClass.fromWidth(screenWidth);

  // ─── Responsive helpers (legacy, поведение не менялось) ───
  bool get isMobile => screenWidth < AppSpacing.breakpointMobile;
  bool get isTablet =>
      screenWidth >= AppSpacing.breakpointMobile &&
      screenWidth < AppSpacing.breakpointDesktop;

  /// ≥ 1200 — совпадает с `windowSize.usesSidebar` (large/xlarge).
  bool get isDesktop => screenWidth >= AppSpacing.breakpointDesktop;
  bool get isWidescreen => screenWidth >= AppSpacing.breakpointWidescreen;

  // ─── Navigation ───
  void pop<T>([T? result]) => Navigator.of(this).pop(result);

  // ─── Snackbar ───
  void showSnackBar(String message, {bool isError = false}) {
    ScaffoldMessenger.of(this).hideCurrentSnackBar();
    ScaffoldMessenger.of(this).showSnackBar(
      SnackBar(
        // На заливке error текст — onError (контраст ≥ 4.5:1 в обеих темах);
        // иначе — стиль из snackBarTheme.
        content: isError
            ? Text(message, style: TextStyle(color: colorScheme.onError))
            : Text(message),
        backgroundColor: isError ? colorScheme.error : null,
      ),
    );
  }

  void showSuccessSnackBar(String message) {
    ScaffoldMessenger.of(this).hideCurrentSnackBar();
    // Текст и иконка — onPrimary: светлый текст на teal давал ~1.9:1.
    final fg = colorScheme.onPrimary;
    ScaffoldMessenger.of(this).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(AppIcons.check_circle, color: fg, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(message, style: TextStyle(color: fg)),
            ),
          ],
        ),
        backgroundColor: colorScheme.primary,
      ),
    );
  }
}
