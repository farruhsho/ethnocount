import 'package:flutter/widgets.dart';

import 'package:ethnocount/core/constants/app_colors.dart';
import 'package:ethnocount/presentation/splash/brand_wordmark_paths.dart';

/// Цвета сплэша — тёмная палитра [AppColors], а не роли темы: до первого
/// кадра тема пользователя ещё неизвестна, а нативный сплэш и HTML-лоадер
/// всегда тёмные (#0A0E17). Светлая тема включается уже после сплэша.
abstract final class SplashPalette {
  static const Color background = AppColors.darkBg;
  static const Color card = AppColors.darkCard;
  static const Color border = AppColors.darkBorder;
  static const Color primary = AppColors.primary;
  static const Color primaryAccent = AppColors.primaryAccent;
  static const Color secondary = AppColors.secondary;
  static const Color textPrimary = AppColors.darkTextPrimary;
  static const Color textSecondary = AppColors.darkTextSecondary;
  static const Color textTertiary = AppColors.darkTextTertiary;
  static const Color textDisabled = AppColors.darkTextDisabled;
  static const Color error = AppColors.error;
  static const Color warning = AppColors.warning;
}

/// Знак EthnoLogistics: скруглённый квадрат и две встречные стрелки
/// (primary вправо, secondary влево).
///
/// Геометрия задана в сетке 96×96 и совпадает с `assets/icons/ethno_mark.svg`,
/// инлайновым SVG в `web/index.html` и PNG нативного сплэша
/// (`deploy/web/tools/brand_assets.py`). Рисуется синхронно, без ассетов,
/// поэтому первый кадр Flutter совпадает с нативным сплэшем пиксель в пиксель.
class EthnoBrandMark extends StatelessWidget {
  const EthnoBrandMark({super.key, this.size = 96});

  /// Сторона квадрата в логических пикселях (96 — размер сплэша).
  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'EthnoLogistics',
      image: true,
      child: SizedBox.square(
        dimension: size,
        child: const CustomPaint(painter: EthnoBrandMarkPainter()),
      ),
    );
  }
}

/// [CustomPainter] знака (см. [EthnoBrandMark]).
class EthnoBrandMarkPainter extends CustomPainter {
  const EthnoBrandMarkPainter();

  static const double _grid = 96;
  static const double _radius = 24;
  static const double _borderWidth = 1.5;
  static const double _stroke = 7;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.shortestSide / _grid;
    canvas.save();
    canvas.translate(
      (size.width - _grid * k) / 2,
      (size.height - _grid * k) / 2,
    );
    canvas.scale(k);

    final outer = RRect.fromRectAndRadius(
      const Rect.fromLTWH(0, 0, _grid, _grid),
      const Radius.circular(_radius),
    );
    canvas.drawRRect(outer, Paint()..color = SplashPalette.border);
    canvas.drawRRect(
      outer.deflate(_borderWidth),
      Paint()..color = SplashPalette.card,
    );

    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    // Верхняя стрелка → (primary): M26 37H66 M56 27L66 37L56 47
    canvas.drawPath(
      Path()
        ..moveTo(26, 37)
        ..lineTo(66, 37)
        ..moveTo(56, 27)
        ..lineTo(66, 37)
        ..lineTo(56, 47),
      stroke..color = SplashPalette.primary,
    );
    // Нижняя стрелка ← (secondary): M70 59H30 M40 49L30 59L40 69
    canvas.drawPath(
      Path()
        ..moveTo(70, 59)
        ..lineTo(30, 59)
        ..moveTo(40, 49)
        ..lineTo(30, 59)
        ..lineTo(40, 69),
      stroke..color = SplashPalette.secondary,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant EthnoBrandMarkPainter oldDelegate) => false;
}

/// Wordmark «ETHNO / LOGISTICS» контурами глифов Inter.
///
/// Не зависит от загрузки шрифтов (на вебе `google_fonts` грузит файлы
/// асинхронно), поэтому совпадает с HTML-лоадером с первого кадра.
class EthnoWordmark extends StatelessWidget {
  const EthnoWordmark({super.key, this.width = kWordmarkDesignWidth});

  /// Ширина в логических пикселях; высота — пропорционально макету.
  final double width;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'EthnoLogistics',
      child: SizedBox(
        width: width,
        height: width * kWordmarkDesignHeight / kWordmarkDesignWidth,
        child: const CustomPaint(painter: EthnoWordmarkPainter()),
      ),
    );
  }
}

/// [CustomPainter] wordmark (см. [EthnoWordmark]).
class EthnoWordmarkPainter extends CustomPainter {
  const EthnoWordmarkPainter({
    this.line1Color = SplashPalette.textPrimary,
    this.line2Color = SplashPalette.textSecondary,
  });

  final Color line1Color;
  final Color line2Color;

  static final Path _line1 = decodeWordmarkPath(kWordmarkLine1);
  static final Path _line2 = decodeWordmarkPath(kWordmarkLine2);

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / kWordmarkDesignWidth;
    canvas.save();
    canvas.scale(k);
    canvas.drawPath(_line1, Paint()..color = line1Color);
    canvas.drawPath(_line2, Paint()..color = line2Color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant EthnoWordmarkPainter oldDelegate) =>
      oldDelegate.line1Color != line1Color ||
      oldDelegate.line2Color != line2Color;
}

/// Декодирует компактный список команд из `brand_wordmark_paths.dart`
/// в [Path] (контуры TrueType — квадратичные Безье).
Path decodeWordmarkPath(List<double> ops) {
  final path = Path()..fillType = PathFillType.nonZero;
  var i = 0;
  while (i < ops.length) {
    final op = ops[i++].toInt();
    switch (op) {
      case 0:
        path.moveTo(ops[i], ops[i + 1]);
        i += 2;
      case 1:
        path.lineTo(ops[i], ops[i + 1]);
        i += 2;
      case 2:
        path.quadraticBezierTo(ops[i], ops[i + 1], ops[i + 2], ops[i + 3]);
        i += 4;
      case 3:
        path.cubicTo(
          ops[i],
          ops[i + 1],
          ops[i + 2],
          ops[i + 3],
          ops[i + 4],
          ops[i + 5],
        );
        i += 6;
      case 4:
        path.close();
      default:
        throw StateError('Неизвестная команда контура: $op');
    }
  }
  return path;
}
