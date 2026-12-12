import 'dart:async';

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
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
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
            _Circle(onTap: _open),
          ],
        ),
      ),
    );
  }
}

class _Circle extends StatelessWidget {
  const _Circle({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'مساعد يلا كاش',
        child: Container(
          key: const ValueKey('assistant-button'),
          width: AssistantFloatingButton.size,
          height: AssistantFloatingButton.size,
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
              onTap: onTap,
              child: const Icon(
                Icons.smart_toy_rounded,
                size: 26,
                color: Colors.white,
              ),
            ),
          ),
        ),
      );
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
