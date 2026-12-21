import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ethnocount/core/extensions/context_x.dart';

void main() {
  group('WindowSizeClass.fromWidth — границы M3', () {
    final cases = <double, WindowSizeClass>{
      0: WindowSizeClass.compact,
      360: WindowSizeClass.compact,
      599.9: WindowSizeClass.compact,
      600: WindowSizeClass.medium,
      768: WindowSizeClass.medium,
      839.9: WindowSizeClass.medium,
      840: WindowSizeClass.expanded,
      1024: WindowSizeClass.expanded,
      1199.9: WindowSizeClass.expanded,
      1200: WindowSizeClass.large,
      1440: WindowSizeClass.large,
      1599.9: WindowSizeClass.large,
      1600: WindowSizeClass.xlarge,
      1920: WindowSizeClass.xlarge,
    };
    cases.forEach((width, expected) {
      test('$width → ${expected.name}', () {
        expect(WindowSizeClass.fromWidth(width), expected);
      });
    });

    test('minWidth каждого класса попадает в сам класс', () {
      for (final c in WindowSizeClass.values) {
        expect(WindowSizeClass.fromWidth(c.minWidth), c);
      }
    });
  });

  group('свойства классов', () {
    test('ровно один режим навигации на класс', () {
      for (final c in WindowSizeClass.values) {
        final modes = [
          c.usesBottomBar,
          c.usesNavRail,
          c.usesSidebar,
        ].where((m) => m).length;
        expect(modes, 1, reason: c.name);
      }
      expect(WindowSizeClass.compact.usesBottomBar, isTrue);
      expect(WindowSizeClass.medium.usesNavRail, isTrue);
      expect(WindowSizeClass.expanded.usesNavRail, isTrue);
      expect(WindowSizeClass.large.usesSidebar, isTrue);
      expect(WindowSizeClass.xlarge.usesSidebar, isTrue);
    });

    test('сравнение, колонки, отступы', () {
      expect(
        WindowSizeClass.expanded.isAtLeast(WindowSizeClass.medium),
        isTrue,
      );
      expect(WindowSizeClass.medium.isAtLeast(WindowSizeClass.medium), isTrue);
      expect(
        WindowSizeClass.compact.isSmallerThan(WindowSizeClass.medium),
        isTrue,
      );
      expect(
        WindowSizeClass.large.isSmallerThan(WindowSizeClass.large),
        isFalse,
      );
      expect(WindowSizeClass.compact.columns, 4);
      expect(WindowSizeClass.medium.columns, 8);
      expect(WindowSizeClass.expanded.columns, 12);
      expect(WindowSizeClass.compact.gutter, 16);
      expect(WindowSizeClass.large.gutter, 24);
      expect(WindowSizeClass.compact.pagePadding, 16);
      expect(WindowSizeClass.xlarge.pagePadding, 32);
    });

    test('BoxConstraints.windowSize — по ширине области контента', () {
      expect(
        const BoxConstraints(maxWidth: 1191).windowSize,
        WindowSizeClass.expanded,
      );
      expect(
        const BoxConstraints(maxWidth: 380).windowSize,
        WindowSizeClass.compact,
      );
    });
  });

  group('context.windowSize и совместимость legacy-хелперов', () {
    Future<BuildContext> pumpAt(WidgetTester tester, double width) async {
      late BuildContext captured;
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(size: Size(width, 800)),
          child: Builder(
            builder: (context) {
              captured = context;
              return const SizedBox();
            },
          ),
        ),
      );
      return captured;
    }

    testWidgets('360 / 768 / 1024 / 1440 / 1920', (tester) async {
      var ctx = await pumpAt(tester, 360);
      expect(ctx.windowSize, WindowSizeClass.compact);
      expect(ctx.isMobile, isTrue);
      expect(ctx.isDesktop, isFalse);

      ctx = await pumpAt(tester, 768);
      expect(ctx.windowSize, WindowSizeClass.medium);
      expect(ctx.isTablet, isTrue);
      expect(ctx.isDesktop, isFalse);

      ctx = await pumpAt(tester, 1024);
      expect(ctx.windowSize, WindowSizeClass.expanded);
      expect(ctx.isDesktop, isFalse);

      ctx = await pumpAt(tester, 1440);
      expect(ctx.windowSize, WindowSizeClass.large);
      // isDesktop (≥ 1200) совпадает с режимом сайдбара.
      expect(ctx.isDesktop, isTrue);
      expect(ctx.windowSize.usesSidebar, ctx.isDesktop);
      expect(ctx.isWidescreen, isFalse);

      ctx = await pumpAt(tester, 1920);
      expect(ctx.windowSize, WindowSizeClass.xlarge);
      expect(ctx.isDesktop, isTrue);
      expect(ctx.isWidescreen, isTrue);
    });
  });
}
