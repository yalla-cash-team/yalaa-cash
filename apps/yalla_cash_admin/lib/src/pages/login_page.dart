part of '../admin_app.dart';

// Admin sign-in. Only the presentation lives here; signing in still goes
// through [AdminAppCubit.signIn] exactly as before, and the widget keys used by
// tests and autofill are unchanged.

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
    final width = MediaQuery.sizeOf(context).width;
    final compact = width < 600;
    final edge = compact ? 20.0 : 40.0;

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
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, viewport) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: viewport.maxHeight),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                      edge, compact ? 16 : 28, edge, compact ? 20 : 28),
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
                        child: YallaCashLogo(
                          key: const Key('login-logo'),
                          height: compact ? 44 : 60,
                        ),
                      ),
                      Padding(
                        padding:
                            EdgeInsets.symmetric(vertical: compact ? 28 : 32),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 420),
                            child: _form(context, p, dark, compact),
                          ),
                        ),
                      ),
                      const _LoginFooter(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _form(BuildContext context, AdminPalette p, bool dark, bool compact) {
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

    return Container(
      key: const Key('login-form'),
      padding: EdgeInsets.fromLTRB(compact ? 22 : 36, compact ? 28 : 36,
          compact ? 22 : 36, compact ? 24 : 32),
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
            Text(
              _loginTitle,
              textAlign: TextAlign.center,
              style: context.text.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
                color: p.textPrimary,
                fontSize: compact ? 20 : 22,
                height: 1.4,
              ),
            ),
            SizedBox(height: compact ? 24 : 28),
            TextField(
              key: const Key('admin-email'),
              controller: emailController,
              textDirection: TextDirection.ltr,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.username],
              textInputAction: TextInputAction.next,
              decoration:
                  field('البريد الإلكتروني', Icons.mail_outline_rounded),
            ),
            const SizedBox(height: 14),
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
              const SizedBox(height: 14),
              AdminBanner(message: failure, tone: AdminTone.danger),
            ],
            const SizedBox(height: 22),
            SizedBox(
              height: 50,
              child: FilledButton(
                key: const Key('admin-login'),
                onPressed: loading ? null : _login,
                style: FilledButton.styleFrom(
                  backgroundColor: YallaColors.primaryStrong,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                  textStyle: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700),
                ),
                child: loading
                    ? const SizedBox.square(
                        dimension: 22,
                        child: CircularProgressIndicator(
                            strokeWidth: 2.2, color: Colors.white))
                    : const Text('تسجيل الدخول'),
              ),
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
