part of '../../customer_app.dart';

// The customer's WhatsApp contact number: its field (sign-up and the page
// below) and the page that asks an existing customer once or edits it later.

class _ContactPhoneField extends StatelessWidget {
  const _ContactPhoneField({
    required this.controller,
    required this.onChanged,
    required this.onSubmitted,
  });

  final TextEditingController controller;
  final VoidCallback onChanged;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final muted = dark ? Colors.white70 : YcBrand.inkMuted;
    final typed = controller.text.trim();
    // A number typed with its own country code replaces the default one.
    final ownCode = typed.startsWith('+') || typed.startsWith('00');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: const Key('contact-phone'),
          controller: controller,
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.done,
          textDirection: TextDirection.ltr,
          autofillHints: const [AutofillHints.telephoneNumber],
          inputFormatters: [LengthLimitingTextInputFormatter(24)],
          onChanged: (_) => onChanged(),
          onSubmitted: (_) => onSubmitted(),
          style: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
          decoration: InputDecoration(
            labelText: 'رقم الواتساب',
            hintText: '09xxxxxxxx',
            hintTextDirection: TextDirection.ltr,
            prefixIcon: const Icon(Icons.chat_outlined),
            suffix: ownCode
                ? null
                : const Padding(
                    padding: EdgeInsetsDirectional.only(start: 10),
                    child: Text('+963', textDirection: TextDirection.ltr),
                  ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'حط رقمك المسجّل عالواتساب حتى نقدر نتواصل معك عند الحاجة.',
          style: theme.textTheme.bodySmall?.copyWith(color: muted, height: 1.6),
        ),
        const SizedBox(height: 2),
        Text(
          'ما رح تحتاج رمز تحقق.',
          style: theme.textTheme.bodySmall?.copyWith(
            height: 1.6,
            fontWeight: FontWeight.w700,
            color: dark ? YcBrand.sky : YcBrand.signal,
          ),
        ),
      ],
    );
  }
}

const _invalidContactPhone =
    'أدخل رقم واتساب صحيحاً مثل 0933123456، أو اكتبه مع رمز الدولة.';

/// Asks for (or edits) the WhatsApp number. With [onSkip] it is the one-time
/// question to an existing customer; a failed save then offers to go on, so
/// nobody is kept away from their points by a connection problem.
class ContactPhonePage extends StatefulWidget {
  const ContactPhonePage({
    required this.cubit,
    this.onSkip,
    this.onSaved,
    super.key,
  });

  final CustomerAppCubit cubit;
  final VoidCallback? onSkip;
  final VoidCallback? onSaved;

  @override
  State<ContactPhonePage> createState() => _ContactPhonePageState();
}

class _ContactPhonePageState extends State<ContactPhonePage> {
  late final TextEditingController controller = TextEditingController(
    text: widget.cubit.state.customer?.contactPhone ??
        widget.cubit.state.customer?.phone ??
        '',
  );
  bool saving = false;
  bool saveFailed = false;
  String? error;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final number = normalizeContactPhone(controller.text);
    if (number == null) {
      setState(() => error = _invalidContactPhone);
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    final failure = await widget.cubit.updateContactPhone(number);
    if (!mounted) return;
    setState(() {
      saving = false;
      saveFailed = failure != null;
      error = failure == null ? null : 'تعذر حفظ الرقم. حاول مرة أخرى.';
    });
    if (failure == null) widget.onSaved?.call();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final asking = widget.onSkip != null;
    return Theme(
      data: theme.copyWith(inputDecorationTheme: _authInputTheme(theme)),
      child: Scaffold(
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: _StepFrame(
                  step: null,
                  steps: 1,
                  onBack:
                      asking ? null : () => Navigator.of(context).maybePop(),
                  title: 'رقم التواصل',
                  subtitle: asking
                      ? 'خطوة واحدة لن نكررها: أضف رقمك ليصل إليك فريق يلا كاش عند الحاجة.'
                      : 'يستخدمه فريق يلا كاش للتواصل معك فقط، ولا يغيّر طريقة دخولك.',
                  children: [
                    _ContactPhoneField(
                      controller: controller,
                      onChanged: () => setState(() => error = null),
                      onSubmitted: () {
                        if (!saving) unawaited(_save());
                      },
                    ),
                    _AuthMessage(error: error),
                    const SizedBox(height: 24),
                    _PrimaryAction(
                      label: 'حفظ الرقم',
                      loading: saving,
                      onPressed: _save,
                    ),
                    if (saveFailed && asking)
                      TextButton(
                        key: const Key('contact-phone-later'),
                        onPressed: widget.onSkip,
                        child: const Text('المتابعة الآن والإضافة لاحقاً'),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
