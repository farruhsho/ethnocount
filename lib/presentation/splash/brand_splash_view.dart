import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:ethnocount/core/icons/app_icons.dart';
import 'package:ethnocount/presentation/splash/boot_progress.dart';
import 'package:ethnocount/presentation/splash/brand_mark.dart';

/// Тон строки статуса под шагами.
enum SplashMessageTone { info, warning, error }

/// Экран сплэша EthnoLogistics — один вид на всех этапах запуска.
///
/// Фон `#0A0E17` и знак 96×96 стоят ровно в центре окна, как в нативном
/// сплэше (flutter_native_splash) и HTML-лоадере (`web/index.html`), поэтому
/// переход между ними не виден. Под знаком: wordmark, полоска прогресса
/// (появляется, если ждём дольше 600 мс), реальные шаги загрузки, строка
/// статуса и кнопки.
///
/// Виджет не требует `MaterialApp`: его показывают и до запуска приложения
/// (см. `AppBootstrap`).
class BrandSplashView extends StatefulWidget {
  const BrandSplashView({
    super.key,
    this.steps = const <SplashStep>[],
    this.message,
    this.messageTone = SplashMessageTone.info,
    this.busy = true,
    this.onRetry,
    this.onContinue,
    this.retryLabel = 'Повторить',
    this.continueLabel = 'Продолжить',
  });

  /// Шаги загрузки («Сессия → Курсы и филиалы → Остатки»).
  final List<SplashStep> steps;

  /// Строка статуса (например, про медленную сеть).
  final String? message;
  final SplashMessageTone messageTone;

  /// Идёт загрузка: показывать полоску прогресса (после 600 мс).
  final bool busy;

  /// Кнопка «Повторить» (null — не показывать).
  final VoidCallback? onRetry;

  /// Кнопка «Продолжить» без ожидания (null — не показывать).
  final VoidCallback? onContinue;

  final String retryLabel;
  final String continueLabel;

  /// Отступ от центра знака до верха блока под знаком.
  static const double contentOffset = 48 + 24;

  @override
  State<BrandSplashView> createState() => _BrandSplashViewState();
}

class _BrandSplashViewState extends State<BrandSplashView>
    with TickerProviderStateMixin {
  // 240–600 мс: проявляется блок под знаком; > 600 мс — полоска прогресса.
  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  );
  late final Animation<double> _contentOpacity = CurvedAnimation(
    parent: _intro,
    curve: const Interval(0.4, 1, curve: Curves.easeOut),
  );
  late final Animation<Offset> _contentSlide = Tween<Offset>(
    begin: const Offset(0, 8),
    end: Offset.zero,
  ).animate(CurvedAnimation(
    parent: _intro,
    curve: const Interval(0.4, 1, curve: Curves.easeOutCubic),
  ));
  late final AnimationController _bar = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  bool _reducedMotion = false;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (_started && reduced == _reducedMotion) return;
    _started = true;
    _reducedMotion = reduced;
    if (reduced) {
      _intro.value = 1;
    } else if (_intro.value == 0) {
      _intro.forward();
    }
    _syncBar();
  }

  @override
  void didUpdateWidget(covariant BrandSplashView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.busy != widget.busy) _syncBar();
  }

  void _syncBar() {
    if (_reducedMotion || !widget.busy) {
      _bar.stop();
    } else if (!_bar.isAnimating) {
      _bar.repeat();
    }
  }

  @override
  void dispose() {
    _intro.dispose();
    _bar.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: SplashPalette.background,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth;
          final h = constraints.maxHeight;
          final cx = w / 2;
          final cy = h / 2;
          return Stack(
            children: [
              Positioned(
                left: cx - 48,
                top: cy - 48,
                child: const EthnoBrandMark(size: 96),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: cy + BrandSplashView.contentOffset,
                bottom: 0,
                child: _buildBelowMark(context),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildBelowMark(BuildContext context) {
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const EthnoWordmark(),
        const SizedBox(height: 20),
        SizedBox(
          height: 3,
          child: widget.busy ? _ProgressBar(animation: _bar, intro: _intro) : null,
        ),
        if (widget.steps.isNotEmpty) ...[
          const SizedBox(height: 16),
          _StepsRow(steps: widget.steps, reducedMotion: _reducedMotion),
        ],
        if (widget.message != null) ...[
          const SizedBox(height: 14),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340),
            child: Text(
              widget.message!,
              textAlign: TextAlign.center,
              style: _textStyle(
                13,
                FontWeight.w400,
                switch (widget.messageTone) {
                  SplashMessageTone.info => SplashPalette.textSecondary,
                  SplashMessageTone.warning => SplashPalette.warning,
                  SplashMessageTone.error => SplashPalette.error,
                },
              ).copyWith(height: 1.45),
            ),
          ),
        ],
        if (widget.onRetry != null || widget.onContinue != null) ...[
          const SizedBox(height: 16),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              if (widget.onRetry != null)
                _SplashButton(
                  label: widget.retryLabel,
                  icon: AppIcons.refresh,
                  primary: true,
                  onPressed: widget.onRetry!,
                ),
              if (widget.onContinue != null)
                _SplashButton(
                  label: widget.continueLabel,
                  primary: false,
                  onPressed: widget.onContinue!,
                ),
            ],
          ),
        ],
      ],
    );

    return Semantics(
      liveRegion: true,
      container: true,
      child: SingleChildScrollView(
        physics: const ClampingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Center(
          child: AnimatedBuilder(
            animation: _intro,
            builder: (context, child) => Opacity(
              opacity: _contentOpacity.value,
              child: Transform.translate(
                offset: _contentSlide.value,
                child: child,
              ),
            ),
            child: content,
          ),
        ),
      ),
    );
  }
}

TextStyle _textStyle(double size, FontWeight weight, Color color) {
  return GoogleFonts.inter(
    fontSize: size,
    fontWeight: weight,
    color: color,
    height: 1.3,
    decoration: TextDecoration.none,
  );
}

class _ProgressBar extends StatelessWidget {
  const _ProgressBar({required this.animation, required this.intro});

  final Animation<double> animation;
  final AnimationController intro;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([animation, intro]),
      builder: (context, _) {
        // Полоска появляется только к 600 мс: быстрый вход её не покажет.
        final visible = intro.value >= 1;
        return AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: SizedBox(
              width: 120,
              height: 3,
              child: CustomPaint(
                painter: _BarPainter(
                  t: animation.value,
                  indeterminate: animation.isAnimating,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _BarPainter extends CustomPainter {
  const _BarPainter({required this.t, required this.indeterminate});

  final double t;
  final bool indeterminate;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = SplashPalette.card);
    final barWidth = indeterminate ? size.width * 0.4 : size.width;
    final left = indeterminate ? -barWidth + (size.width + barWidth) * t : 0.0;
    final rect = Rect.fromLTWH(left, 0, barWidth, size.height);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          colors: [SplashPalette.primary, SplashPalette.primaryAccent],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _BarPainter oldDelegate) =>
      oldDelegate.t != t || oldDelegate.indeterminate != indeterminate;
}

class _StepsRow extends StatelessWidget {
  const _StepsRow({required this.steps, required this.reducedMotion});

  final List<SplashStep> steps;
  final bool reducedMotion;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (var i = 0; i < steps.length; i++) {
      if (i > 0) {
        children.add(const Padding(
          padding: EdgeInsets.symmetric(horizontal: 6),
          child: Icon(
            AppIcons.chevron_right,
            size: 12,
            color: SplashPalette.textDisabled,
          ),
        ));
      }
      children.add(_StepChip(step: steps[i]));
    }
    final label = steps
        .map((s) => '${s.label}: ${switch (s.status) {
              SplashStepStatus.pending => 'ожидание',
              SplashStepStatus.active => 'загрузка',
              SplashStepStatus.done => 'готово',
              SplashStepStatus.failed => 'ошибка',
            }}')
        .join(', ');
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: 6,
        children: children,
      ),
    );
  }
}

class _StepChip extends StatelessWidget {
  const _StepChip({required this.step});

  final SplashStep step;

  @override
  Widget build(BuildContext context) {
    final (Color color, Widget leading) = switch (step.status) {
      SplashStepStatus.done => (
          SplashPalette.textSecondary,
          const Icon(AppIcons.check, size: 13, color: SplashPalette.primary),
        ),
      SplashStepStatus.active => (
          SplashPalette.textPrimary,
          const _Dot(color: SplashPalette.primary),
        ),
      SplashStepStatus.failed => (
          SplashPalette.error,
          const Icon(AppIcons.error_outline, size: 13, color: SplashPalette.error),
        ),
      SplashStepStatus.pending => (
          SplashPalette.textTertiary,
          const _Dot(color: SplashPalette.textDisabled),
        ),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(width: 14, height: 14, child: Center(child: leading)),
        const SizedBox(width: 5),
        Text(step.label, style: _textStyle(12.5, FontWeight.w500, color)),
      ],
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      child: const SizedBox.square(dimension: 6),
    );
  }
}

class _SplashButton extends StatelessWidget {
  const _SplashButton({
    required this.label,
    required this.onPressed,
    required this.primary,
    this.icon,
  });

  final String label;
  final IconData? icon;
  final bool primary;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final fg = primary ? SplashPalette.background : SplashPalette.textPrimary;
    // Material(type: transparency) — чтобы InkWell работал и без MaterialApp.
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: Ink(
          decoration: BoxDecoration(
            color: primary ? SplashPalette.primary : SplashPalette.card,
            borderRadius: BorderRadius.circular(12),
            border: primary
                ? null
                : Border.all(color: SplashPalette.textTertiary),
          ),
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44, minWidth: 120),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (icon != null) ...[
                      Icon(icon, size: 16, color: fg),
                      const SizedBox(width: 8),
                    ],
                    Text(label, style: _textStyle(14, FontWeight.w600, fg)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
