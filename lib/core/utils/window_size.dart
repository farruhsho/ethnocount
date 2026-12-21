import 'package:flutter/widgets.dart';

import 'package:ethnocount/core/constants/app_spacing.dart';

/// Класс размера окна по Material 3 (window size classes).
///
/// | класс    | ширина        | навигация оболочки              | колонки |
/// |----------|---------------|---------------------------------|---------|
/// | compact  | < 600         | нижний бар (≤ 5) + «Ещё»        | 4       |
/// | medium   | 600 – 839     | NavigationRail 80               | 8       |
/// | expanded | 840 – 1199    | NavigationRail 80               | 12      |
/// | large    | 1200 – 1599   | сайдбар 248 с группами          | 12      |
/// | xlarge   | ≥ 1600        | сайдбар 248 с группами          | 12      |
///
/// Решение о раскладке КОНТЕНТА лучше принимать по ширине области контента
/// (`LayoutBuilder` → [WindowSizeConstraintsX.windowSize]), а не экрана:
/// тогда master-detail правильно реагирует на свёрнутый сайдбар.
enum WindowSizeClass {
  compact,
  medium,
  expanded,
  large,
  xlarge;

  /// Класс для ширины [width] (логические px).
  static WindowSizeClass fromWidth(double width) {
    if (width >= AppSpacing.windowXLarge) return WindowSizeClass.xlarge;
    if (width >= AppSpacing.windowLarge) return WindowSizeClass.large;
    if (width >= AppSpacing.windowExpanded) return WindowSizeClass.expanded;
    if (width >= AppSpacing.windowMedium) return WindowSizeClass.medium;
    return WindowSizeClass.compact;
  }

  /// Нижняя граница класса (включительно).
  double get minWidth => switch (this) {
    WindowSizeClass.compact => 0,
    WindowSizeClass.medium => AppSpacing.windowMedium,
    WindowSizeClass.expanded => AppSpacing.windowExpanded,
    WindowSizeClass.large => AppSpacing.windowLarge,
    WindowSizeClass.xlarge => AppSpacing.windowXLarge,
  };

  bool get isCompact => this == WindowSizeClass.compact;
  bool get isMedium => this == WindowSizeClass.medium;
  bool get isExpanded => this == WindowSizeClass.expanded;
  bool get isLarge => this == WindowSizeClass.large;
  bool get isXLarge => this == WindowSizeClass.xlarge;

  /// `true`, если класс не меньше [other] (`medium.isAtLeast(medium)` → true).
  bool isAtLeast(WindowSizeClass other) => index >= other.index;

  /// `true`, если класс строго меньше [other].
  bool isSmallerThan(WindowSizeClass other) => index < other.index;

  /// Оболочка: нижний бар.
  bool get usesBottomBar => this == WindowSizeClass.compact;

  /// Оболочка: NavigationRail 80 (medium, expanded).
  bool get usesNavRail =>
      this == WindowSizeClass.medium || this == WindowSizeClass.expanded;

  /// Оболочка: сайдбар 248 с группами (large, xlarge).
  bool get usesSidebar => index >= WindowSizeClass.large.index;

  /// Число колонок сетки: 4 / 8 / 12.
  int get columns => switch (this) {
    WindowSizeClass.compact => 4,
    WindowSizeClass.medium => 8,
    _ => 12,
  };

  /// Межколоночный отступ (gutter): 16 на compact, 24 шире.
  double get gutter =>
      this == WindowSizeClass.compact ? AppSpacing.lg : AppSpacing.xxl;

  /// Горизонтальные поля страницы: 16 / 24 / 24 / 32 / 32.
  double get pagePadding => switch (this) {
    WindowSizeClass.compact => AppSpacing.lg,
    WindowSizeClass.medium || WindowSizeClass.expanded => AppSpacing.xxl,
    _ => AppSpacing.xxxl,
  };
}

/// Класс размера по ограничениям `LayoutBuilder` (ширина области контента).
extension WindowSizeConstraintsX on BoxConstraints {
  WindowSizeClass get windowSize => WindowSizeClass.fromWidth(maxWidth);
}
