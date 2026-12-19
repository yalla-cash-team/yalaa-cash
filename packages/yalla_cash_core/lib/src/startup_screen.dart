import 'dart:async';

import 'package:flutter/material.dart';
import 'package:yalla_cash_core/src/auth_design.dart';
import 'package:yalla_cash_core/src/brand.dart';

/// Shown while a saved session is restored: the original logo on a plain
/// page, fading in and settling once. It never holds the app back: whoever
/// shows it replaces it the moment the session is ready.
///
/// When the server does not answer ([failed], or nothing after [slowAfter])
/// it offers a retry and the sign-in page instead of loading forever. The
/// saved session is kept either way.
class YcStartupScreen extends StatefulWidget {
  const YcStartupScreen({
    this.failed = false,
    this.onRetry,
    this.onSignIn,
    this.slowAfter = const Duration(seconds: 20),
    super.key,
  });

  final bool failed;
  final VoidCallback? onRetry;
  final VoidCallback? onSignIn;
  final Duration slowAfter;

  static const logoDuration = Duration(milliseconds: 1700);

  @override
  State<YcStartupScreen> createState() => _YcStartupScreenState();
}

class _YcStartupScreenState extends State<YcStartupScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _logo = AnimationController(
    vsync: this,
    duration: YcStartupScreen.logoDuration,
  );
  late final Animation<double> _fade =
      CurveTween(curve: const Interval(0, .75, curve: Curves.easeInOut))
          .animate(_logo);
  late final Animation<double> _scale = Tween<double>(begin: .9, end: 1)
      .chain(CurveTween(curve: Curves.easeOutCubic))
      .animate(_logo);
  Timer? _slowTimer;
  bool _slow = false;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _waitAgain();
  }

  void _waitAgain() {
    _slowTimer?.cancel();
    _slow = false;
    if (widget.failed) return;
    _slowTimer = Timer(widget.slowAfter, () {
      if (mounted) setState(() => _slow = true);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (YcAuthMotion.reduced(context)) {
      _logo.value = 1;
    } else {
      unawaited(_logo.forward());
    }
  }

  @override
  void didUpdateWidget(YcStartupScreen old) {
    super.didUpdateWidget(old);
    if (old.failed != widget.failed) _waitAgain();
  }

  @override
  void dispose() {
    _slowTimer?.cancel();
    _logo.dispose();
    super.dispose();
  }

  void _retry() {
    setState(_waitAgain);
    widget.onRetry?.call();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final accent = dark ? YcBrand.sky : YcBrand.signal;
    final stuck = widget.failed || _slow;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FadeTransition(
                    opacity: _fade,
                    alwaysIncludeSemantics: true,
                    child: ScaleTransition(
                      scale: _scale,
                      child: const YallaCashLogo(
                          key: Key('startup-logo'), height: 112),
                    ),
                  ),
                  const SizedBox(height: 32),
                  if (!stuck)
                    Semantics(
                      label: 'جارٍ تحميل حسابك',
                      child: SizedBox(
                        width: 96,
                        child: LinearProgressIndicator(
                          minHeight: 2,
                          borderRadius: BorderRadius.circular(2),
                          color: accent,
                          backgroundColor: accent.withValues(alpha: .12),
                        ),
                      ),
                    )
                  else ...[
                    Text(
                      widget.failed
                          ? 'تعذّر الاتصال بالخادم'
                          : 'الخادم يتأخر في الرد',
                      key: const Key('startup-problem'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      widget.failed
                          ? 'حسابك ما زال محفوظاً على هذا الجهاز. تحقّق من الإنترنت ثم أعد المحاولة.'
                          : 'ما زلنا نحاول الاتصال. يمكنك الانتظار أو إعادة المحاولة.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        height: 1.6,
                        color: dark ? Colors.white70 : YcBrand.inkMuted,
                      ),
                    ),
                    const SizedBox(height: 24),
                    if (widget.onRetry != null)
                      FilledButton(
                        key: const Key('startup-retry'),
                        onPressed: _retry,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(52),
                        ),
                        child: const Text('إعادة المحاولة'),
                      ),
                    if (widget.onSignIn != null)
                      TextButton(
                        key: const Key('startup-sign-in'),
                        onPressed: widget.onSignIn,
                        child: const Text('الانتقال إلى تسجيل الدخول'),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
