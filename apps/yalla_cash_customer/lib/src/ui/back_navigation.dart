import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemNavigator;

/// Android's back button and back gesture on the app's first route.
///
/// Pages, dialogs and bottom sheets are routes, so the navigator closes them by
/// itself. What changes *inside* the first route (tabs, sign-in steps, the
/// governorate step) is no route: without this scope the system finds nothing
/// to go back to and closes the app. In order, a back here:
///
/// 1. closes an open drawer,
/// 2. runs the innermost enabled [BackStep],
/// 3. asks before leaving the app.
class AppBackScope extends StatefulWidget {
  const AppBackScope({required this.child, super.key});

  final Widget child;

  @override
  State<AppBackScope> createState() => _AppBackScopeState();
}

class _AppBackScopeState extends State<AppBackScope> {
  /// Mounted steps, outermost first.
  final _steps = <_BackStepState>[];

  void _onBack(bool didPop, Object? _) {
    if (didPop) return;
    // A drawer is kept by the route itself, and is closed by a pop.
    if (ModalRoute.of(context)?.willHandlePopInternally ?? false) {
      Navigator.of(context).pop();
      return;
    }
    final step = _steps.where((step) => step.widget.enabled).lastOrNull;
    if (step != null) return step.widget.onBack();
    unawaited(_confirmExit());
  }

  Future<void> _confirmExit() async {
    final exit = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('exit-dialog'),
        title: const Text('هل تريد الخروج من التطبيق؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('إلغاء'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('خروج'),
          ),
        ],
      ),
    );
    if (exit ?? false) await SystemNavigator.pop();
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
        canPop: false,
        onPopInvokedWithResult: _onBack,
        child: _BackScopeMarker(state: this, child: widget.child),
      );
}

class _BackScopeMarker extends InheritedWidget {
  const _BackScopeMarker({required this.state, required super.child});

  final _AppBackScopeState state;

  @override
  bool updateShouldNotify(_BackScopeMarker oldWidget) =>
      state != oldWidget.state;
}

/// While [enabled], a system back runs [onBack] instead of leaving the app.
/// Does nothing on a pushed page, which the navigator closes.
class BackStep extends StatefulWidget {
  const BackStep({
    required this.enabled,
    required this.onBack,
    required this.child,
    super.key,
  });

  final bool enabled;
  final VoidCallback onBack;
  final Widget child;

  @override
  State<BackStep> createState() => _BackStepState();
}

class _BackStepState extends State<BackStep> {
  _AppBackScopeState? _scope;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope =
        context.dependOnInheritedWidgetOfExactType<_BackScopeMarker>()?.state;
    if (scope == _scope) return;
    _scope?._steps.remove(this);
    _scope = scope?.._steps.add(this);
  }

  @override
  void dispose() {
    _scope?._steps.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
