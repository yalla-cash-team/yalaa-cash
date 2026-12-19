import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Shared sign-in design tokens for the customer, merchant and admin apps.
///
/// One palette, one motion vocabulary and one brand motif (the coin rings:
/// concentric rings behind the logo, like a coin dropped into water or the
/// pulse of a QR scan). Each app composes its own layout from these.
abstract final class YcBrand {
  /// Text and the merchant's primary button.
  static const ink = Color(0xFF0E2A3B);

  /// Secondary text on light surfaces.
  static const inkMuted = Color(0xFF5A7080);

  /// The main action colour.
  static const signal = Color(0xFF0B7EB0);

  /// Focus rings, the coin rings and highlights.
  static const sky = Color(0xFF1EA7E0);

  /// Input fill and quiet surfaces.
  static const mist = Color(0xFFEEF6FA);

  /// Hairlines and field borders on light surfaces.
  static const line = Color(0xFFDCE7EE);

  /// Used once per flow, for a completed moment.
  static const gold = Color(0xFFE7A93E);

  /// Light page background.
  static const page = Color(0xFFF6F9FB);

  /// Dark page, surface and raised surface.
  static const darkPage = Color(0xFF0A1822);
  static const darkSurface = Color(0xFF10232F);
  static const darkRaised = Color(0xFF173141);
  static const darkLine = Color(0xFF24404F);
}

/// Motion timings and curves shared by every sign-in screen.
abstract final class YcAuthMotion {
  /// The whole entrance sequence (logo, then the form, staggered).
  static const entrance = Duration(milliseconds: 900);

  /// Moving between steps of a flow.
  static const step = Duration(milliseconds: 320);

  /// Field focus, button hover and press.
  static const focus = Duration(milliseconds: 180);

  /// Errors and helper messages appearing.
  static const message = Duration(milliseconds: 240);

  static const Curve enter = Curves.easeOutCubic;
  static const Curve emphasized = Curves.easeOutQuart;

  /// True when the platform asks for reduced motion.
  static bool reduced(BuildContext context) =>
      (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
      (MediaQuery.maybeAccessibleNavigationOf(context) ?? false);

  /// [duration], or zero under reduced motion.
  static Duration resolve(BuildContext context, Duration duration) =>
      reduced(context) ? Duration.zero : duration;
}

/// Fades and lifts [child] in over a slice of [animation] (0..1).
///
/// [order] picks the slice: item 0 starts first, each next one 0.09 later.
/// The child is never hidden from input: the animation only changes paint.
class YcEntrance extends StatelessWidget {
  const YcEntrance({
    required this.animation,
    required this.child,
    this.order = 0,
    this.rise = 12,
    super.key,
  });

  final Animation<double> animation;
  final int order;
  final double rise;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final start = (order * .09).clamp(0.0, .55);
    final slice = Interval(start, start + .45, curve: YcAuthMotion.enter);
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final value = slice.transform(animation.value);
        return Opacity(
          opacity: value,
          alwaysIncludeSemantics: true,
          child: Transform.translate(
            offset: Offset(0, rise * (1 - value)),
            child: child,
          ),
        );
      },
    );
  }
}

/// The logo with the coin rings centred on it. The rings paint outside this
/// box and behind whatever follows it, and take no space in the layout.
class YcRingedLogo extends StatelessWidget {
  const YcRingedLogo({
    required this.size,
    required this.child,
    this.motion = YallaRingsMotion.ripple,
    this.rings = 5,
    this.spacing,
    this.opacity = .24,
    this.dashed = false,
    super.key,
  });

  /// Height of the logo; ring sizes follow it.
  final double size;
  final Widget child;
  final YallaRingsMotion motion;
  final int rings;

  /// Distance between rings; defaults to a share of [size].
  final double? spacing;
  final double opacity;
  final bool dashed;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: YallaRings(
            center: Alignment.center,
            motion: motion,
            color: dark ? YcBrand.sky : YcBrand.signal,
            rings: rings,
            firstRadius: size * .92,
            spacing: spacing ?? size * .62,
            opacity: opacity,
            dashed: dashed,
          ),
        ),
        child,
      ],
    );
  }
}

/// How the coin rings move.
enum YallaRingsMotion {
  /// Painted once, still.
  still,

  /// The rings spread out once from the centre, then rest.
  ripple,

  /// Dashed rings turning slowly and coming to rest after a while, so an
  /// idle sign-in page does not keep repainting.
  drift,
}

/// The brand motif: thin concentric rings centred on [center] (a point in
/// the painted box, in [Alignment] terms, so it can sit beyond an edge).
/// Reduced motion always paints the still, final state.
class YallaRings extends StatefulWidget {
  const YallaRings({
    this.center = const Alignment(1, -1),
    this.motion = YallaRingsMotion.still,
    this.color = YcBrand.sky,
    this.rings = 5,
    this.firstRadius = 70,
    this.spacing = 38,
    this.opacity = .22,
    this.dashed = false,
    super.key,
  });

  final Alignment center;
  final YallaRingsMotion motion;
  final Color color;
  final int rings;
  final double firstRadius;
  final double spacing;

  /// Opacity of the innermost ring; outer rings fade towards zero.
  final double opacity;
  final bool dashed;

  @override
  State<YallaRings> createState() => _YallaRingsState();
}

class _YallaRingsState extends State<YallaRings>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.motion == YallaRingsMotion.drift
        ? const Duration(seconds: 40)
        : const Duration(milliseconds: 1400),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = YcAuthMotion.reduced(context);
    if (reduced || widget.motion == YallaRingsMotion.still) {
      _controller
        ..stop()
        ..value = 1;
      return;
    }
    if (_started) return;
    _started = true;
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _RingsPainter(
              progress: _controller,
              center: widget.center,
              motion: widget.motion,
              color: widget.color,
              rings: widget.rings,
              firstRadius: widget.firstRadius,
              spacing: widget.spacing,
              opacity: widget.opacity,
              dashed: widget.dashed,
            ),
            child: const SizedBox.expand(),
          ),
        ),
      );
}

class _RingsPainter extends CustomPainter {
  _RingsPainter({
    required this.progress,
    required this.center,
    required this.motion,
    required this.color,
    required this.rings,
    required this.firstRadius,
    required this.spacing,
    required this.opacity,
    required this.dashed,
  }) : super(repaint: progress);

  final Animation<double> progress;
  final Alignment center;
  final YallaRingsMotion motion;
  final Color color;
  final int rings;
  final double firstRadius;
  final double spacing;
  final double opacity;
  final bool dashed;

  @override
  void paint(Canvas canvas, Size size) {
    final origin = center.alongSize(size);
    final t = progress.value;
    for (var i = 0; i < rings; i++) {
      final fade = 1 - i / rings;
      var radius = firstRadius + i * spacing;
      var alpha = opacity * fade;
      if (motion == YallaRingsMotion.ripple) {
        // Each ring arrives a little after the one inside it.
        final local = ((t - i * .1) / .6).clamp(0.0, 1.0);
        final eased = Curves.easeOutCubic.transform(local);
        radius = radius * (.72 + .28 * eased);
        alpha = alpha * eased;
      }
      if (motion == YallaRingsMotion.drift) {
        // Appear within the first second, one ring after another.
        alpha *= ((t * 40 - i * .12) / .7).clamp(0.0, 1.0);
      }
      if (alpha <= 0.002) continue;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = i == 0 ? 1.4 : 1
        ..color = color.withValues(alpha: alpha)
        ..isAntiAlias = true;
      final rect = Rect.fromCircle(center: origin, radius: radius);
      if (!dashed) {
        canvas.drawCircle(origin, radius, paint);
        continue;
      }
      // Dashed ring; neighbouring rings turn in opposite directions.
      final direction = i.isEven ? 1 : -1;
      final turn = motion == YallaRingsMotion.drift
          ? Curves.easeOutSine.transform(t) *
              math.pi *
              direction /
              (1.4 + i * .3)
          : 0.0;
      final segments = 18 + i * 6;
      final step = 2 * math.pi / segments;
      final sweep = step * (i.isEven ? .55 : .3);
      for (var k = 0; k < segments; k++) {
        canvas.drawArc(rect, turn + k * step, sweep, false, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_RingsPainter old) =>
      old.center != center ||
      old.color != color ||
      old.rings != rings ||
      old.opacity != opacity ||
      old.dashed != dashed ||
      old.motion != motion;
}
