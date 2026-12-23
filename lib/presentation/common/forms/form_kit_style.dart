import 'package:flutter/material.dart';

import 'package:ethnocount/core/constants/app_colors.dart';
import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/constants/app_typography.dart';

/// Общие стили Form Kit. Только производные от токенов дизайн-системы
/// (`AppColors`, `AppTypography`, `AppSpacing`) — без новых hex-цветов.
class FormKitStyle {
  FormKitStyle._();

  /// Ширина окна, с которой форма открывается диалогом (а не страницей).
  static const double dialogBreakpoint = AppSpacing.breakpointMobile;

  /// Ширина окна, с которой форма открывается правой боковой панелью.
  static const double sidePanelBreakpoint = AppSpacing.breakpointDesktop;

  /// Цифры сумм: JetBrains Mono с табличными цифрами (tnum).
  static TextStyle amount(
    BuildContext context, {
    double fontSize = 16,
    FontWeight fontWeight = FontWeight.w500,
    Color? color,
  }) {
    return AppTypography.monoSmall.copyWith(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color ?? Theme.of(context).colorScheme.onSurface,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }

  static bool _isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  /// Цвет «в плюс» (зачисление). В светлой теме — затемнённый, чтобы
  /// текст проходил контраст (design.md §1.7).
  static Color positive(BuildContext context) =>
      _isDark(context) ? AppColors.success : _darken(AppColors.success, 0.22);

  /// Цвет «в минус» (списание).
  static Color negative(BuildContext context) =>
      _isDark(context) ? AppColors.error : _darken(AppColors.error, 0.12);

  /// Цвет предупреждения (иконка, рамка). Текст предупреждений пишем
  /// `onSurface`, чтобы он читался в обеих темах.
  static Color warning(BuildContext context) =>
      _isDark(context) ? AppColors.warning : _darken(AppColors.warning, 0.25);

  static Color warningContainer(BuildContext context) =>
      AppColors.warning.withValues(alpha: _isDark(context) ? 0.12 : 0.16);

  static Color errorContainer(BuildContext context) =>
      AppColors.error.withValues(alpha: _isDark(context) ? 0.12 : 0.08);

  /// Фон «карточки» внутри формы (сводка, плашки).
  static Color panel(BuildContext context) => _isDark(context)
      ? AppColors.darkCard
      : AppColors.lightCardHover;

  static Color border(BuildContext context) =>
      _isDark(context) ? AppColors.darkBorder : AppColors.lightBorder;

  static Color secondaryText(BuildContext context) => _isDark(context)
      ? AppColors.darkTextSecondary
      : AppColors.lightTextSecondary;

  static Color _darken(Color c, double amount) {
    final hsl = HSLColor.fromColor(c);
    return hsl
        .withLightness((hsl.lightness - amount).clamp(0.0, 1.0))
        .toColor();
  }
}
