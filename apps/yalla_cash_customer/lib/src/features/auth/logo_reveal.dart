import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';

/// The sign-in screen's opening, as slices of one 0..1 controller: the mark is
/// assembled, light passes over it while the name rises, then the texts and
/// the controls follow one after the other.
abstract final class AuthOpening {
  static const duration = Duration(milliseconds: 3000);

  /// What is left of the opening once the person touches the screen.
  static const skip = Duration(milliseconds: 260);

  static const ring = Interval(0, .36, curve: Curves.easeInOutCubic);
  static const sail = Interval(.07, .44, curve: Curves.easeInOutCubic);
  static const body = Interval(.25, .48, curve: Curves.easeOutCubic);
  static const head = Interval(.37, .52, curve: Curves.easeOutCubic);
  static const name = Interval(.43, .63, curve: Curves.easeOutQuart);
  static const light = Interval(.54, .78, curve: Curves.easeInOutSine);

  /// Slogan, description, mode switch, Google, phone.
  static Interval item(int order) {
    final begin = .56 + order * .06;
    return Interval(begin, begin + .2, curve: Curves.easeOutCubic);
  }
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
            offset: Offset(0, 14 * (1 - value)),
            child: child,
          ),
        );
      },
    );
  }
}

/// The original logo, assembled from its own parts. Every part is the original
/// picture behind a mask, so shapes, colours and proportions are never
/// redrawn; the finished frame is the plain [YallaCashLogo].
class YallaLogoReveal extends StatelessWidget {
  const YallaLogoReveal({
    required this.animation,
    required this.height,
    super.key,
  });

  final Animation<double> animation;
  final double height;

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Yalla Cash',
        image: true,
        excludeSemantics: true,
        child: RepaintBoundary(
          child: SizedBox(
            width: height * _Art.width / _Art.height,
            height: height,
            child: AnimatedBuilder(
              animation: animation,
              child: YallaCashLogo(height: height),
              builder: (context, logo) => _frame(animation.value, logo!),
            ),
          ),
        ),
      );

  Widget _frame(double t, Widget logo) {
    final light = AuthOpening.light.transform(t);
    if (light >= 1) return logo;
    final unit = height / _Art.height;
    final ring = AuthOpening.ring.transform(t);
    final sail = AuthOpening.sail.transform(t);
    final body = AuthOpening.body.transform(t);
    final head = AuthOpening.head.transform(t);
    final name = AuthOpening.name.transform(t);

    Widget part(Path Function() mask,
            {Offset from = Offset.zero, double p = 1}) =>
        Transform.translate(
          offset: from * (unit * (1 - p)),
          child: ClipPath(clipper: _Mask(mask, p), child: logo),
        );

    final art = Stack(
      fit: StackFit.expand,
      children: [
        // Both halves of the ring open from the foot of the sail.
        if (ring > 0)
          ClipPath(
            clipper: _Mask(_Art.aroundSail, 1),
            child: ClipPath(
              clipper: _Mask(() => _Art.ring(ring), ring),
              child: logo,
            ),
          ),
        if (sail > 0)
          ClipPath(
            clipper: _Mask(_Art.sail, 1),
            child: part(() => _Art.circle(_Art.sailFoot, 600 * sail), p: sail),
          ),
        if (body > 0)
          part(() => _Art.body(body), from: const Offset(-18, 14), p: body),
        if (head > 0)
          part(() => _Art.circle(_Art.headCentre, 40 * head),
              from: const Offset(0, -26), p: head),
        // The name rises from behind its own baseline.
        if (name > 0)
          ClipPath(
            clipper: _Mask(_Art.name, 1),
            child: Transform.translate(
              offset: Offset(0, 130 * unit * (1 - name)),
              child: ClipPath(clipper: _Mask(_Art.name, 1), child: logo),
            ),
          ),
      ],
    );
    if (light <= 0) return art;
    return ShaderMask(
      blendMode: BlendMode.srcATop,
      shaderCallback: (bounds) {
        final at = -.25 + 1.5 * light;
        double stop(double value) => value.clamp(0.0, 1.0);
        return LinearGradient(
          begin: const Alignment(-1, -.7),
          end: const Alignment(1, .7),
          colors: const [_clear, _glow, _clear],
          stops: [stop(at - .2), stop(at), stop(at + .2)],
        ).createShader(bounds);
      },
      child: art,
    );
  }

  static const _glow = Color(0xD9A6E1FF);
  static const _clear = Color(0x00A6E1FF);
}

class _Mask extends CustomClipper<Path> {
  const _Mask(this.build, this.progress);

  final Path Function() build;
  final double progress;

  @override
  Path getClip(Size size) {
    final scale = size.height / _Art.height;
    return build().transform(Matrix4.diagonal3Values(scale, scale, 1).storage);
  }

  @override
  bool shouldReclip(_Mask oldClipper) => oldClipper.progress != progress;
}

/// Where the parts are in `yalla_cash_logo.png`, in its own pixels. The lines
/// run through the white gaps between the parts.
abstract final class _Art {
  static const width = 694.0;
  static const height = 715.0;
  static const ringCentre = Offset(365.7, 340.3);
  static const headCentre = Offset(448.5, 289.5);
  static const sailFoot = Offset(206, 522);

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

  static Path sail() => Path()..addPolygon(_sail, true);

  static Path aroundSail() => Path()
    ..fillType = PathFillType.evenOdd
    ..addRect(const Rect.fromLTWH(-10, -10, width + 20, height + 20))
    ..addPolygon(_sail, true);

  static Path circle(Offset centre, double radius) =>
      Path()..addOval(Rect.fromCircle(center: centre, radius: radius));

  static Path name() =>
      Path()..addRect(const Rect.fromLTRB(-10, 585, width + 10, height + 4));

  /// The left half grows clockwise to the top, the right half the other way.
  static Path ring(double progress) {
    final path = Path();
    for (final (start, sweep) in const [(133.0, 138.0), (131.0, -135.0)]) {
      final from = start * math.pi / 180;
      final by = sweep * math.pi / 180 * progress;
      path
        ..arcTo(
            Rect.fromCircle(center: ringCentre, radius: 236), from, by, true)
        ..arcTo(Rect.fromCircle(center: ringCentre, radius: 174), from + by,
            -by, false)
        ..close();
    }
    return path;
  }

  /// Inside the ring, right of the sail, without the head.
  static Path body(double progress) => [circle(headCentre, 44), sail()].fold(
        Path.combine(
          PathOperation.intersect,
          circle(const Offset(341, 390), 205 * progress),
          circle(ringCentre, 174),
        ),
        (path, other) => Path.combine(PathOperation.difference, path, other),
      );
}
