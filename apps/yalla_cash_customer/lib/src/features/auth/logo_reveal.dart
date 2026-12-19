import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';

/// The sign-in screen's opening, as slices of one 0..1 controller.
///
/// Everything leaves from the foot of the sail and comes home together: the
/// sail is struck first, the ring closes around it from both sides, the arms
/// and the head land, and the camera stops on that same beat. Only then does
/// light cross the finished logo and the page follow.
abstract final class AuthOpening {
  static const duration = Duration(milliseconds: 3000);

  /// What is left of the opening once the person touches the screen.
  static const skip = Duration(milliseconds: 260);

  /// Leaves fast, lands long.
  static const travel = Cubic(.16, 1, .3, 1);

  /// Gathers, runs, settles: for shapes that are drawn.
  static const draw = Cubic(.6, .04, .18, 1);

  /// Text and controls.
  static const settle = Cubic(.22, 1, .36, 1);

  static const camera = Interval(0, .60, curve: Cubic(.3, 0, .1, 1));
  static const sail = Interval(.02, .36, curve: draw);
  static const ring = Interval(.10, .52, curve: draw);
  static const body = Interval(.30, .56, curve: travel);
  static const head = Interval(.38, .60, curve: travel);
  static const light = Interval(.60, .84, curve: Cubic(.45, .05, .35, 1));
  static const slogan = Interval(.62, .84, curve: Cubic(.4, 0, .2, 1));

  /// The name's letters, left to right.
  static Interval letter(int index) =>
      Interval(.47 + index * .016, .65 + index * .016, curve: travel);

  /// Description, mode switch, Google, phone.
  static Interval item(int order) =>
      Interval(.70 + order * .035, .895 + order * .035, curve: settle);
}

/// Fades and lifts [child] in. It takes taps from the first frame.
class AuthReveal extends StatelessWidget {
  const AuthReveal({
    required this.animation,
    required this.order,
    required this.child,
    super.key,
  });

  final Animation<double> animation;
  final int order;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final slice = AuthOpening.item(order);
    return AnimatedBuilder(
      animation: animation,
      child: RepaintBoundary(child: child),
      builder: (context, child) {
        final value = slice.transform(animation.value);
        return Opacity(
          opacity: value,
          alwaysIncludeSemantics: true,
          child: Transform.translate(
            offset: Offset(0, 22 * (1 - value)),
            child: child,
          ),
        );
      },
    );
  }
}

/// Uncovers the slogan in reading direction, right to left, behind a soft
/// edge. The words are never split, so the Arabic shaping stays intact.
class AuthSloganReveal extends StatelessWidget {
  const AuthSloganReveal({
    required this.animation,
    required this.child,
    super.key,
  });

  final Animation<double> animation;
  final Widget child;

  static const _edge = .35;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: animation,
        child: RepaintBoundary(child: child),
        builder: (context, child) {
          final value = AuthOpening.slogan.transform(animation.value);
          if (value >= 1) return child!;
          final front = value * (1 + _edge);
          return Opacity(
            opacity: value == 0 ? 0 : 1,
            alwaysIncludeSemantics: true,
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (bounds) => LinearGradient(
                begin: Alignment.centerRight,
                end: Alignment.centerLeft,
                colors: const [Color(0xFFFFFFFF), Color(0x00FFFFFF)],
                stops: [
                  (front - _edge).clamp(0.0, 1.0),
                  front.clamp(0.0, 1.0),
                ],
              ).createShader(bounds),
              child: child,
            ),
          );
        },
      );
}

/// The original logo, assembled from its own parts.
///
/// Each part is the original picture behind a mask, so shapes, colours and
/// proportions are never redrawn, and the finished frame is that picture
/// untouched. One painter follows the controller, so no widget is rebuilt
/// while it plays.
class YallaLogoReveal extends StatefulWidget {
  const YallaLogoReveal({
    required this.animation,
    required this.height,
    super.key,
  });

  final Animation<double> animation;
  final double height;

  @override
  State<YallaLogoReveal> createState() => _YallaLogoRevealState();
}

class _YallaLogoRevealState extends State<YallaLogoReveal> {
  static const _picture = AssetImage('assets/images/yalla_cash_logo.png',
      package: 'yalla_cash_core');

  ImageStream? _stream;
  ImageInfo? _info;
  late final _listener = ImageStreamListener((info, _) {
    _info?.dispose();
    setState(() => _info = info);
  });

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final stream = _picture.resolve(createLocalImageConfiguration(context));
    if (stream.key == _stream?.key) return;
    _stream?.removeListener(_listener);
    _stream = stream..addListener(_listener);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _info?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Yalla Cash',
        image: true,
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size(widget.height * _Art.width / _Art.height, widget.height),
            painter: _LogoPainter(widget.animation, _info?.image),
          ),
        ),
      );
}

class _LogoPainter extends CustomPainter {
  _LogoPainter(this.animation, this.image) : super(repaint: animation);

  final Animation<double> animation;
  final ui.Image? image;

  static final _glow = Color.lerp(YcBrand.sky, Colors.white, .5)!;

  @override
  void paint(Canvas canvas, Size size) {
    final image = this.image;
    if (image == null) return;
    final t = animation.value;
    canvas.scale(size.height / _Art.height);
    final light = AuthOpening.light.transform(t);
    if (light >= 1) return _picture(canvas, image);

    if (light > 0) canvas.saveLayer(_Art.bounds, Paint());
    _mark(canvas, image, t);
    _name(canvas, image, t);
    if (light > 0) {
      _light(canvas, light);
      canvas.restore();
    }
  }

  void _picture(Canvas canvas, ui.Image image, [double opacity = 1]) =>
      canvas.drawImageRect(
        image,
        Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
        _Art.bounds,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..color = Color.fromRGBO(0, 0, 0, opacity),
      );

  void _mark(Canvas canvas, ui.Image image, double t) {
    canvas.save();
    // The camera eases back and stops as the last part lands.
    final zoom = 1.16 - .16 * AuthOpening.camera.transform(t);
    canvas
      ..translate(_Art.ringCentre.dx, _Art.ringCentre.dy)
      ..scale(zoom)
      ..translate(-_Art.ringCentre.dx, -_Art.ringCentre.dy);

    _ring(canvas, image, AuthOpening.ring.transform(t));
    _part(canvas, image, t, AuthOpening.sail,
        from: const Offset(-58, 112),
        region: _Art.sail,
        mask: (p) => _Art.circle(_Art.sailFoot, 600 * p));
    _part(canvas, image, t, AuthOpening.body,
        from: const Offset(-54, 46), mask: _Art.body);
    _part(canvas, image, t, AuthOpening.head,
        from: const Offset(58, -84),
        bend: 1.7,
        mask: (p) => _Art.circle(_Art.headCentre, 10 + 30 * p));
    canvas.restore();
  }

  /// One part on its way home, with two faint positions just behind it that
  /// close up as it slows down, the way a camera sees fast movement.
  void _part(
    Canvas canvas,
    ui.Image image,
    double t,
    Interval slice, {
    required Offset from,
    required Path Function(double) mask,
    Path? region,
    double bend = 1,
  }) {
    for (final (lag, opacity) in const [(.030, .10), (.015, .22), (.0, 1.0)]) {
      final p = slice.transform((t - lag).clamp(0.0, 1.0));
      if (p <= 0 || (lag > 0 && p >= .995)) continue;
      canvas
        ..save()
        ..translate(from.dx * (1 - p), from.dy * math.pow(1 - p, bend));
      if (region != null) canvas.clipPath(region);
      canvas.clipPath(mask(p));
      _picture(canvas, image, opacity * (p * 5).clamp(0.0, 1.0));
      canvas.restore();
    }
  }

  /// Both halves run out from the foot of the sail and close around it, each
  /// led by a short stretch of light.
  void _ring(Canvas canvas, ui.Image image, double p) {
    if (p <= 0) return;
    final lead = ((1 - p) * 1.6).clamp(0.0, 1.0);
    canvas
      ..save()
      ..clipPath(_Art.aroundSail);
    for (final (start, sweep) in _Art.ringHalves) {
      canvas
        ..save()
        ..clipPath(_Art.ringPart(start, sweep * p));
      if (lead > .01) canvas.saveLayer(_Art.bounds, Paint());
      _picture(canvas, image);
      if (lead > .01) {
        final front = (start + sweep * p) * math.pi / 180;
        const trail = 60 * math.pi / 180;
        final bright = _glow.withValues(alpha: lead);
        final clear = _glow.withValues(alpha: 0);
        final forward = sweep > 0;
        canvas
          ..drawRect(
            _Art.bounds,
            Paint()
              ..blendMode = BlendMode.srcATop
              ..shader = ui.Gradient.sweep(
                _Art.ringCentre,
                forward ? [clear, bright] : [bright, clear],
                null,
                TileMode.clamp,
                forward ? front - trail : front,
                forward ? front : front + trail,
              ),
          )
          ..restore();
      }
      canvas.restore();
    }
    canvas.restore();
  }

  /// The letters rise one after the other from behind their baseline.
  void _name(Canvas canvas, ui.Image image, double t) {
    if (AuthOpening.letter(0).transform(t) <= 0) return;
    canvas
      ..save()
      ..clipRect(_Art.name);
    for (var i = 0; i < _Art.letters.length; i++) {
      final p = AuthOpening.letter(i).transform(t);
      if (p <= 0) continue;
      canvas
        ..save()
        ..translate(0, 128 * (1 - p))
        ..clipPath(_Art.letters[i]);
      _picture(canvas, image);
      canvas.restore();
    }
    canvas.restore();
  }

  /// Blue light crossing the finished logo, its edge parallel to the sail.
  void _light(Canvas canvas, double p) {
    const across = Offset(.887, .462);
    const half = 210.0;
    final centre = -half + (_Art.reach + 2 * half) * p;
    final clear = _glow.withValues(alpha: 0);
    final soft = _glow.withValues(alpha: .5);
    canvas.drawRect(
      _Art.bounds,
      Paint()
        ..blendMode = BlendMode.srcATop
        ..shader = ui.Gradient.linear(
          across * (centre - half),
          across * (centre + half),
          [clear, soft, const Color(0xE6D6F1FF), soft, clear],
          const [0, .40, .5, .60, 1],
        ),
    );
  }

  @override
  bool shouldRepaint(_LogoPainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.animation != animation;
}

/// Where the parts are in `yalla_cash_logo.png`, in its own pixels. The lines
/// run through the empty gaps between the parts.
abstract final class _Art {
  static const width = 694.0;
  static const height = 715.0;
  static const bounds = Rect.fromLTWH(0, 0, width, height);

  /// How far the logo extends in the direction the light travels.
  static const reach = 947.0;

  static const ringCentre = Offset(365.7, 340.3);
  static const headCentre = Offset(448.5, 289.5);
  static const sailFoot = Offset(206, 522);

  /// Start angle and sweep in degrees: the left half runs up to the top, the
  /// right half underneath.
  static const ringHalves = [(133.0, 138.0), (131.0, -135.0)];

  static const _sail = [
    Offset(467, -4), Offset(484, -4), Offset(480, 5), Offset(415, 107), //
    Offset(384, 168), Offset(361, 223), Offset(332, 319), Offset(316, 414),
    Offset(366, 410), Offset(438, 395), Offset(502, 374), Offset(569, 343),
    Offset(577, 343), Offset(577, 352), Offset(563, 365), Offset(516, 402),
    Offset(478, 427), Offset(412, 463), Offset(351, 488), Offset(277, 510),
    Offset(230, 520), Offset(206, 522), Offset(211, 462), Offset(224, 391),
    Offset(247, 314), Offset(273, 252), Offset(309, 186), Offset(353, 122),
    Offset(412, 53),
  ];

  static final sail = Path()..addPolygon(_sail, true);

  static final aroundSail = Path()
    ..fillType = PathFillType.evenOdd
    ..addRect(bounds.inflate(10))
    ..addPolygon(_sail, true);

  static const name = Rect.fromLTRB(-10, 585, width + 10, height + 4);

  /// Y a l l a C a s h: the cuts between them, top and bottom. Y leans over
  /// the first a, so that cut is slanted.
  static final List<Path> letters = () {
    const cuts = [
      (-10.0, -10.0), (100.0, 72.0), (164.0, 164.0), (206.0, 206.0), //
      (247.5, 247.5), (348.0, 348.0), (458.5, 458.5), (539.5, 539.5),
      (612.0, 612.0), (width + 10, width + 10),
    ];
    return [
      for (var i = 0; i + 1 < cuts.length; i++)
        Path()
          ..addPolygon([
            Offset(cuts[i].$1, 585),
            Offset(cuts[i + 1].$1, 585),
            Offset(cuts[i + 1].$2, height + 4),
            Offset(cuts[i].$2, height + 4),
          ], true),
    ];
  }();

  static Path circle(Offset centre, double radius) =>
      Path()..addOval(Rect.fromCircle(center: centre, radius: radius));

  static Path ringPart(double start, double sweep) {
    final from = start * math.pi / 180;
    final by = sweep * math.pi / 180;
    return Path()
      ..arcTo(Rect.fromCircle(center: ringCentre, radius: 236), from, by, true)
      ..arcTo(Rect.fromCircle(center: ringCentre, radius: 174), from + by, -by,
          false)
      ..close();
  }

  static final _bodyRegion = [circle(headCentre, 44), sail].fold(
    circle(ringCentre, 174),
    (path, other) => Path.combine(PathOperation.difference, path, other),
  );

  /// Inside the ring, right of the sail, without the head.
  static Path body(double progress) => Path.combine(PathOperation.intersect,
      _bodyRegion, circle(const Offset(341, 390), 205 * progress));
}
