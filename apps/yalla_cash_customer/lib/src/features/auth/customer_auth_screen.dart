part of '../../customer_app.dart';

// Customer sign-in. The welcome step carries the slogan and two clear ways
// in: "تسجيل الدخول" (existing customers: pick the Google account and the
// account opens) and "إنشاء حساب جديد". Both first look for an existing
// account, so nobody registers twice or fills a form again by mistake.

/// The Google account the customer picked, with a fresh Firebase token.
typedef GoogleIdentity = ({String idToken, String? displayName});

class CustomerAuthScreen extends StatefulWidget {
  const CustomerAuthScreen({
    required this.cubit,
    required this.state,
    this.firebaseInitialization,
    this.showDemoLogin = false,
    this.onDemoLogin,
    this.pickGoogleAccount,
    super.key,
  });

  /// Replaces the native Google account selector in tests.
  final Future<GoogleIdentity?> Function()? pickGoogleAccount;

  final CustomerAppCubit cubit;
  final CustomerAppState state;
  final Future<void>? firebaseInitialization;
  final bool showDemoLogin;
  final VoidCallback? onDemoLogin;

  @override
  State<CustomerAuthScreen> createState() => _CustomerAuthScreenState();
}

class _CustomerAuthScreenState extends State<CustomerAuthScreen>
    with SingleTickerProviderStateMixin {
  AuthMethod? method;
  _AuthStage stage = _AuthStage.options;

  /// "إنشاء حساب جديد" is selected instead of "تسجيل الدخول".
  bool registering = false;

  /// The picked identity has no account yet, so the sign-in continues as a
  /// sign-up.
  bool accountNotFound = false;

  /// False with an older server, which cannot save a contact number.
  bool contactPhoneSupported = true;
  final nameController = TextEditingController();
  final contactController = TextEditingController();
  final phoneController = TextEditingController();
  final otpController = TextEditingController();
  PhoneOtpChallenge? otpChallenge;
  String? _pendingOAuthIdToken;
  String? errorMessage;
  bool isLoading = false;
  Timer? resendTimer;
  int resendSeconds = 0;
  late final AnimationController entranceController = AnimationController(
    vsync: this,
    duration: AuthOpening.duration,
  );
  bool entranceStarted = false;

  /// The step shown last, to slide forwards or backwards.
  _AuthStage _shownStage = _AuthStage.options;
  bool _forward = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (entranceStarted) return;
    entranceStarted = true;
    if (YcAuthMotion.reduced(context)) {
      entranceController.value = 1;
    } else {
      entranceController.forward();
    }
  }

  void _finishOpening() {
    if (entranceController.isAnimating) {
      entranceController.animateTo(1, duration: AuthOpening.skip);
    }
  }

  @override
  void dispose() {
    nameController.dispose();
    contactController.dispose();
    phoneController.dispose();
    otpController.dispose();
    resendTimer?.cancel();
    entranceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (stage != _shownStage) {
      _forward = stage.index > _shownStage.index;
      _shownStage = stage;
    }
    final theme = Theme.of(context);
    final insets = MediaQuery.paddingOf(context);
    final stepDuration = YcAuthMotion.resolve(context, YcAuthMotion.step);
    return BackStep(
        enabled: stage != _AuthStage.options,
        onBack: stage == _AuthStage.otp ? _backToPhone : _backToOptions,
        child: Theme(
          data: theme.copyWith(inputDecorationTheme: _authInputTheme(theme)),
          child: _AuthBackdrop(
              child: Scaffold(
            backgroundColor: Colors.transparent,
            // A touch finishes the opening at once; the touch itself still counts.
            body: Listener(
              onPointerDown: (_) => _finishOpening(),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: LayoutBuilder(
                      builder: (context, viewport) => SingleChildScrollView(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: EdgeInsets.only(bottom: insets.bottom),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: viewport.maxHeight - insets.bottom,
                          ),
                          child: Align(
                            alignment: Alignment.topCenter,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 440),
                              child: AnimatedSwitcher(
                                duration: stepDuration,
                                switchInCurve: YcAuthMotion.enter,
                                switchOutCurve: Curves.easeInCubic,
                                layoutBuilder: (current, previous) => Stack(
                                  alignment: Alignment.topCenter,
                                  children: [
                                    ...previous,
                                    if (current != null) current
                                  ],
                                ),
                                transitionBuilder: (child, animation) {
                                  final incoming =
                                      child.key == ValueKey(_shownStage);
                                  // RTL: the next step arrives from the left.
                                  final dx =
                                      (incoming == _forward) ? -.08 : .08;
                                  return FadeTransition(
                                    opacity: animation,
                                    child: SlideTransition(
                                      position: Tween<Offset>(
                                        begin: Offset(dx, 0),
                                        end: Offset.zero,
                                      ).animate(animation),
                                      child: child,
                                    ),
                                  );
                                },
                                child: KeyedSubtree(
                                  key: ValueKey(stage),
                                  child: stage == _AuthStage.options
                                      ? _welcome(context,
                                          viewport.maxHeight - insets.bottom)
                                      : Padding(
                                          padding: EdgeInsets.fromLTRB(
                                              24, insets.top, 24, 0),
                                          child: _stepBody(context),
                                        ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          )),
        ));
  }

  Widget _stepBody(BuildContext context) => switch (stage) {
        _AuthStage.options => const SizedBox.shrink(),
        _AuthStage.phone => _phoneStep(context),
        _AuthStage.otp => _otpStep(context),
        _AuthStage.details => _detailsStep(context),
      };

  // Step 0: the brand stands in the upper third, sized by the screen's height;
  // the actions are centred in what is left. A tablet centres both together.
  Widget _welcome(BuildContext context, double height) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final top = MediaQuery.paddingOf(context).top;
    final free = height - top;
    final compact = free < 640;
    final wide = MediaQuery.sizeOf(context).width > 520;
    final actions = Padding(
      key: const Key('auth-actions'),
      padding:
          EdgeInsets.fromLTRB(24, compact ? 12 : 24, 24, compact ? 12 : 24),
      child: _welcomeActions(context, compact),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: height),
      child: IntrinsicHeight(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              key: const Key('auth-hero'),
              padding: EdgeInsets.fromLTRB(
                  24, top + (free * .035).clamp(8.0, 36.0), 24, 0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  YallaLogoReveal(
                    key: const Key('auth-logo'),
                    animation: entranceController,
                    height: (free * .165).clamp(72.0, 148.0),
                  ),
                  SizedBox(height: (free * .028).clamp(10.0, 26.0)),
                  AuthSloganReveal(
                    animation: entranceController,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'اشتري وخليها ترجعلك',
                        key: const Key('auth-slogan'),
                        maxLines: 1,
                        style: theme.textTheme.displaySmall?.copyWith(
                          fontSize: compact ? 31 : 38,
                          fontWeight: FontWeight.w800,
                          height: 1.3,
                          letterSpacing: 0,
                          color: dark ? Colors.white : YcBrand.ink,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(height: compact ? 4 : 8),
                  AuthReveal(
                    animation: entranceController,
                    order: 0,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 310),
                      child: Text(
                        'نقاط على مشترياتك في المحلات المشاركة، تستبدلها نقداً أو بمنتجات.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontSize: compact ? 14 : 15.5,
                          color: _quietText(context),
                          height: 1.7,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (wide) ...[
              const SizedBox(height: 32),
              actions,
            ] else
              Expanded(child: Center(child: actions)),
          ],
        ),
      ),
    );
  }

  Widget _welcomeActions(BuildContext context, bool compact) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final verb = registering ? 'التسجيل' : 'الدخول';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AuthReveal(
            animation: entranceController,
            order: 1,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _AuthModeSwitch(
                    registering: registering,
                    onChanged: isLoading
                        ? null
                        : (value) => setState(() {
                              registering = value;
                              errorMessage = null;
                            }),
                  ),
                  SizedBox(height: compact ? 10 : 16),
                  // Both lines keep their place, so switching moves nothing.
                  Stack(alignment: Alignment.center, children: [
                    for (final (mode, hint) in const [
                      (
                        false,
                        'لديك حساب؟ اختر حسابك وتعود نقاطك وبياناتك كما هي.'
                      ),
                      (true, 'زبون جديد؟ نحتاج اسمك ورقم الواتساب فقط.'),
                    ])
                      ExcludeSemantics(
                        excluding: mode != registering,
                        child: AnimatedOpacity(
                          opacity: mode == registering ? 1 : 0,
                          duration: YcAuthMotion.resolve(
                              context, YcAuthMotion.message),
                          child: Text(
                            hint,
                            key: mode == registering
                                ? const Key('auth-mode-hint')
                                : null,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                                color: _quietText(context), height: 1.55),
                          ),
                        ),
                      ),
                  ]),
                ])),
        SizedBox(height: compact ? 12 : 22),
        AuthReveal(
          animation: entranceController,
          order: 2,
          child: _PressScale(
              child: FilledButton(
            key: const Key('auth-google'),
            onPressed:
                isLoading ? null : () => unawaited(_continueWithGoogle()),
            style: FilledButton.styleFrom(
              minimumSize: Size.fromHeight(compact ? 54 : 60),
              shape: _buttonShape,
              elevation: dark ? 0 : 10,
              shadowColor: YcBrand.signal.withValues(alpha: .35),
              backgroundColor: YcBrand.signal,
              foregroundColor: Colors.white,
              disabledBackgroundColor: YcBrand.signal.withValues(alpha: .6),
              disabledForegroundColor: Colors.white,
            ),
            child: AnimatedSwitcher(
              duration: YcAuthMotion.resolve(context, YcAuthMotion.focus),
              child: isLoading
                  ? const SizedBox.square(
                      key: ValueKey('google-loading'),
                      dimension: 22,
                      child: CircularProgressIndicator(
                          strokeWidth: 2.4, color: Colors.white),
                    )
                  : Row(
                      key: const ValueKey('google-idle'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const _GoogleMark(),
                        const SizedBox(width: 12),
                        Flexible(child: Text('$verb بحساب Google')),
                      ],
                    ),
            ),
          )),
        ),
        SizedBox(height: compact ? 10 : 14),
        AuthReveal(
          animation: entranceController,
          order: 3,
          child: _PressScale(
              child: OutlinedButton.icon(
            key: const Key('auth-phone'),
            onPressed: isLoading
                ? null
                : () => setState(() {
                      method = AuthMethod.phone;
                      stage = _AuthStage.phone;
                      errorMessage = null;
                    }),
            style: OutlinedButton.styleFrom(
              minimumSize: Size.fromHeight(compact ? 52 : 60),
              shape: _buttonShape,
              foregroundColor: dark ? Colors.white : YcBrand.ink,
              side: BorderSide(
                color: dark ? const Color(0xFF3C6175) : const Color(0xFF86ADC0),
                width: 1.3,
              ),
            ),
            icon: const Icon(Icons.phone_iphone_rounded, size: 20),
            label: Text('$verb برقم الهاتف'),
          )),
        ),
        _AuthMessage(error: errorMessage),
        if (widget.showDemoLogin && widget.onDemoLogin != null)
          TextButton(
            key: const Key('demo-customer-login'),
            onPressed: widget.onDemoLogin,
            child: const Text('دخول سريع للعرض التجريبي'),
          ),
      ],
    );
  }

  // Step 1 of 3: the phone number.
  Widget _phoneStep(BuildContext context) => _StepFrame(
        step: 1,
        steps: registering ? 3 : 2,
        onBack: _backToOptions,
        title: 'رقم هاتفك',
        subtitle: 'سنرسل إليك رمز تحقق في رسالة نصية.',
        children: [
          TextField(
            controller: phoneController,
            keyboardType: TextInputType.phone,
            textInputAction: TextInputAction.done,
            autofillHints: const [AutofillHints.telephoneNumber],
            textDirection: TextDirection.ltr,
            autofocus: true,
            onChanged: (_) => setState(() => errorMessage = null),
            onSubmitted: (_) {
              if (!isLoading) unawaited(_continueToOtp());
            },
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              letterSpacing: .5,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
            decoration: const InputDecoration(
              labelText: 'رقم الهاتف',
              hintText: '09xxxxxxxx',
              hintTextDirection: TextDirection.ltr,
              prefixIcon: Icon(Icons.phone_iphone_rounded),
              // The left end in RTL, so it reads "+963 09…" with the number.
              suffix: Padding(
                padding: EdgeInsetsDirectional.only(start: 10),
                child: Text('+963', textDirection: TextDirection.ltr),
              ),
            ),
          ),
          _AuthMessage(error: errorMessage),
          const SizedBox(height: 24),
          _PrimaryAction(
            label: 'إرسال رمز التحقق',
            loading: isLoading,
            onPressed: _continueToOtp,
          ),
        ],
      );

  // Step 2 of 3: the six-digit code.
  Widget _otpStep(BuildContext context) {
    final theme = Theme.of(context);
    final phone = phoneController.text.trim();
    return _StepFrame(
      step: 2,
      steps: registering ? 3 : 2,
      onBack: _backToPhone,
      title: 'رمز التحقق',
      subtitleWidget: Text.rich(
        TextSpan(children: [
          const TextSpan(text: 'أدخل الرمز المرسل إلى '),
          TextSpan(
            text: '\u2066$phone\u2069',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ]),
        style: theme.textTheme.bodyMedium
            ?.copyWith(color: _muted(context), height: 1.6),
      ),
      children: [
        _OtpBoxes(
          controller: otpController,
          onChanged: () => setState(() => errorMessage = null),
          onSubmitted: () {
            if (!isLoading) unawaited(_verifyOtp());
          },
        ),
        _AuthMessage(error: errorMessage),
        const SizedBox(height: 24),
        _PrimaryAction(
          label: registering ? 'تحقق ومتابعة' : 'تحقق ودخول',
          loading: isLoading,
          onPressed: _verifyOtp,
        ),
        const SizedBox(height: 8),
        // Side by side when they fit, one under the other with large text.
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          children: [
            TextButton(
              key: const Key('otp-resend'),
              onPressed: resendSeconds == 0 && !isLoading ? _resendOtp : null,
              child: Text(resendSeconds == 0
                  ? 'إعادة إرسال الرمز'
                  : 'إعادة الإرسال بعد $resendSeconds ث'),
            ),
            TextButton(
              key: const Key('otp-change-phone'),
              onPressed: _backToPhone,
              child: const Text('تغيير رقم الهاتف'),
            ),
          ],
        ),
      ],
    );
  }

  // Only for a new customer: the name and, on servers that keep one, the
  // WhatsApp contact number.
  Widget _detailsStep(BuildContext context) => _StepFrame(
        step: method == AuthMethod.phone ? 3 : null,
        steps: 3,
        onBack: _backToOptions,
        title: accountNotFound ? 'لا يوجد حساب بعد' : 'أكمل بياناتك',
        subtitle: !accountNotFound
            ? 'يظهر اسمك للمحل عند تسجيل مشترياتك.'
            : method == AuthMethod.phone
                ? 'لم نجد حساباً بهذا الرقم. أكمل بياناتك لإنشاء حساب جديد، أو ارجع واختر حساب Google إن كنت قد سجّلت به.'
                : 'لم نجد حساباً مرتبطاً بحساب Google هذا. أكمل بياناتك لإنشاء حساب جديد، أو ارجع وادخل برقم هاتفك إن كنت قد سجّلت به.',
        children: [
          TextField(
            key: const Key('auth-name'),
            controller: nameController,
            textInputAction: contactPhoneSupported
                ? TextInputAction.next
                : TextInputAction.done,
            autofillHints: const [AutofillHints.name],
            autofocus: nameController.text.isEmpty,
            onChanged: (_) => setState(() => errorMessage = null),
            onSubmitted: contactPhoneSupported
                ? null
                : (_) {
                    if (!isLoading && _canSubmit) unawaited(_submit());
                  },
            decoration: const InputDecoration(
              labelText: 'الاسم الكامل',
              prefixIcon: Icon(Icons.person_outline_rounded),
            ),
          ),
          if (contactPhoneSupported) ...[
            const SizedBox(height: 18),
            _ContactPhoneField(
              controller: contactController,
              onChanged: () => setState(() => errorMessage = null),
              onSubmitted: () {
                if (!isLoading && _canSubmit) unawaited(_submit());
              },
            ),
          ],
          _AuthMessage(error: errorMessage),
          const SizedBox(height: 24),
          _PrimaryAction(
            label: 'إنشاء الحساب',
            loading: isLoading,
            onPressed: _canSubmit ? _submit : null,
          ),
        ],
      );

  Color _muted(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? Colors.white70
          : YcBrand.inkMuted;

  bool get _canSubmit {
    // The governorate is chosen after sign-in (CustomerGovernorateGate) from
    // the governorates activated in Admin, so sign-up only needs a name.
    final hasProfile = nameController.text.trim().length >= 2 &&
        (!contactPhoneSupported || contactController.text.trim().isNotEmpty);
    if (method == AuthMethod.phone) {
      return hasProfile &&
          phoneController.text.trim().length >= 8 &&
          otpChallenge != null &&
          otpController.text.trim().isNotEmpty;
    }
    return hasProfile && _pendingOAuthIdToken != null;
  }

  bool get _canContinuePhone => phoneController.text.trim().length >= 8;

  /// The native account selector, then Firebase. Null when cancelled.
  Future<GoogleIdentity?> _pickGoogleAccount() async {
    await (widget.firebaseInitialization ?? Firebase.initializeApp());
    if (Firebase.apps.isEmpty) {
      throw StateError('Firebase initialization is unavailable.');
    }
    final google = GoogleSignIn();
    try {
      // Forget the last choice, so the selector always shows the accounts.
      await google.signOut();
    } on Object {
      // Nothing was selected before.
    }
    final googleUser = await google.signIn();
    if (googleUser == null) return null;
    final googleAuth = await googleUser.authentication;
    final credential = fb_auth.GoogleAuthProvider.credential(
      accessToken: googleAuth.accessToken,
      idToken: googleAuth.idToken,
    );
    final userCredential =
        await fb_auth.FirebaseAuth.instance.signInWithCredential(credential);
    final idToken = await userCredential.user?.getIdToken();
    if (idToken == null || idToken.isEmpty) {
      throw fb_auth.FirebaseAuthException(
        code: 'missing-id-token',
        message: 'Firebase did not return an ID token.',
      );
    }
    return (idToken: idToken, displayName: googleUser.displayName);
  }

  /// Both modes sign an existing customer straight in; only an identity
  /// without an account goes on to the details step.
  Future<void> _continueWithGoogle() async {
    setState(() {
      isLoading = true;
      errorMessage = null;
    });
    final GoogleIdentity? identity;
    try {
      identity = await (widget.pickGoogleAccount ?? _pickGoogleAccount)();
    } catch (error, stackTrace) {
      debugPrint('GOOGLE_SIGN_IN_FAILED: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (!mounted) return;
      setState(() {
        isLoading = false;
        errorMessage = 'تعذر تسجيل الدخول عبر جوجل. حاول مرة أخرى.';
      });
      return;
    }
    if (!mounted) return;
    if (identity == null) {
      // The customer closed the account selector: not an error.
      setState(() => isLoading = false);
      return;
    }
    final (:idToken, :displayName) = identity;
    final outcome = await widget.cubit.loginWithOAuth(
      provider: AuthMethod.gmail,
      firebaseIdToken: idToken,
    );
    if (!mounted) return;
    method = AuthMethod.gmail;
    _pendingOAuthIdToken = idToken;
    if (nameController.text.trim().isEmpty) {
      nameController.text = displayName?.trim() ?? '';
    }
    _afterExistingSignIn(
      outcome,
      refused: 'تعذر تسجيل الدخول بهذا الحساب. حاول مرة أخرى.',
    );
  }

  void _afterExistingSignIn(CustomerSignInOutcome outcome,
      {required String refused}) {
    setState(() {
      isLoading = false;
      switch (outcome) {
        case CustomerSignInOutcome.signedIn:
          break;
        case CustomerSignInOutcome.noAccount:
        case CustomerSignInOutcome.notSupported:
          contactPhoneSupported = outcome == CustomerSignInOutcome.noAccount;
          accountNotFound =
              outcome == CustomerSignInOutcome.noAccount && !registering;
          stage = _AuthStage.details;
        case CustomerSignInOutcome.failed:
          final failure = widget.cubit.state.failure;
          errorMessage = failure?.statusCode == 401
              ? refused
              : _customerFailureMessage(failure);
      }
    });
  }

  Future<void> _continueToOtp() async {
    if (!_canContinuePhone) {
      setState(() =>
          errorMessage = 'أدخل رقم هاتف صحيحاً مكوناً من 8 أرقام على الأقل.');
      return;
    }
    setState(() {
      isLoading = true;
      errorMessage = null;
      otpController.clear();
    });
    final challenge =
        await widget.cubit.startPhoneOtp(phoneController.text.trim());
    if (!mounted) return;
    if (challenge == null) {
      setState(() {
        isLoading = false;
        errorMessage = _customerFailureMessage(widget.cubit.state.failure);
      });
      return;
    }
    setState(() {
      otpChallenge = challenge;
      stage = _AuthStage.otp;
      isLoading = false;
      errorMessage = null;
    });
  }

  Future<void> _verifyOtp() async {
    setState(() {
      isLoading = true;
      errorMessage = null;
    });
    if (otpChallenge == null || otpController.text.trim().isEmpty) {
      setState(() {
        isLoading = false;
        errorMessage = 'أدخل رمز التحقق الصحيح.';
      });
      return;
    }
    final phone = phoneController.text.trim();
    final outcome = await widget.cubit.loginWithPhoneOtp(
      challengeId: otpChallenge!.challengeId,
      phone: phone,
      code: otpController.text.trim(),
    );
    if (!mounted) return;
    if (contactController.text.isEmpty) contactController.text = phone;
    _afterExistingSignIn(outcome, refused: _refusedOtp);
  }

  static const _refusedOtp =
      'رمز التحقق غير صحيح أو انتهت صلاحيته. أعد إدخاله أو اطلب رمزاً جديداً.';

  Future<void> _resendOtp() async {
    setState(() {
      isLoading = true;
      errorMessage = null;
      resendSeconds = 30;
    });
    final challenge =
        await widget.cubit.startPhoneOtp(phoneController.text.trim());
    if (!mounted) return;
    if (challenge == null) {
      setState(() {
        isLoading = false;
        resendSeconds = 0;
        errorMessage = _customerFailureMessage(widget.cubit.state.failure);
      });
      return;
    }
    setState(() {
      isLoading = false;
      otpChallenge = challenge;
    });
    resendTimer?.cancel();
    resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || resendSeconds <= 1) {
        timer.cancel();
        if (mounted) setState(() => resendSeconds = 0);
        return;
      }
      setState(() => resendSeconds--);
    });
  }

  void _backToOptions() => setState(() {
        stage = _AuthStage.options;
        method = null;
        otpChallenge = null;
        _pendingOAuthIdToken = null;
        accountNotFound = false;
        isLoading = false;
        errorMessage = null;
      });

  void _backToPhone() => setState(() {
        stage = _AuthStage.phone;
        otpChallenge = null;
        isLoading = false;
        errorMessage = null;
      });

  Future<void> _submit() async {
    String? contactPhone;
    if (contactPhoneSupported) {
      contactPhone = normalizeContactPhone(contactController.text);
      if (contactPhone == null) {
        setState(() => errorMessage = _invalidContactPhone);
        return;
      }
    }
    if (method == AuthMethod.phone) {
      final challenge = otpChallenge;
      if (challenge == null) {
        setState(() => errorMessage = 'ابدأ التحقق من رقم الهاتف مرة أخرى.');
        return;
      }
      setState(() {
        isLoading = true;
        errorMessage = null;
      });
      await widget.cubit.verifyPhoneOtp(
        challengeId: challenge.challengeId,
        phone: phoneController.text.trim(),
        code: otpController.text.trim(),
        name: nameController.text.trim(),
        contactPhone: contactPhone,
      );
    } else {
      final idToken = _pendingOAuthIdToken;
      if (idToken == null) {
        setState(() => errorMessage = 'ابدأ تسجيل الدخول مرة أخرى.');
        return;
      }
      setState(() {
        isLoading = true;
        errorMessage = null;
      });
      await widget.cubit.signInWithOAuth(
        provider: method!,
        firebaseIdToken: idToken,
        name: nameController.text.trim(),
        contactPhone: contactPhone,
      );
    }
    if (!mounted) return;
    if (widget.cubit.state.customer == null) {
      setState(() {
        isLoading = false;
        final failure = widget.cubit.state.failure;
        errorMessage = failure?.statusCode == 401
            ? (method == AuthMethod.phone
                ? _refusedOtp
                : 'انتهت صلاحية الاختيار. ارجع واختر حساب Google مرة أخرى.')
            : _customerFailureMessage(failure);
      });
      return;
    }
    setState(() => isLoading = false);
  }
}

enum _AuthStage { options, phone, otp, details }

/// Calm fields: white (or raised) fill, a hairline, a brand focus ring.
InputDecorationThemeData _authInputTheme(ThemeData theme) {
  final dark = theme.brightness == Brightness.dark;
  final line = dark ? YcBrand.darkLine : YcBrand.line;
  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: color, width: width),
      );
  return theme.inputDecorationTheme.copyWith(
    filled: true,
    fillColor: dark ? YcBrand.darkRaised : Colors.white,
    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
    border: border(line),
    enabledBorder: border(line),
    focusedBorder: border(dark ? YcBrand.sky : YcBrand.signal, 1.6),
    errorBorder: border(theme.colorScheme.error),
    focusedErrorBorder: border(theme.colorScheme.error, 1.6),
  );
}

/// "تسجيل الدخول" | "إنشاء حساب جديد": the one choice that comes before how
/// to prove who you are.
const _buttonShape =
    RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(18)));

/// Secondary text that stays readable on the blue end of the backdrop.
Color _quietText(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFB9CCD7)
        : const Color(0xFF47606F);

/// White that cools to ice blue, behind every step of the sign-in. It is one
/// surface outside the Scaffold, so the keyboard does not move it either.
class _AuthBackdrop extends StatelessWidget {
  const _AuthBackdrop({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      key: const Key('auth-backdrop'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? const [YcBrand.darkPage, Color(0xFF0D2331), Color(0xFF123A4E)]
              : const [Colors.white, Color(0xFFF2F9FD), Color(0xFFD6ECF7)],
          stops: const [0, .42, 1],
        ),
      ),
      child: child,
    );
  }
}

/// A button gives very slightly under the finger.
class _PressScale extends StatefulWidget {
  const _PressScale({required this.child});

  final Widget child;

  @override
  State<_PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<_PressScale> {
  bool _down = false;

  void _set(bool value) => setState(() => _down = value);

  @override
  Widget build(BuildContext context) => Listener(
        onPointerDown: (_) => _set(true),
        onPointerUp: (_) => _set(false),
        onPointerCancel: (_) => _set(false),
        child: AnimatedScale(
          scale: _down ? .982 : 1,
          duration: YcAuthMotion.resolve(context, YcAuthMotion.focus),
          curve: AuthOpening.settle,
          child: widget.child,
        ),
      );
}

/// Login or registration: one thumb that glides to the chosen side.
class _AuthModeSwitch extends StatelessWidget {
  const _AuthModeSwitch({required this.registering, required this.onChanged});

  final bool registering;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      height: 54,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: dark ? const Color(0x40000000) : const Color(0x1A0B7EB0),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedAlign(
            alignment: registering
                ? AlignmentDirectional.centerEnd
                : AlignmentDirectional.centerStart,
            duration: YcAuthMotion.resolve(context, YcAuthMotion.step),
            curve: AuthOpening.settle,
            child: FractionallySizedBox(
              widthFactor: .5,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: dark ? const Color(0xFF21465A) : Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: dark
                      ? null
                      : const [
                          BoxShadow(
                            color: Color(0x1F0E4A66),
                            blurRadius: 12,
                            offset: Offset(0, 3),
                          ),
                        ],
                ),
              ),
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _segment(
                  context, 'تسجيل الدخول', false, const Key('auth-mode-login')),
              _segment(context, 'إنشاء حساب جديد', true,
                  const Key('auth-mode-register')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _segment(BuildContext context, String label, bool value, Key key) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final selected = registering == value;
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        child: GestureDetector(
          key: key,
          behavior: HitTestBehavior.opaque,
          onTap: onChanged == null ? null : () => onChanged!(value),
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w400,
                  color: selected
                      ? (dark ? Colors.white : YcBrand.ink)
                      : _quietText(context),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A step of the sign-in flow: back button and progress bar on one line,
/// then a heading, a short line of help and the step's fields.
class _StepFrame extends StatelessWidget {
  const _StepFrame({
    required this.step,
    required this.steps,
    required this.onBack,
    required this.title,
    required this.children,
    this.subtitle,
    this.subtitleWidget,
  });

  /// Null hides the progress bar (the Google path has a single step).
  final int? step;
  final int steps;

  /// Null hides the back button.
  final VoidCallback? onBack;
  final String title;
  final String? subtitle;
  final Widget? subtitleWidget;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted =
        theme.brightness == Brightness.dark ? Colors.white70 : YcBrand.inkMuted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Row(
          children: [
            if (onBack != null)
              IconButton(
                key: const Key('auth-back'),
                tooltip: 'رجوع',
                padding: EdgeInsets.zero,
                alignment: AlignmentDirectional.centerStart,
                onPressed: onBack,
                icon: const Icon(Icons.arrow_back_rounded),
              )
            else
              const SizedBox(height: 48),
            const SizedBox(width: 8),
            if (step != null)
              Expanded(child: _StepBar(step: step!, steps: steps))
            else
              const Spacer(),
            const SizedBox(width: 12),
            const YallaCashLogo(height: 30, markOnly: true),
          ],
        ),
        const SizedBox(height: 36),
        Text(
          title,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w800,
            height: 1.3,
          ),
        ),
        const SizedBox(height: 8),
        subtitleWidget ??
            Text(
              subtitle ?? '',
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: muted, height: 1.6),
            ),
        const SizedBox(height: 28),
        ...children,
        const SizedBox(height: 24),
      ],
    );
  }
}

/// Three short segments; the finished and current ones are filled.
class _StepBar extends StatelessWidget {
  const _StepBar({required this.step, required this.steps});

  final int step;
  final int steps;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final on = dark ? YcBrand.sky : YcBrand.signal;
    final off = dark ? YcBrand.darkLine : YcBrand.line;
    final duration = YcAuthMotion.resolve(context, YcAuthMotion.step);
    return Semantics(
      label: 'الخطوة $step من $steps',
      child: Row(
        key: const Key('auth-step-bar'),
        children: [
          for (var i = 1; i <= steps; i++) ...[
            if (i > 1) const SizedBox(width: 6),
            Expanded(
              child: AnimatedContainer(
                duration: duration,
                curve: YcAuthMotion.enter,
                height: 4,
                decoration: BoxDecoration(
                  color: i <= step ? on : off,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The step's main button; keeps its size while busy.
class _PrimaryAction extends StatelessWidget {
  const _PrimaryAction({
    required this.label,
    required this.loading,
    required this.onPressed,
  });

  final String label;
  final bool loading;
  final Future<void> Function()? onPressed;

  @override
  Widget build(BuildContext context) => FilledButton(
        onPressed:
            loading || onPressed == null ? null : () => unawaited(onPressed!()),
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
        child: AnimatedSwitcher(
          duration: YcAuthMotion.resolve(context, YcAuthMotion.focus),
          child: loading
              ? const SizedBox.square(
                  key: ValueKey('loading'),
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(label, key: ValueKey(label)),
        ),
      );
}

/// Errors open smoothly under the field and close when cleared.
class _AuthMessage extends StatelessWidget {
  const _AuthMessage({required this.error});

  final String? error;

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
        child: error == null
            ? const SizedBox(width: double.infinity)
            : Padding(
                key: ValueKey(error),
                padding: const EdgeInsets.only(top: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.error_outline_rounded,
                        size: 18, color: scheme.error),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        error!,
                        style: TextStyle(
                          color: scheme.error,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

/// Six boxes showing the code typed into one hidden field underneath (one
/// field keeps paste, SMS autofill and screen readers working).
class _OtpBoxes extends StatefulWidget {
  const _OtpBoxes({
    required this.controller,
    required this.onChanged,
    required this.onSubmitted,
  });

  final TextEditingController controller;
  final VoidCallback onChanged;

  /// The keyboard's done key (the customer still confirms; nothing advances
  /// on its own).
  final VoidCallback onSubmitted;

  @override
  State<_OtpBoxes> createState() => _OtpBoxesState();
}

class _OtpBoxesState extends State<_OtpBoxes> {
  final focus = FocusNode();

  @override
  void initState() {
    super.initState();
    focus.addListener(_rebuild);
    widget.controller.addListener(_rebuild);
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_rebuild);
    focus
      ..removeListener(_rebuild)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final code = widget.controller.text;
    final active = dark ? YcBrand.sky : YcBrand.signal;
    final line = dark ? YcBrand.darkLine : YcBrand.line;
    final duration = YcAuthMotion.resolve(context, YcAuthMotion.focus);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        children: [
          Row(
            key: const Key('otp-boxes'),
            children: [
              for (var i = 0; i < 6; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: AnimatedContainer(
                    duration: duration,
                    curve: YcAuthMotion.enter,
                    height: 58,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: dark ? YcBrand.darkRaised : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: focus.hasFocus &&
                                (i == code.length ||
                                    (i == 5 && code.length == 6))
                            ? active
                            : (i < code.length
                                ? active.withValues(alpha: .45)
                                : line),
                        width: focus.hasFocus && i == code.length ? 1.6 : 1,
                      ),
                    ),
                    child: Text(
                      i < code.length ? code[i] : '',
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          Positioned.fill(
            child: Opacity(
              opacity: 0,
              child: TextField(
                controller: widget.controller,
                focusNode: focus,
                autofocus: true,
                keyboardType: TextInputType.number,
                autofillHints: const [AutofillHints.oneTimeCode],
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(6),
                ],
                showCursor: false,
                enableInteractiveSelection: false,
                decoration: const InputDecoration(
                  labelText: 'رمز التحقق',
                  counterText: '',
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                ),
                textInputAction: TextInputAction.done,
                onChanged: (_) => widget.onChanged(),
                onSubmitted: (_) => widget.onSubmitted(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Google's official four-colour "G", drawn from its published shape, on the
/// white tile Google requires on a coloured button.
class _GoogleMark extends StatelessWidget {
  const _GoogleMark();

  @override
  Widget build(BuildContext context) => Container(
        key: const Key('google-mark'),
        width: 32,
        height: 32,
        padding: const EdgeInsets.all(6.5),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(9),
        ),
        child: const CustomPaint(painter: _GoogleGPainter()),
      );
}

class _GoogleGPainter extends CustomPainter {
  const _GoogleGPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 48, size.height / 48);
    final red = Path()
      ..moveTo(24, 9.5)
      ..relativeCubicTo(3.54, 0, 6.71, 1.22, 9.21, 3.6)
      ..relativeLineTo(6.85, -6.85)
      ..cubicTo(35.9, 2.38, 30.47, 0, 24, 0)
      ..cubicTo(14.62, 0, 6.51, 5.38, 2.56, 13.22)
      ..relativeLineTo(7.98, 6.19)
      ..cubicTo(12.43, 13.72, 17.74, 9.5, 24, 9.5)
      ..close();
    final blue = Path()
      ..moveTo(46.98, 24.55)
      ..relativeCubicTo(0, -1.57, -.15, -3.09, -.38, -4.55)
      ..lineTo(24, 20)
      ..relativeLineTo(0, 9.02)
      ..relativeLineTo(12.94, 0)
      ..relativeCubicTo(-.58, 2.96, -2.26, 5.48, -4.78, 7.18)
      ..relativeLineTo(7.73, 6)
      ..relativeCubicTo(4.51, -4.18, 7.09, -10.36, 7.09, -17.65)
      ..close();
    final yellow = Path()
      ..moveTo(10.53, 28.59)
      ..relativeCubicTo(-.48, -1.45, -.76, -2.99, -.76, -4.59)
      ..relativeCubicTo(0, -1.6, .27, -3.14, .76, -4.59)
      ..relativeLineTo(-7.98, -6.19)
      ..cubicTo(.92, 16.46, 0, 20.12, 0, 24)
      ..relativeCubicTo(0, 3.88, .92, 7.54, 2.56, 10.78)
      ..relativeLineTo(7.97, -6.19)
      ..close();
    final green = Path()
      ..moveTo(24, 48)
      ..relativeCubicTo(6.48, 0, 11.93, -2.13, 15.89, -5.81)
      ..relativeLineTo(-7.73, -6)
      ..relativeCubicTo(-2.15, 1.45, -4.92, 2.3, -8.16, 2.3)
      ..relativeCubicTo(-6.26, 0, -11.57, -4.22, -13.47, -9.91)
      ..relativeLineTo(-7.98, 6.19)
      ..cubicTo(6.51, 42.62, 14.62, 48, 24, 48)
      ..close();
    Paint fill(int color) => Paint()..color = Color(color);
    canvas
      ..drawPath(red, fill(0xFFEA4335))
      ..drawPath(blue, fill(0xFF4285F4))
      ..drawPath(yellow, fill(0xFFFBBC05))
      ..drawPath(green, fill(0xFF34A853));
  }

  @override
  bool shouldRepaint(_GoogleGPainter oldDelegate) => false;
}
