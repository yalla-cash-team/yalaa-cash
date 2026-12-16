part of '../admin_app.dart';

// Admin sign-in. Only the presentation lives here; signing in still goes
// through [AdminAppCubit.signIn] exactly as before, and the widget keys used by
// tests and autofill are unchanged.

const _loginBasmala = 'بسم الله الرحمن الرحيم';
const _loginVerse = 'وما توفيقي إلا بالله عليه توكلت وإليه أنيب';
const _loginTitle = 'لوحة إدارة تطبيق يلا كاش';
const _loginCompany = 'Idea Teck';
const _loginOwner = 'لمالكها المبرمج محي الدين عبدان';

/// Naskh face for the Basmala and the verse (declared in this app's pubspec).
const _loginNaskh = 'Amiri';

/// Amiri draws the word Allah as a required ligature that adds a shadda
/// mark. The owner asked for the texts without diacritics, so an invisible
/// zero-width joiner keeps the letters connected but plain. The texts
/// themselves stay exactly as given.
String _withoutAllahLigature(String text) =>
    text.replaceAll('الله', 'ال\u200Dله');

const _loginGold = Color(0xFFE9C77B);
const _loginDeep = Color(0xFF082233);
const _loginMid = Color(0xFF0E3A55);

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

class _AdminLoginScreenState extends State<AdminLoginScreen> {
  // Demo sign-in for local runs only; release builds start empty.
  final emailController =
      TextEditingController(text: kReleaseMode ? '' : 'admin@yallacash.app');
  final passwordController =
      TextEditingController(text: kReleaseMode ? '' : '123456');
  String? error;
  bool submitting = false;
  bool showPassword = false;

  @override
  void dispose() {
    emailController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 900;

    final background = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: AlignmentDirectional.topStart,
          end: AlignmentDirectional.bottomEnd,
          colors: dark
              ? const [Color(0xFF0A1620), Color(0xFF0C2232)]
              : const [Color(0xFFF4F8FB), Color(0xFFE3F1F9)],
        ),
      ),
      child: CustomPaint(
        painter: _StarLatticePainter(
          color: (dark ? Colors.white : YallaColors.primaryStrong)
              .withValues(alpha: dark ? .035 : .06),
          cell: 64,
        ),
        child: const SizedBox.expand(),
      ),
    );

    final content = wide
        ? ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1040),
            child: _LoginCard(
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Expanded(flex: 11, child: _LoginBrandPanel()),
                    Expanded(
                      flex: 10,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 52, vertical: 48),
                        child: _form(context, p),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )
        : ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ClipRRect(
                  borderRadius: BorderRadius.all(Radius.circular(24)),
                  child: _LoginBrandPanel(compact: true),
                ),
                const SizedBox(height: AdminSpace.lg),
                _LoginCard(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
                    child: _form(context, p),
                  ),
                ),
              ],
            ),
          );

    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(child: background),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                    horizontal: wide ? 32 : 16, vertical: wide ? 32 : 20),
                child: content,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _form(BuildContext context, AdminPalette p) {
    final loading = submitting || widget.state.status == LoadStatus.loading;
    final failure = error ?? widget.state.failure?.message;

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
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: p.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: p.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(
                color: Theme.of(context).colorScheme.primary, width: 1.6),
          ),
        );

    return AutofillGroup(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _loginTitle,
            style: context.text.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: p.textPrimary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Container(
              width: 44,
              height: 4,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(4),
                gradient: const LinearGradient(colors: [
                  YallaColors.primaryStrong,
                  YallaColors.primary,
                ]),
              ),
            ),
          ),
          const SizedBox(height: 28),
          TextField(
            key: const Key('admin-email'),
            controller: emailController,
            textDirection: TextDirection.ltr,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.username],
            textInputAction: TextInputAction.next,
            decoration: field('البريد الإلكتروني', Icons.mail_outline_rounded),
          ),
          const SizedBox(height: AdminSpace.lg),
          TextField(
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
                tooltip:
                    showPassword ? 'إخفاء كلمة المرور' : 'إظهار كلمة المرور',
                onPressed: () => setState(() => showPassword = !showPassword),
                icon: Icon(
                  showPassword
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  size: 20,
                ),
              ),
            ),
          ),
          if (failure != null) ...[
            const SizedBox(height: AdminSpace.lg),
            AdminBanner(message: failure, tone: AdminTone.danger),
          ],
          const SizedBox(height: 24),
          SizedBox(
            height: 52,
            child: FilledButton(
              key: const Key('admin-login'),
              onPressed: loading ? null : _login,
              style: FilledButton.styleFrom(
                backgroundColor: YallaColors.primaryStrong,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                textStyle:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              child: loading
                  ? const SizedBox.square(
                      dimension: 22,
                      child: CircularProgressIndicator(
                          strokeWidth: 2.2, color: Colors.white))
                  : const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('تسجيل الدخول'),
                        SizedBox(width: 10),
                        Icon(Icons.login_rounded, size: 20),
                      ],
                    ),
            ),
          ),
          if (!kReleaseMode) ...[
            const SizedBox(height: AdminSpace.md),
            Text('بيانات العرض مدخلة مسبقاً',
                textAlign: TextAlign.center, style: context.text.bodySmall),
          ],
          const SizedBox(height: 32),
          const _LoginCredit(),
        ],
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

/// Elevated rounded surface that holds the login content.
class _LoginCard extends StatelessWidget {
  const _LoginCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: p.border.withValues(alpha: dark ? 1 : .7)),
        boxShadow: [
          BoxShadow(
            color: YallaColors.navy.withValues(alpha: dark ? .5 : .12),
            blurRadius: 48,
            offset: const Offset(0, 24),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: child,
      ),
    );
  }
}

/// Deep brand panel: Basmala, the official logo and the verse.
class _LoginBrandPanel extends StatelessWidget {
  const _LoginBrandPanel({this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final basmala = TextStyle(
      fontFamily: _loginNaskh,
      fontWeight: FontWeight.w700,
      fontSize: compact ? 27 : 36,
      height: 1.7,
      color: Colors.white,
    );
    final verse = TextStyle(
      fontFamily: _loginNaskh,
      fontSize: compact ? 18 : 23,
      height: 1.8,
      color: _loginGold,
    );

    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: AlignmentDirectional.topStart,
          end: AlignmentDirectional.bottomEnd,
          colors: [_loginMid, YallaColors.navy, _loginDeep],
          stops: [0, .55, 1],
        ),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _StarLatticePainter(
                  color: Colors.white.withValues(alpha: .05),
                  cell: compact ? 48 : 60),
            ),
          ),
          // Soft brand glow behind the logo.
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0, -.05),
                  radius: .75,
                  colors: [
                    YallaColors.primary.withValues(alpha: .28),
                    YallaColors.primary.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(
                horizontal: compact ? 22 : 44, vertical: compact ? 26 : 52),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(_withoutAllahLigature(_loginBasmala),
                    key: const Key('login-basmala'),
                    textAlign: TextAlign.center,
                    style: basmala),
                SizedBox(height: compact ? 10 : 14),
                _GoldOrnament(width: compact ? 150 : 210),
                SizedBox(height: compact ? 18 : 30),
                Container(
                  padding: EdgeInsets.symmetric(
                      horizontal: compact ? 22 : 30,
                      vertical: compact ? 14 : 20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(compact ? 20 : 26),
                    border: Border.all(
                        color: _loginGold.withValues(alpha: .55), width: 1.2),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: .28),
                        blurRadius: 30,
                        offset: const Offset(0, 14),
                      ),
                    ],
                  ),
                  child: YallaCashLogo(height: compact ? 70 : 104),
                ),
                SizedBox(height: compact ? 18 : 30),
                Text(_withoutAllahLigature(_loginVerse),
                    key: const Key('login-verse'),
                    textAlign: TextAlign.center,
                    style: verse),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Developer credit under the form.
class _LoginCredit extends StatelessWidget {
  const _LoginCredit();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final accent = Theme.of(context).colorScheme.primary;
    return Container(
      key: const Key('login-credit'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: p.surfaceMuted,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.border),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [YallaColors.primary, YallaColors.primaryStrong],
              ),
              border: Border.all(color: _loginGold, width: 1.2),
            ),
            child:
                const Icon(Icons.code_rounded, color: Colors.white, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    text: 'تطوير شركة ',
                    children: [
                      TextSpan(
                        text: _loginCompany,
                        style: TextStyle(
                            color: accent, fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                  style: context.text.bodyMedium?.copyWith(
                      color: p.textPrimary, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(_loginOwner,
                    style: context.text.bodySmall
                        ?.copyWith(color: p.textSecondary, height: 1.5)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Thin gold rule with a small diamond in the middle.
class _GoldOrnament extends StatelessWidget {
  const _GoldOrnament({required this.width});

  final double width;

  @override
  Widget build(BuildContext context) {
    Widget line(bool towardsCenter) => Expanded(
          child: Container(
            height: 1.2,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: towardsCenter
                    ? [_loginGold.withValues(alpha: 0), _loginGold]
                    : [_loginGold, _loginGold.withValues(alpha: 0)],
              ),
            ),
          ),
        );
    return SizedBox(
      width: width,
      child: Row(
        children: [
          line(true),
          const SizedBox(width: 8),
          Transform.rotate(
            angle: pi / 4,
            child: Container(width: 8, height: 8, color: _loginGold),
          ),
          const SizedBox(width: 8),
          line(false),
        ],
      ),
    );
  }
}

/// Faint lattice of eight-pointed stars (two overlapping squares per cell).
class _StarLatticePainter extends CustomPainter {
  const _StarLatticePainter({required this.color, required this.cell});

  final Color color;
  final double cell;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final r = cell * .3;
    for (var y = 0.0; y < size.height + cell; y += cell) {
      for (var x = 0.0; x < size.width + cell; x += cell) {
        final c = Offset(x + cell / 2, y + cell / 2);
        for (final a in [0.0, pi / 4]) {
          final path = Path();
          for (var i = 0; i < 4; i++) {
            final angle = a + i * pi / 2;
            final point = c + Offset(cos(angle), sin(angle)) * r;
            i == 0
                ? path.moveTo(point.dx, point.dy)
                : path.lineTo(point.dx, point.dy);
          }
          path.close();
          canvas.drawPath(path, paint);
        }
        canvas.drawCircle(c, r * .28, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_StarLatticePainter old) =>
      old.color != color || old.cell != cell;
}
