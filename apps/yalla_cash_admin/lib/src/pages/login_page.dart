part of '../admin_app.dart';

// Admin sign-in. Only the presentation lives here; signing in still goes
// through [AdminAppCubit.signIn] exactly as before, and the widget keys used by
// tests and autofill are unchanged.
//
// Motion: the logo settles in at the upper right, the form follows, its rows
// one after another. Dashed coin rings turn slowly around the logo and come
// to rest. The footer never moves. Reduced motion shows the final state.

const _loginTitle = 'لوحة إدارة تطبيق يلا كاش';
const _loginBasmala = 'بسم الله الرحمن الرحيم';
const _loginVerse = 'وما توفيقي إلا بالله عليه توكلت وإليه أنيب';
const _loginCompany = 'Idea Teck';
const _loginOwner = 'لمالكها المبرمج محي الدين عبدان';
const _loginRights = 'كافة الحقوق محفوظة لشركة Idea Teck 2026';

/// Naskh face for the Basmala and the verse (declared in this app's pubspec).
const _loginNaskh = 'Amiri';

/// Amiri draws the word Allah as a required ligature that adds a shadda
/// mark. The owner asked for the texts without diacritics, so an invisible
/// zero-width joiner keeps the letters connected but plain. The texts
/// themselves stay exactly as given.
String _withoutAllahLigature(String text) => text.replaceAll('الله', 'ال‍له');

class AdminLoginScreen extends StatefulWidget {
  const AdminLoginScreen({
    required this.cubit,
    required this.state,
    required this.onAuthenticated,
    super.key,
  });

  final AdminAppCubit cubit;
  final AdminAppState state;
  final VoidCallback onAuthenticated;

  @override
  State<AdminLoginScreen> createState() => _AdminLoginScreenState();
}

class _AdminLoginScreenState extends State<AdminLoginScreen>
    with SingleTickerProviderStateMixin {
  // Demo sign-in for local runs only; release builds start empty.
  final emailController =
      TextEditingController(text: kReleaseMode ? '' : 'admin@yallacash.app');
  final passwordController =
      TextEditingController(text: kReleaseMode ? '' : '123456');
  String? error;
  bool submitting = false;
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
      entrance.forward();
    }
  }

  @override
  void dispose() {
    entrance.dispose();
    emailController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final width = MediaQuery.sizeOf(context).width;
    final insets = MediaQuery.paddingOf(context);
    final compact = width < 600;
    final edge = compact ? 20.0 : 40.0;
    final logoHeight = compact ? 44.0 : 60.0;

    return Scaffold(
      body: DecoratedBox(
        // Light page with a barely visible brand tint.
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: dark
                ? [p.background, const Color(0xFF0C1C28)]
                : const [Color(0xFFFFFFFF), Color(0xFFF1F7FB)],
          ),
        ),
        // The scroll view fills the page (insets become padding) so the
        // rings are never cut at the status bar.
        child: SizedBox.expand(
          child: LayoutBuilder(
            builder: (context, viewport) {
              // Short phones: tighter gaps so the whole form stays in view.
              final short = viewport.maxHeight - insets.vertical < 700;
              return SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: viewport.maxHeight),
                  child: Padding(
                    padding: insets +
                        EdgeInsets.fromLTRB(
                            edge,
                            compact ? (short ? 12 : 16) : 28,
                            edge,
                            compact ? (short ? 14 : 20) : 28),
                    // At least as tall as the screen: the logo stays at the
                    // top, the footer at the bottom and the free space is
                    // shared around the form. Taller content simply scrolls.
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        // The official logo, upper right, outside the form.
                        Align(
                          alignment: Alignment.topRight,
                          child: YcRingedLogo(
                            size: logoHeight,
                            motion: YallaRingsMotion.drift,
                            dashed: true,
                            rings: compact ? 5 : 7,
                            spacing: compact ? 34 : 84,
                            opacity: dark ? .3 : .26,
                            child: _LogoSettle(
                              animation: entrance,
                              child: YallaCashLogo(
                                key: const Key('login-logo'),
                                height: logoHeight,
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: EdgeInsets.symmetric(
                              vertical: compact ? (short ? 16 : 28) : 32),
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 420),
                              child: YcEntrance(
                                animation: entrance,
                                order: 1,
                                rise: 18,
                                child: _form(context, p, dark, compact, short),
                              ),
                            ),
                          ),
                        ),
                        const _LoginFooter(),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _form(BuildContext context, AdminPalette p, bool dark, bool compact,
      bool short) {
    final loading = submitting || widget.state.status == LoadStatus.loading;
    final failure = error ?? widget.state.failure?.message;
    final primary = Theme.of(context).colorScheme.primary;

    InputDecoration field(String label, IconData icon, {Widget? suffix}) =>
        InputDecoration(
          labelText: label,
          prefixIcon: Icon(icon, size: 20),
          suffixIcon: suffix,
          filled: true,
          fillColor: p.surfaceMuted,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: p.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: p.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: primary, width: 1.5),
          ),
        );

    final tight = compact && short;
    return Container(
      key: const Key('login-form'),
      padding: compact
          ? EdgeInsets.fromLTRB(20, tight ? 20 : 28, 20, tight ? 18 : 24)
          : const EdgeInsets.fromLTRB(36, 36, 36, 32),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: p.border.withValues(alpha: dark ? 1 : .8)),
        boxShadow: [
          BoxShadow(
            color: YallaColors.navy.withValues(alpha: dark ? .35 : .07),
            blurRadius: 32,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: AutofillGroup(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            YcEntrance(
              animation: entrance,
              order: 2,
              child: Text(
                _loginTitle,
                textAlign: TextAlign.center,
                style: context.text.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: p.textPrimary,
                  fontSize: compact ? 20 : 22,
                  height: 1.4,
                ),
              ),
            ),
            SizedBox(height: tight ? 16 : (compact ? 24 : 28)),
            YcEntrance(
                animation: entrance,
                order: 3,
                child: _FocusGlow(
                    child: TextField(
                  key: const Key('admin-email'),
                  controller: emailController,
                  textDirection: TextDirection.ltr,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.username],
                  textInputAction: TextInputAction.next,
                  decoration:
                      field('البريد الإلكتروني', Icons.mail_outline_rounded),
                ))),
            SizedBox(height: tight ? 10 : 14),
            YcEntrance(
                animation: entrance,
                order: 4,
                child: _FocusGlow(
                    child: TextField(
                  key: const Key('admin-password'),
                  controller: passwordController,
                  obscureText: !showPassword,
                  textDirection: TextDirection.ltr,
                  autofillHints: const [AutofillHints.password],
                  onSubmitted: (_) => loading ? null : _login(),
                  decoration: field(
                    'كلمة المرور',
                    Icons.lock_outline_rounded,
                    suffix: IconButton(
                      key: const Key('admin-password-visibility'),
                      tooltip: showPassword
                          ? 'إخفاء كلمة المرور'
                          : 'إظهار كلمة المرور',
                      onPressed: () =>
                          setState(() => showPassword = !showPassword),
                      icon: Icon(
                        showPassword
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                        size: 20,
                      ),
                    ),
                  ),
                ))),
            _LoginError(message: loading ? null : failure),
            SizedBox(height: tight ? 16 : 22),
            YcEntrance(
              animation: entrance,
              order: 5,
              child: _LoginButton(loading: loading, onPressed: _login),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _login() async {
    setState(() {
      error = null;
      submitting = true;
    });
    await widget.cubit.signIn(
      email: emailController.text.trim(),
      password: passwordController.text,
    );
    if (!mounted) return;
    if (widget.cubit.state.isAuthenticated) {
      widget.onAuthenticated();
    } else {
      submitting = false;
      final failure = widget.cubit.state.failure;

      setState(() {
        error = failure == null
            ? 'فشل تسجيل الدخول.'
            : '${failure.message} (${failure.code})';
      });
    }
  }
}

/// The logo fades in and grows the last few percent into place.
class _LogoSettle extends StatelessWidget {
  const _LogoSettle({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    const slice = Interval(0, .5, curve: YcAuthMotion.emphasized);
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, logo) {
        final value = slice.transform(animation.value);
        return Opacity(
          opacity: value,
          alwaysIncludeSemantics: true,
          child: Transform.scale(scale: .88 + .12 * value, child: logo),
        );
      },
    );
  }
}

/// A soft brand halo that grows around a field while it has the focus.
class _FocusGlow extends StatefulWidget {
  const _FocusGlow({required this.child});

  final Widget child;

  @override
  State<_FocusGlow> createState() => _FocusGlowState();
}

class _FocusGlowState extends State<_FocusGlow> {
  bool focused = false;

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (value) => setState(() => focused = value),
        child: AnimatedContainer(
          duration: YcAuthMotion.resolve(context, YcAuthMotion.focus),
          curve: YcAuthMotion.enter,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            boxShadow: [
              BoxShadow(
                color: YcBrand.sky.withValues(alpha: focused ? .2 : 0),
                spreadRadius: focused ? 4 : 0,
              ),
            ],
          ),
          child: widget.child,
        ),
      );
}

/// The refusal opens under the fields and closes while a new try is sent.
class _LoginError extends StatelessWidget {
  const _LoginError({required this.message});

  final String? message;

  @override
  Widget build(BuildContext context) {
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
                padding: const EdgeInsets.only(top: 14),
                child: AdminBanner(message: message!, tone: AdminTone.danger),
              ),
      ),
    );
  }
}

/// Sign-in button: deepens on hover, gives slightly when pressed and swaps
/// its label for a spinner while signing in, always at the same size.
class _LoginButton extends StatefulWidget {
  const _LoginButton({required this.loading, required this.onPressed});

  final bool loading;
  final VoidCallback onPressed;

  @override
  State<_LoginButton> createState() => _LoginButtonState();
}

class _LoginButtonState extends State<_LoginButton> {
  late final WidgetStatesController states = WidgetStatesController()
    ..addListener(_changed);

  // The controller also fires while the button itself is being built.
  void _changed() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });

  @override
  void dispose() {
    states.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final duration = YcAuthMotion.resolve(context, YcAuthMotion.focus);
    final pressed = states.value.contains(WidgetState.pressed);
    final hovered = states.value.contains(WidgetState.hovered);
    const base = YcBrand.signal;
    final hover = Color.lerp(base, YcBrand.ink, .18)!;
    return AnimatedScale(
      duration: duration,
      curve: YcAuthMotion.enter,
      scale: pressed && !widget.loading ? .985 : 1,
      child: AnimatedContainer(
        duration: duration,
        curve: YcAuthMotion.enter,
        height: 50,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(
              color: base.withValues(
                  alpha: hovered && !pressed && !widget.loading ? .28 : 0),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: FilledButton(
          key: const Key('admin-login'),
          statesController: states,
          onPressed: widget.loading ? null : widget.onPressed,
          style: ButtonStyle(
            animationDuration: duration,
            backgroundColor: WidgetStateProperty.resolveWith((s) {
              if (s.contains(WidgetState.disabled)) {
                return base.withValues(alpha: .85);
              }
              return s.contains(WidgetState.hovered) ||
                      s.contains(WidgetState.pressed) ||
                      s.contains(WidgetState.focused)
                  ? hover
                  : base;
            }),
            foregroundColor: const WidgetStatePropertyAll(Colors.white),
            shape: WidgetStatePropertyAll(RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12))),
            textStyle: WidgetStatePropertyAll(context.text.titleSmall
                ?.copyWith(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
          child: AnimatedSwitcher(
            duration: duration,
            child: widget.loading
                ? const SizedBox.square(
                    key: ValueKey('loading'),
                    dimension: 22,
                    child: CircularProgressIndicator(
                        strokeWidth: 2.2, color: Colors.white))
                : const Text('تسجيل الدخول', key: ValueKey('idle')),
          ),
        ),
      ),
    );
  }
}

/// Plain footer at the bottom centre: Basmala, verse, credit and rights.
class _LoginFooter extends StatelessWidget {
  const _LoginFooter();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final small = context.text.bodySmall?.copyWith(
      color: p.textSecondary,
      fontSize: 12.5,
      height: 1.7,
    );
    final naskh = TextStyle(
      fontFamily: _loginNaskh,
      color: p.textPrimary.withValues(alpha: .82),
      height: 1.6,
    );

    return Column(
      key: const Key('login-footer'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _withoutAllahLigature(_loginBasmala),
          key: const Key('login-basmala'),
          textAlign: TextAlign.center,
          style: naskh.copyWith(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        Text(
          _withoutAllahLigature(_loginVerse),
          key: const Key('login-verse'),
          textAlign: TextAlign.center,
          style: naskh.copyWith(fontSize: 16),
        ),
        const SizedBox(height: 14),
        Text.rich(
          TextSpan(
            text: 'تطوير شركة ',
            children: [
              TextSpan(
                text: _loginCompany,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          textAlign: TextAlign.center,
          style: small?.copyWith(color: p.textPrimary),
        ),
        Text(_loginOwner, textAlign: TextAlign.center, style: small),
        Text(
          _loginRights,
          key: const Key('login-rights'),
          textAlign: TextAlign.center,
          style: small?.copyWith(color: p.textMuted, fontSize: 12),
        ),
      ],
    );
  }
}
