import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_customer/src/ui/tokens.dart';

/// State of the floating assistant button: hidden while the customer scrolls
/// down, and the first-use label. Separate notifiers, so scrolling rebuilds
/// only the button and never a page.
class AssistantButtonController {
  AssistantButtonController(this._hintStore);

  final AssistantHintStore _hintStore;
  final ValueNotifier<bool> visible = ValueNotifier(true);
  final ValueNotifier<bool> hint = ValueNotifier(false);
  bool _disposed = false;
  bool _hintDone = false;

  /// Shows the first-use label unless this device has already seen it.
  Future<void> loadHint() async {
    final seen = await _hintStore.isSeen();
    if (!_disposed && !_hintDone && !seen) hint.value = true;
  }

  /// Hides the label for good (first open or first scroll).
  void dismissHint() {
    _hintDone = true;
    if (!hint.value) return;
    hint.value = false;
    unawaited(_hintStore.markSeen());
  }

  void show() => visible.value = true;

  /// Feed with the page's scroll notifications. Sideways scrolling (the
  /// banner carousel) is ignored.
  bool onScroll(UserScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    switch (notification.direction) {
      case ScrollDirection.reverse:
        visible.value = false;
        dismissHint();
      case ScrollDirection.forward:
        visible.value = true;
      case ScrollDirection.idle:
        break;
    }
    return false;
  }

  void dispose() {
    _disposed = true;
    visible.dispose();
    hint.dispose();
  }
}

/// Floating "مساعد يلا كاش" button: a 52dp blue circle with a white icon. The
/// Home tab places it in the Scaffold's end slot (the left side in RTL),
/// above the navigation bar and inside the safe area.
class AssistantFloatingButton extends StatelessWidget {
  const AssistantFloatingButton({
    required this.controller,
    required this.onPressed,
    super.key,
  });

  static const double size = 52;
  static const hintText = 'اسأل مساعد يلا كاش';

  final AssistantButtonController controller;
  final VoidCallback onPressed;

  void _open() {
    controller.dismissHint();
    onPressed();
  }

  @override
  Widget build(BuildContext context) {
    final duration = YcMotion.resolve(context, YcMotion.medium);
    return ValueListenableBuilder<bool>(
      valueListenable: controller.visible,
      builder: (context, visible, child) => IgnorePointer(
        ignoring: !visible,
        child: ExcludeFocus(
          excluding: !visible,
          child: ExcludeSemantics(
            excluding: !visible,
            child: AnimatedSlide(
              offset: visible ? Offset.zero : const Offset(0, .6),
              duration: duration,
              curve: YcMotion.standard,
              child: AnimatedOpacity(
                opacity: visible ? 1 : 0,
                duration: duration,
                curve: YcMotion.standard,
                child: child,
              ),
            ),
          ),
        ),
      ),
      // The Scaffold lets this slot be as wide as the screen but insets it by
      // the standard margin, so leave that margin on both sides.
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width -
              2 * kFloatingActionButtonMargin,
        ),
        // The circle comes first so its halo is painted under the label; the
        // reversed direction keeps the circle at the end (left in RTL).
        child: Row(
          mainAxisSize: MainAxisSize.min,
          textDirection: Directionality.of(context) == TextDirection.rtl
              ? TextDirection.ltr
              : TextDirection.rtl,
          children: [
            _Circle(visible: controller.visible, onTap: _open),
            Flexible(
              child: ValueListenableBuilder<bool>(
                valueListenable: controller.hint,
                builder: (context, hint, _) => hint
                    ? Padding(
                        padding:
                            const EdgeInsetsDirectional.only(end: YcSpace.xs),
                        child: _HintLabel(onTap: _open),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The button itself. One repeating controller drives a gentle pulse, a halo
/// that expands and fades behind it, and a highlight that crosses it once per
/// loop. All three are paint-only: layout and the 52dp touch target are fixed.
///
/// Nothing ticks while the button is hidden or under reduced motion. Pages
/// pushed on top mute it through [TickerMode], and it is disposed with the tab.
class _Circle extends StatefulWidget {
  const _Circle({required this.visible, required this.onTap});

  final ValueNotifier<bool> visible;
  final VoidCallback onTap;

  @override
  State<_Circle> createState() => _CircleState();
}

class _CircleState extends State<_Circle> with SingleTickerProviderStateMixin {
  static const _pulse = Duration(seconds: 2);
  static const _pulsesPerLoop = 3;
  static const _maxGrowth = .07;

  late final _loop =
      AnimationController(vsync: this, duration: _pulse * _pulsesPerLoop);

  @override
  void initState() {
    super.initState();
    widget.visible.addListener(_sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_Circle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible == widget.visible) return;
    oldWidget.visible.removeListener(_sync);
    widget.visible.addListener(_sync);
    _sync();
  }

  @override
  void dispose() {
    widget.visible.removeListener(_sync);
    _loop.dispose();
    super.dispose();
  }

  void _sync() {
    if (YcMotion.reduced(context)) {
      _loop.value = 0; // at rest: original size, no halo, no highlight
    } else if (!widget.visible.value) {
      _loop.stop();
    } else if (!_loop.isAnimating) {
      unawaited(_loop.repeat());
    }
  }

  /// Progress (0 to 1) through the current pulse.
  static double _pulseAt(double loop) => (loop * _pulsesPerLoop) % 1;

  /// 1 to 1.07 and back on a cosine, so it eases at both ends.
  static double _scaleAt(double loop) =>
      1 + _maxGrowth * (1 - math.cos(2 * math.pi * _pulseAt(loop))) / 2;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'مساعد يلا كاش',
        child: SizedBox.square(
          key: const ValueKey('assistant-button'),
          dimension: AssistantFloatingButton.size,
          // Keeps the animation from repainting the page behind it.
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _HaloPainter(_loop),
              child: AnimatedBuilder(
                animation: _loop,
                builder: (context, child) => Transform.scale(
                  key: const ValueKey('assistant-pulse'),
                  scale: _scaleAt(_loop.value),
                  transformHitTests: false,
                  child: child,
                ),
                child: CustomPaint(
                  foregroundPainter: _ShinePainter(_loop),
                  // The button's own picture is reused on every frame.
                  child: RepaintBoundary(child: _face()),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _face() => Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: YallaColors.navy.withValues(alpha: .18),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Material(
          color: YallaColors.primaryStrong,
          shape: const CircleBorder(
            side: BorderSide(color: Colors.white, width: 2),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            child: const Icon(
              Icons.smart_toy_rounded,
              size: 26,
              color: Colors.white,
            ),
          ),
        ),
      );
}

/// Soft glow that grows out of the button and fades, once per pulse. A plain
/// gradient (no blur), and never wider than the margin the Scaffold keeps
/// around the button, so it cannot reach the navigation bar.
class _HaloPainter extends CustomPainter {
  _HaloPainter(this.loop) : super(repaint: loop);

  static const double _reach = kFloatingActionButtonMargin;

  final Animation<double> loop;

  @override
  void paint(Canvas canvas, Size size) {
    final t = _CircleState._pulseAt(loop.value);
    if (t == 0) return;
    final edge = size.width / 2;
    final radius = edge + _reach * Curves.easeOut.transform(t);
    // Starts invisible as well, so no edge flashes when a pulse begins.
    final fadeIn = math.min(1, t * 5);
    final color = YallaColors.primary.withValues(alpha: .6 * fadeIn * (1 - t));
    final rect =
        Rect.fromCircle(center: size.center(Offset.zero), radius: radius);
    canvas.drawCircle(
      rect.center,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: [color, color, color.withValues(alpha: 0)],
          stops: [0, edge / radius, 1],
        ).createShader(rect),
    );
  }

  // Decoration only: taps beside the circle go to the page.
  @override
  bool hitTest(Offset position) => false;

  @override
  bool shouldRepaint(_HaloPainter oldDelegate) => oldDelegate.loop != loop;
}

/// A faint diagonal highlight that crosses the button once per loop.
class _ShinePainter extends CustomPainter {
  _ShinePainter(this.loop) : super(repaint: loop);

  static const _window = Interval(.5, .68, curve: Curves.easeInOut);

  final Animation<double> loop;

  @override
  void paint(Canvas canvas, Size size) {
    final t = _window.transform(loop.value);
    if (t == 0 || t == 1) return;
    final rect = Offset.zero & size;
    const clear = Color(0x00FFFFFF);
    canvas.drawCircle(
      rect.center,
      size.width / 2 - 2, // inside the white border
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [clear, Color(0x59FFFFFF), clear],
          stops: [.3, .5, .7],
        ).createShader(
            rect.shift(Offset(size.width, size.height) * (2 * t - 1))),
    );
  }

  @override
  bool shouldRepaint(_ShinePainter oldDelegate) => oldDelegate.loop != loop;
}

/// First-use label beside the button; tapping it opens the assistant too.
class _HintLabel extends StatelessWidget {
  const _HintLabel({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final surface = YcSurface.of(context);
    return Container(
      key: const ValueKey('assistant-hint'),
      decoration: surface.decoration(radius: YcRadius.md, raised: true),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: YcSpace.sm,
              vertical: YcSpace.xs,
            ),
            child: Text(
              AssistantFloatingButton.hintText,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: YcColors.of(context).ink,
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ),
        ),
      ),
    );
  }
}
