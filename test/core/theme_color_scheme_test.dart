import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:ethnocount/core/constants/app_colors.dart';
import 'package:ethnocount/core/theme/app_theme.dart';

/// WCAG 2.x contrast ratio.
double contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

Matcher atLeast(double ratio) => greaterThanOrEqualTo(ratio);

/// Цвет заливки поля ввода в теме (fillColor из inputDecorationTheme).
Color fieldFill(Brightness b) =>
    b == Brightness.dark ? AppColors.darkCard : AppColors.lightSurface;

void main() {
  group('ColorScheme заполнена и проходит WCAG', () {
    for (final scheme in [DarkTheme.colorScheme, LightTheme.colorScheme]) {
      final name = scheme.brightness.name;

      test('$name: бренд не изменён (primary/secondary)', () {
        expect(scheme.primary, AppColors.primary);
        expect(scheme.secondary, AppColors.secondary);
      });

      test('$name: текст на заливках (on*) ≥ 4.5:1', () {
        expect(contrast(scheme.onPrimary, scheme.primary), atLeast(4.5));
        expect(contrast(scheme.onSecondary, scheme.secondary), atLeast(4.5));
        expect(contrast(scheme.onTertiary, scheme.tertiary), atLeast(4.5));
        expect(contrast(scheme.onError, scheme.error), atLeast(4.5));
        expect(
          contrast(scheme.onPrimaryContainer, scheme.primaryContainer),
          atLeast(4.5),
        );
        expect(
          contrast(scheme.onSecondaryContainer, scheme.secondaryContainer),
          atLeast(4.5),
        );
        expect(
          contrast(scheme.onTertiaryContainer, scheme.tertiaryContainer),
          atLeast(4.5),
        );
        expect(
          contrast(scheme.onErrorContainer, scheme.errorContainer),
          atLeast(4.5),
        );
        expect(
          contrast(scheme.onInverseSurface, scheme.inverseSurface),
          atLeast(4.5),
        );
        expect(
          contrast(scheme.inversePrimary, scheme.inverseSurface),
          atLeast(4.5),
        );
      });

      test('$name: текст на поверхностях', () {
        for (final surface in [
          scheme.surface,
          scheme.surfaceContainer,
          scheme.surfaceContainerHigh,
          scheme.surfaceContainerLowest,
        ]) {
          expect(contrast(scheme.onSurface, surface), atLeast(7.0));
          expect(contrast(scheme.onSurfaceVariant, surface), atLeast(4.5));
          expect(contrast(scheme.error, surface), atLeast(4.5));
        }
      });

      test('$name: граница поля ввода ≥ 3:1 (WCAG 1.4.11)', () {
        expect(
          contrast(scheme.outline, fieldFill(scheme.brightness)),
          atLeast(3.0),
        );
        expect(contrast(scheme.outline, scheme.surface), atLeast(3.0));
      });

      test('$name: уровни surfaceContainer* заданы явно и различимы', () {
        // Раньше surfaceContainerHighest == surface (запасное значение).
        expect(scheme.surfaceContainerHighest, isNot(scheme.surface));
        expect(scheme.surfaceContainerHigh, isNot(scheme.surface));
        expect(scheme.onSurfaceVariant, isNot(scheme.onSurface));
        expect(scheme.outlineVariant, isNot(scheme.outline));
        // В тёмной теме outlineVariant больше не белый.
        if (scheme.brightness == Brightness.dark) {
          expect(scheme.outlineVariant, AppColors.darkBorder);
        }
      });
    }

    test('светлая тема: на primary тёмный текст, а не белый', () {
      const s = LightTheme.colorScheme;
      expect(s.onPrimary, isNot(Colors.white));
      expect(contrast(s.onPrimary, AppColors.primary), atLeast(7.0));
    });
  });

  group('SemanticColors / MoneyColors', () {
    test('accentText читается на поверхностях темы', () {
      const dark = DarkTheme.colorScheme;
      const light = LightTheme.colorScheme;
      for (final bg in [
        dark.surface,
        dark.surfaceContainerHigh,
        AppColors.darkBg,
      ]) {
        expect(contrast(SemanticColors.dark.accentText, bg), atLeast(4.5));
      }
      for (final bg in [
        light.surface,
        AppColors.lightCard,
        AppColors.lightBg,
      ]) {
        expect(contrast(SemanticColors.light.accentText, bg), atLeast(4.5));
      }
    });

    test('статусы читаются на поверхности и на своём контейнере', () {
      final cases = {
        SemanticColors.dark: [AppColors.darkCard, AppColors.darkSurface],
        SemanticColors.light: [AppColors.lightCard, AppColors.lightBg],
      };
      cases.forEach((c, surfaces) {
        for (final bg in surfaces) {
          expect(contrast(c.success, bg), atLeast(4.5));
          expect(contrast(c.warning, bg), atLeast(4.5));
          expect(contrast(c.info, bg), atLeast(4.5));
        }
        expect(contrast(c.success, c.successContainer), atLeast(4.5));
        expect(contrast(c.warning, c.warningContainer), atLeast(4.5));
        expect(contrast(c.info, c.infoContainer), atLeast(4.5));
      });
    });

    test('info отличается от secondary в тёмной теме', () {
      expect(SemanticColors.dark.info, isNot(AppColors.secondary));
    });

    test('денежные цвета читаются на карточке и на своём контейнере', () {
      final cases = {
        MoneyColors.dark: [AppColors.darkCard, AppColors.darkSurface],
        MoneyColors.light: [AppColors.lightCard, AppColors.lightBg],
      };
      cases.forEach((m, surfaces) {
        for (final bg in surfaces) {
          expect(contrast(m.income, bg), atLeast(4.5));
          expect(contrast(m.expense, bg), atLeast(4.5));
          expect(contrast(m.neutral, bg), atLeast(4.5));
          expect(contrast(m.transit, bg), atLeast(4.5));
        }
        expect(contrast(m.income, m.incomeContainer), atLeast(4.5));
        expect(contrast(m.expense, m.expenseContainer), atLeast(4.5));
      });
    });

    test('цвет суммы = знак суммы, без инверсии', () {
      const m = MoneyColors.dark;
      expect(m.forAmount(1200), m.income);
      expect(m.forAmount(-350.5), m.expense);
      expect(m.forAmount(0), m.neutral);
      expect(m.containerForAmount(1), m.incomeContainer);
      expect(m.containerForAmount(-1), m.expenseContainer);
      expect(m.containerForAmount(0), Colors.transparent);
    });

    test('lerp и copyWith', () {
      final mid = MoneyColors.dark.lerp(MoneyColors.light, 0.0);
      expect(mid.income, MoneyColors.dark.income);
      final end = SemanticColors.dark.lerp(SemanticColors.light, 1.0);
      expect(end.accentText, SemanticColors.light.accentText);
      expect(
        MoneyColors.dark.copyWith(income: Colors.white).income,
        Colors.white,
      );
    });

    testWidgets('of(context) без расширения в теме — дефолт по яркости', (
      tester,
    ) async {
      late MoneyColors money;
      late SemanticColors semantic;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: Builder(
            builder: (context) {
              money = MoneyColors.of(context);
              semantic = SemanticColors.of(context);
              return const SizedBox();
            },
          ),
        ),
      );
      expect(money, same(MoneyColors.dark));
      expect(semantic, same(SemanticColors.dark));
    });
  });

  group('tnum и сборка ThemeData', () {
    setUpAll(() {
      // Inter бандлится в assets/google_fonts — сеть в тестах не нужна.
      GoogleFonts.config.allowRuntimeFetching = false;
    });

    test('withTabularFigures не дублирует фичу и сохраняет существующие', () {
      const base = TextStyle(fontFeatures: [FontFeature.slashedZero()]);
      final once = withTabularFigures(base);
      final twice = withTabularFigures(once);
      expect(once.fontFeatures, contains(const FontFeature.tabularFigures()));
      expect(once.fontFeatures, contains(const FontFeature.slashedZero()));
      expect(twice.fontFeatures!.length, once.fontFeatures!.length);
    });

    testWidgets('обе темы: расширения, tnum, границы полей, фон', (
      tester,
    ) async {
      for (final theme in [AppTheme.dark, AppTheme.light]) {
        final dark = theme.brightness == Brightness.dark;
        expect(theme.extension<MoneyColors>(), isNotNull);
        expect(theme.extension<SemanticColors>(), isNotNull);
        expect(
          theme.scaffoldBackgroundColor,
          dark ? AppColors.darkBg : AppColors.lightBg,
        );

        final styles = [
          theme.textTheme.displayLarge,
          theme.textTheme.headlineSmall,
          theme.textTheme.titleMedium,
          theme.textTheme.bodyMedium,
          theme.textTheme.labelSmall,
          theme.dataTableTheme.dataTextStyle,
        ];
        for (final s in styles) {
          expect(s?.fontFeatures, contains(const FontFeature.tabularFigures()));
        }

        final enabled = theme.inputDecorationTheme.enabledBorder;
        expect(enabled, isA<OutlineInputBorder>());
        expect(
          (enabled! as OutlineInputBorder).borderSide.color,
          theme.colorScheme.outline,
        );

        // Кнопки: текст на primary-заливке — onPrimary.
        final fg = theme.elevatedButtonTheme.style!.foregroundColor!.resolve(
          <WidgetState>{},
        );
        expect(fg, theme.colorScheme.onPrimary);
      }
    });

    testWidgets('AppAmountStyles: все с tnum, шкала 40/24/16/13', (
      tester,
    ) async {
      final styles = [
        AppAmountStyles.xl,
        AppAmountStyles.l,
        AppAmountStyles.m,
        AppAmountStyles.s,
      ];
      expect(styles.map((s) => s.fontSize), [40, 24, 16, 13]);
      for (final s in styles) {
        expect(s.fontFeatures, contains(const FontFeature.tabularFigures()));
      }
    });
  });
}
