/// Spacing tokens for consistent layout rhythm.
class AppSpacing {
  AppSpacing._();

  /// 2px
  static const double xxs = 2;

  /// 4px
  static const double xs = 4;

  /// 8px
  static const double sm = 8;

  /// 12px
  static const double md = 12;

  /// 16px
  static const double lg = 16;

  /// 20px
  static const double xl = 20;

  /// 24px
  static const double xxl = 24;

  /// 32px
  static const double xxxl = 32;

  /// 40px
  static const double huge = 40;

  /// 48px
  static const double massive = 48;

  /// 64px
  static const double giant = 64;

  // ─── Form layout ───
  /// 16px — gap between form fields
  static const double formFieldGap = 16;

  /// 28px — gap between form sections
  static const double sectionGap = 28;

  // ─── Border Radius ───
  static const double radiusSm = 8;
  static const double radiusMd = 12;
  static const double radiusLg = 16;
  static const double radiusXl = 20;
  static const double radiusXxl = 24;
  static const double radiusFull = 100;

  // ─── Card dimensions ───
  static const double cardPadding = 24;
  static const double cardElevation = 0;

  // ─── Icon sizes ───
  static const double iconSm = 16;
  static const double iconMd = 20;
  static const double iconLg = 24;
  static const double iconXl = 32;

  // ─── Responsive breakpoints ───
  // Legacy-хелперы `context.isMobile/isTablet/isDesktop/isWidescreen`
  // опираются на эти значения — не менять (isDesktop ≥ 1200 используют
  // страницы для выбора раскладки).
  static const double breakpointMobile = 600;
  static const double breakpointTablet = 900;
  static const double breakpointDesktop = 1200;
  static const double breakpointWidescreen = 1800;

  // ─── Window size classes (Material 3) ───
  // compact < 600 ≤ medium < 840 ≤ expanded < 1200 ≤ large < 1600 ≤ xlarge.
  // См. `WindowSizeClass` (lib/core/utils/window_size.dart).
  static const double windowMedium = 600;
  static const double windowExpanded = 840;
  static const double windowLarge = 1200;
  static const double windowXLarge = 1600;

  // ─── App shell (навигация) ───
  /// Высота нижнего бара на compact.
  static const double bottomBarHeight = 64;

  /// Ширина NavigationRail на medium/expanded и свёрнутого сайдбара.
  static const double navRailWidth = 80;

  /// Ширина развёрнутого сайдбара на large/xlarge.
  static const double sidebarWidth = 248;
}
