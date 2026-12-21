import 'package:flutter/material.dart';

/// Premium fintech color palette using HSL-derived values.
/// Dark-first design with subtle accent colors.
class AppColors {
  AppColors._();

  // ─── Brand Primary (Teal / Cyan accent) ───
  static const Color primary = Color(0xFF00D1A0);
  static const Color primaryLight = Color(0xFF33DDBA);
  static const Color primaryDark = Color(0xFF00A67E);
  static const Color primarySurface = Color(0x1A00D1A0); // 10% opacity
  /// Цвет правой ноты primary-gradient. Используется в hero CTA, прогресс-баре.
  static const Color primaryAccent = Color(0xFF00A3FF);

  // ─── Secondary (Electric Blue) ───
  static const Color secondary = Color(0xFF4C7CF5);
  static const Color secondaryLight = Color(0xFF7DA0FF);
  static const Color secondaryDark = Color(0xFF2A5BD8);

  // ─── Дополнительные branded цвета из дизайн-системы ───
  /// Используется для transit-счетов и audit-плашек.
  static const Color purple = Color(0xFF9B59B6);
  /// Telegram brand — для интеграционных блоков.
  static const Color telegram = Color(0xFF2AABEE);

  // ─── Semantic ───
  static const Color success = Color(0xFF00C48C);
  static const Color warning = Color(0xFFFFAA2B);
  static const Color error = Color(0xFFFF4757);
  static const Color info = Color(0xFF3B82F6);

  // ─── Income / Expense ───
  static const Color income = Color(0xFF00C48C);
  static const Color expense = Color(0xFFFF4757);
  static const Color transfer = Color(0xFF4C7CF5);

  // ─── Dark Theme ───
  static const Color darkBg = Color(0xFF0A0E17);
  static const Color darkSurface = Color(0xFF121829);
  static const Color darkCard = Color(0xFF1A2138);
  static const Color darkCardHover = Color(0xFF212A45);
  static const Color darkBorder = Color(0xFF2A3352);
  static const Color darkDivider = Color(0xFF1E2740);

  static const Color darkTextPrimary = Color(0xFFF1F3F8);
  static const Color darkTextSecondary = Color(0xFF8B95B0);
  /// Третичный текст. 4.73:1 на darkCard, 5.25:1 на darkSurface (WCAG AA).
  /// Было `#7A85A0` (4.32:1 на darkCard — ниже AA).
  static const Color darkTextTertiary = Color(0xFF818CA7);
  static const Color darkTextDisabled = Color(0xFF3D465E);

  // ─── Dark: уровни поверхностей M3 (ColorScheme.surfaceContainer*) ───
  // Раскладка: lowest < bg < low < surface(=container) < card(=high) <
  // cardHover(=highest). darkBg/darkSurface/darkCard/darkCardHover не менялись.
  static const Color darkSurfaceLowest = Color(0xFF070A12);
  static const Color darkSurfaceLow = Color(0xFF0E1320);
  static const Color darkSurfaceBright = Color(0xFF262F4B);

  /// Граница полей ввода и значимых контролов: 3.24:1 к darkCard (заливке
  /// поля), 3.6:1 к darkSurface — WCAG 1.4.11. Декоративные рамки и
  /// разделители по-прежнему [darkBorder] (= outlineVariant).
  static const Color darkOutline = Color(0xFF626F9C);

  static const Color darkPrimaryContainer = Color(0xFF0F363C);
  static const Color darkOnPrimaryContainer = Color(0xFF33DDBA);
  static const Color darkSecondaryContainer = Color(0xFF1B284A);
  static const Color darkOnSecondaryContainer = Color(0xFF7DA0FF);
  static const Color darkTertiaryContainer = Color(0xFF2E2240);
  static const Color darkOnTertiaryContainer = Color(0xFFD2A8E3);
  static const Color darkErrorContainer = Color(0xFF382030);
  static const Color darkOnErrorContainer = Color(0xFFFF8A95);
  /// Primary на светлой inverseSurface (SnackBar/тултипы M3): 5.19:1.
  static const Color darkInversePrimary = Color(0xFF00745A);

  // Доп. семантика тёмной темы (ThemeExtension SemanticColors / MoneyColors).
  static const Color darkSuccessContainer = Color(0xFF0F3339);
  static const Color darkWarningContainer = Color(0xFF382F29);
  /// Info в тёмной теме — sky, чтобы не сливался с secondary `#4C7CF5`.
  static const Color darkInfo = Color(0xFF38BDF8);
  static const Color darkInfoContainer = Color(0xFF0E2A3A);
  /// Подложка расхода: `expense` на ней 4.80:1.
  static const Color darkExpenseContainer = Color(0xFF2E1C27);

  // ─── Light Theme ───
  // Refined for prolonged daily use:
  //   • bg: тёпло-серый (а не голубоватый) — меньше нагружает глаза;
  //   • surface/card: чуть мягче белого, чтобы не было бликов;
  //   • text primary: мягкий чарко вместо почти-чёрного — снижает контраст,
  //     но WCAG AA на белом всё ещё держится (≈12:1).
  static const Color lightBg = Color(0xFFF6F5F2);          // warm off-white
  static const Color lightSurface = Color(0xFFFCFBF8);     // soft surface
  static const Color lightCard = Color(0xFFFFFFFF);
  static const Color lightCardHover = Color(0xFFF1EFEA);
  static const Color lightBorder = Color(0xFFE6E2D9);      // warm border
  static const Color lightDivider = Color(0xFFEFECE5);

  static const Color lightTextPrimary = Color(0xFF1F2733);   // soft charcoal
  static const Color lightTextSecondary = Color(0xFF5C6675); // calm mid
  /// Третичный текст: 4.96:1 на белом, 4.55:1 на lightBg (WCAG AA).
  /// Было `#8C95A4` (3.02 / 2.77 — FAIL).
  static const Color lightTextTertiary = Color(0xFF687083);
  static const Color lightTextDisabled = Color(0xFFBFC6D2);

  // ─── Light: исправление контраста (бренд-цвета не меняются) ───
  /// Текст/иконки НА заливке primary `#00D1A0`: 8.24:1. Белый давал 1.98:1.
  static const Color lightOnPrimary = Color(0xFF06251C);

  /// Primary как цвет ТЕКСТА/иконок/фокуса на светлых поверхностях
  /// (ссылки, text/outlined-кнопки, выбранный пункт меню): 4.98:1 на белом,
  /// 4.57:1 на lightBg. Заливки остаются [primary].
  static const Color lightPrimaryText = Color(0xFF007F63);
  static const Color lightSecondaryText = Color(0xFF2E5BD8); // 5.83:1
  static const Color lightTertiaryText = Color(0xFF7E3D9A); // 6.95:1
  static const Color lightSuccessText = Color(0xFF0B7D5A); // 5.13:1
  static const Color lightWarningText = Color(0xFF9A5B00); // 5.43:1, 4.98 на bg
  static const Color lightErrorText = Color(0xFFC42A38); // 5.62:1
  static const Color lightInfoText = Color(0xFF0369A1); // 5.93:1

  /// Граница полей ввода: 3.29:1 к белому, 3.18:1 к lightSurface (заливке
  /// поля) — WCAG 1.4.11. Декор — [lightBorder] (= outlineVariant).
  static const Color lightOutline = Color(0xFF878E9C);

  // Уровни поверхностей M3: lowest(white) > surface > low > bg(container) >
  // cardHover(high) > highest.
  static const Color lightSurfaceLow = Color(0xFFF9F8F5);
  static const Color lightSurfaceHighest = Color(0xFFEBE8E1);
  static const Color lightSurfaceDim = Color(0xFFE6E3DC);

  static const Color lightPrimaryContainer = Color(0xFFCCF5EB);
  static const Color lightOnPrimaryContainer = Color(0xFF00513F);
  static const Color lightSecondaryContainer = Color(0xFFDCE6FD);
  static const Color lightOnSecondaryContainer = Color(0xFF1E3F99);
  static const Color lightTertiaryContainer = Color(0xFFF1E4F7);
  static const Color lightOnTertiaryContainer = Color(0xFF5E2A78);
  static const Color lightErrorContainer = Color(0xFFFDE3E5);
  static const Color lightOnErrorContainer = Color(0xFF8C1D27);
  static const Color lightSuccessContainer = Color(0xFFE3F5EE);
  static const Color lightWarningContainer = Color(0xFFFFF1DC);
  static const Color lightInfoContainer = Color(0xFFDFF2FC);
  static const Color lightExpenseContainer = Color(0xFFFDECEE);

  // ─── Glassmorphism ───
  static const Color glassWhite = Color(0x1AFFFFFF);
  static const Color glassBorder = Color(0x33FFFFFF);
  static const Color glassDark = Color(0x1A000000);
  static const Color glassDarkBorder = Color(0x33000000);

  // ─── Chart Colors ───
  static const List<Color> chartPalette = [
    Color(0xFF00D1A0),
    Color(0xFF4C7CF5),
    Color(0xFFFFAA2B),
    Color(0xFFFF4757),
    Color(0xFF9B59B6),
    Color(0xFFF39C12),
    Color(0xFF1ABC9C),
    Color(0xFFE74C3C),
  ];

  // ─── Gradients ───
  static const LinearGradient primaryGradient = LinearGradient(
    colors: [Color(0xFF00D1A0), Color(0xFF00A3FF)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient darkCardGradient = LinearGradient(
    colors: [Color(0xFF1A2138), Color(0xFF121829)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient incomeGradient = LinearGradient(
    colors: [Color(0xFF00C48C), Color(0xFF00D1A0)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient expenseGradient = LinearGradient(
    colors: [Color(0xFFFF4757), Color(0xFFFF6B7A)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
}
