import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_merchant/src/merchant_app.dart';

/// Merchant sign-in: the logo at the top, a plain heading, two labelled
/// fields and one firm ink-blue button on a plain page, so a cashier can sign
/// in fast.
class MerchantLoginScreen extends StatefulWidget {
  const MerchantLoginScreen({
    required this.cubit,
    required this.state,
    super.key,
  });

  final MerchantAppCubit cubit;
  final MerchantAppState state;

  @override
  State<MerchantLoginScreen> createState() => _MerchantLoginScreenState();
}

class _MerchantLoginScreenState extends State<MerchantLoginScreen>
    with SingleTickerProviderStateMixin {
  final emailController = TextEditingController();
  final passwordController = TextEditingController();
  final passwordFocus = FocusNode();
  bool showPassword = false;
  late final AnimationController entrance = AnimationController(
    vsync: this,
    duration: YcAuthMotion.entrance,
  );
  bool _entranceStarted = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_entranceStarted) return;
    _entranceStarted = true;
    if (YcAuthMotion.reduced(context)) {
      entrance.value = 1;
    } else {
      unawaited(entrance.forward());
    }
  }

  @override
  void dispose() {
    emailController.dispose();
    passwordController.dispose();
    passwordFocus.dispose();
    entrance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final isLoading = widget.state.status == LoadStatus.loading;
    final error = widget.state.failure == null
        ? null
        : merchantFailureMessage(widget.state.failure!);
    final muted = dark ? Colors.white70 : YcBrand.inkMuted;

    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: LayoutBuilder(
              builder: (context, viewport) {
                final insets = MediaQuery.paddingOf(context);
                final compact = viewport.maxHeight - insets.vertical < 700;
                return SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: insets + const EdgeInsets.symmetric(horizontal: 24),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: viewport.maxHeight - insets.vertical,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: AutofillGroup(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SizedBox(height: compact ? 8 : 32),
                              Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: YcEntrance(
                                  animation: entrance,
                                  rise: 0,
                                  child: YallaCashLogo(
                                    key: const Key('merchant-login-logo'),
                                    height: compact ? 48 : 64,
                                  ),
                                ),
                              ),
                              SizedBox(height: compact ? 20 : 40),
                              YcEntrance(
                                animation: entrance,
                                order: 1,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'تسجيل دخول المحل',
                                      style: theme.textTheme.headlineSmall
                                          ?.copyWith(
                                        fontWeight: FontWeight.w800,
                                        height: 1.25,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      'استخدم البريد الإلكتروني وكلمة المرور الصادرة من إدارة يلا كاش.',
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(color: muted, height: 1.6),
                                    ),
                                  ],
                                ),
                              ),
                              SizedBox(height: compact ? 18 : 32),
                              YcEntrance(
                                animation: entrance,
                                order: 2,
                                child: _LabelledField(
                                  label: 'البريد الإلكتروني',
                                  child: TextField(
                                    key: const Key('merchant-email'),
                                    controller: emailController,
                                    enabled: !isLoading,
                                    keyboardType: TextInputType.emailAddress,
                                    textInputAction: TextInputAction.next,
                                    textDirection: TextDirection.ltr,
                                    autofillHints: const [
                                      AutofillHints.email,
                                      AutofillHints.username,
                                    ],
                                    onSubmitted: (_) =>
                                        passwordFocus.requestFocus(),
                                    decoration: const InputDecoration(
                                      hintText: 'name@example.com',
                                      hintTextDirection: TextDirection.ltr,
                                      prefixIcon:
                                          Icon(Icons.mail_outline_rounded),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 16),
                              YcEntrance(
                                animation: entrance,
                                order: 3,
                                child: _LabelledField(
                                  label: 'كلمة المرور',
                                  child: TextField(
                                    key: const Key('merchant-password'),
                                    controller: passwordController,
                                    focusNode: passwordFocus,
                                    enabled: !isLoading,
                                    obscureText: !showPassword,
                                    textDirection: TextDirection.ltr,
                                    textInputAction: TextInputAction.done,
                                    autofillHints: const [
                                      AutofillHints.password,
                                    ],
                                    onSubmitted: (_) {
                                      if (!isLoading) _login();
                                    },
                                    decoration: InputDecoration(
                                      prefixIcon: const Icon(
                                          Icons.lock_outline_rounded),
                                      suffixIcon: IconButton(
                                        key: const Key(
                                            'merchant-password-visibility'),
                                        tooltip: showPassword
                                            ? 'إخفاء كلمة المرور'
                                            : 'إظهار كلمة المرور',
                                        onPressed: () => setState(
                                            () => showPassword = !showPassword),
                                        icon: Icon(showPassword
                                            ? Icons.visibility_off_outlined
                                            : Icons.visibility_outlined),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              _AnimatedError(message: error),
                              SizedBox(height: compact ? 16 : 28),
                              YcEntrance(
                                animation: entrance,
                                order: 4,
                                child: _SignInButton(
                                  loading: isLoading,
                                  onPressed: _login,
                                ),
                              ),
                              SizedBox(height: compact ? 24 : 48),
                              Text(
                                'يلا كاش للمحلات',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: muted.withValues(alpha: .8),
                                  fontWeight: FontWeight.w400,
                                ),
                              ),
                              const SizedBox(height: 16),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  void _login() {
    FocusScope.of(context).unfocus();
    TextInput.finishAutofillContext();
    unawaited(
      widget.cubit.signIn(
        email: emailController.text,
        password: passwordController.text,
      ),
    );
  }
}

/// A field with its label above it (business forms read better this way
/// than with floating labels).
class _LabelledField extends StatelessWidget {
  const _LabelledField({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 2, bottom: 8),
          child: Text(
            label,
            style: theme.textTheme.labelLarge
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        child,
      ],
    );
  }
}

/// The sign-in error slides open under the fields and closes again when it
/// is cleared, so the button never jumps abruptly.
class _AnimatedError extends StatelessWidget {
  const _AnimatedError({required this.message});

  final String? message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final duration = YcAuthMotion.resolve(context, YcAuthMotion.message);
    return AnimatedSize(
      duration: duration,
      curve: YcAuthMotion.enter,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: duration,
        child: message == null
            ? const SizedBox(width: double.infinity)
            : Padding(
                key: ValueKey(message),
                padding: const EdgeInsets.only(top: 16),
                child: Container(
                  key: const Key('merchant-login-error'),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: scheme.error.withValues(alpha: .08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.error_outline_rounded,
                          size: 20, color: scheme.error),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          message!,
                          style: TextStyle(
                            color: scheme.error,
                            fontWeight: FontWeight.w700,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

/// Ink-blue on light, sky on dark. While signing in it keeps its size and
/// shows a small spinner beside "جارٍ تسجيل الدخول".
class _SignInButton extends StatelessWidget {
  const _SignInButton({required this.loading, required this.onPressed});

  final bool loading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final background = dark ? YcBrand.sky : YcBrand.ink;
    final foreground = dark ? YcBrand.ink : Colors.white;
    return FilledButton(
      key: const Key('merchant-login'),
      onPressed: loading ? null : onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: background,
        foregroundColor: foreground,
        disabledBackgroundColor: background.withValues(alpha: .85),
        disabledForegroundColor: foreground,
        minimumSize: const Size.fromHeight(56),
      ),
      child: AnimatedSwitcher(
        duration: YcAuthMotion.resolve(context, YcAuthMotion.focus),
        child: loading
            ? Row(
                key: const ValueKey('loading'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: foreground,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Text('جارٍ تسجيل الدخول'),
                ],
              )
            : const Text('تسجيل الدخول', key: ValueKey('idle')),
      ),
    );
  }
}
