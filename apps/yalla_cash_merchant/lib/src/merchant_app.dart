import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_merchant/src/team/merchant_team.dart';
import 'package:yalla_cash_merchant/src/ui/merchant_summary.dart';
import 'package:yalla_cash_merchant/src/ui/merchant_dashboard.dart';
import 'package:yalla_cash_merchant/src/ui/merchant_login.dart';
import 'package:yalla_cash_merchant/src/ui/merchant_theme.dart';

export 'package:yalla_cash_merchant/src/ui/merchant_dashboard.dart';
export 'package:yalla_cash_merchant/src/ui/merchant_login.dart';

class YallaCashMerchantApp extends StatefulWidget {
  const YallaCashMerchantApp({
    super.key,
    this.runtime,
    this.cubit,
    this.store,
    this.repository,
  });

  /// Tests only: serve the app from this repository (no session restore).
  final YallaCashRepository? repository;
  final YallaCashRuntime? runtime;
  final MerchantAppCubit? cubit;

  /// Test/example injection only. The production Merchant entrypoint uses the
  /// remote repository runtime and does not construct a demo store.
  final YallaCashStore? store;

  @override
  State<YallaCashMerchantApp> createState() => _YallaCashMerchantAppState();
}

class _YallaCashMerchantAppState extends State<YallaCashMerchantApp> {
  YallaCashRuntime? _runtime;
  MerchantAppCubit? _ownedCubit;
  var _ownsRuntime = false;

  YallaCashRepository? _repository;

  MerchantAppCubit get _cubit => widget.cubit ?? _ownedCubit!;

  @override
  void initState() {
    super.initState();
    if (widget.cubit == null) {
      if (widget.repository case final repository?) {
        _repository = repository;
        _ownedCubit = MerchantAppCubit(repository);
      } else if (widget.store case final store?) {
        _repository = InMemoryYallaCashRepository(store);
        _ownedCubit = MerchantAppCubit(_repository!);
      } else {
        _runtime = widget.runtime ?? _merchantProductionRuntime();
        _ownsRuntime = widget.runtime == null;
        _repository = _runtime!.repository;
        _ownedCubit = _runtime!.merchantCubit();
      }
    }
    if (widget.store == null && widget.repository == null) {
      unawaited(_restoreSession());
    }
  }

  /// The startup page is shown only while the saved session is restored, so
  /// signing in keeps the sign-in page (and what was typed) on screen.
  bool _restoring = false;
  bool _restoreFailed = false;

  Future<void> _restoreSession() async {
    setState(() {
      _restoring = true;
      _restoreFailed = false;
    });
    await _cubit.restoreSession();
    if (!mounted) return;
    setState(() {
      _restoreFailed = _restoring && _cubit.state.status == LoadStatus.failure;
      _restoring = false;
    });
  }

  /// Leaves the startup page; a restore still running may finish by itself.
  void _showSignIn() => setState(() {
        _restoring = false;
        _restoreFailed = false;
      });

  @override
  void dispose() {
    _ownedCubit?.close();
    if (_ownsRuntime) _runtime?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<MerchantAppState>(
        stream: _cubit.stream,
        initialData: _cubit.state,
        builder: (context, snapshot) {
          final state = snapshot.data ?? _cubit.state;
          return MaterialApp(
            debugShowCheckedModeBanner: false,
            title: 'يلا كاش للمحلات',
            theme: buildMerchantTheme(Brightness.light),
            darkTheme: buildMerchantTheme(Brightness.dark),
            builder: (context, child) => Directionality(
              textDirection: TextDirection.rtl,
              child: child ?? const SizedBox.shrink(),
            ),
            home: _homeForState(state),
          );
        },
      );

  Widget _homeForState(MerchantAppState state) {
    if (state.workspace != null) {
      return MerchantWorkspace(
        cubit: _cubit,
        state: state,
        platform: _repository == null ? null : PlatformApi(_repository!),
      );
    }
    if (_restoring || _restoreFailed) {
      return YcStartupScreen(
        failed: _restoreFailed,
        onRetry: () => unawaited(_restoreSession()),
        onSignIn: _showSignIn,
      );
    }
    return MerchantLoginScreen(cubit: _cubit, state: state);
  }
}

YallaCashRuntime _merchantProductionRuntime() {
  // Uses the SHARED environment resolver so this app always targets the same
  // backend as admin/customer in the same runtime environment
  // (--dart-define=YALLA_CASH_API_BASE_URL for production; platform-aware
  // localhost / Android-emulator defaults locally). No app-specific URL.
  return YallaCashRuntime.fromEnvironment(
    environment: YallaCashEnvironment.fromEnvironment(useRemoteBackend: true),
  );
}

enum MerchantView { dashboard, scan, invoice, success }

class MerchantWorkspace extends StatefulWidget {
  const MerchantWorkspace({
    required this.cubit,
    required this.state,
    this.platform,
    super.key,
  });

  final MerchantAppCubit cubit;
  final MerchantAppState state;

  /// Linked accounts and notifications; null keeps the basic workspace.
  final PlatformApi? platform;

  @override
  State<MerchantWorkspace> createState() => _MerchantWorkspaceState();
}

class _MerchantWorkspaceState extends State<MerchantWorkspace> {
  MerchantView view = MerchantView.dashboard;
  String? scannedPayload;
  String? invoiceIdempotencyKey;
  final amountController = TextEditingController();
  FeatureFlags _flags = const FeatureFlags();

  /// The bell appears once this account's inbox has loaded (servers without
  /// it simply show no bell).
  var _inboxAvailable = false;
  var _unread = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadFeatures());
    unawaited(_loadUnread());
  }

  /// Menu: the owner's linked store accounts (with the flag on) and sign-out.
  void _openMenu(MerchantWorkspaceSnapshot snapshot) {
    final api = widget.platform;
    final showAccounts = api != null &&
        _flags.merchantTeams &&
        snapshot.account.role == MerchantTeamRole.owner;
    unawaited(showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        final scheme = Theme.of(sheetContext).colorScheme;
        return SafeArea(
          child: Padding(
            key: const Key('merchant-menu-sheet'),
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: Text(snapshot.store.name,
                      style: const TextStyle(fontWeight: FontWeight.w900)),
                  subtitle: Text(
                      '${snapshot.account.displayLabel ?? snapshot.account.email} · ${merchantRoleLabel(snapshot.account.role)}'),
                ),
                const Divider(),
                if (showAccounts)
                  ListTile(
                    key: const Key('menu-linked-accounts'),
                    leading: const Icon(Icons.groups_2_outlined),
                    title: const Text('الحسابات المرتبطة بالمحل'),
                    subtitle: const Text('الموظفون وعملياتهم غير المسوّاة'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      unawaited(Navigator.of(context).push(
                          MaterialPageRoute<void>(
                              builder: (_) => LinkedAccountsPage(api: api))));
                    },
                  ),
                ListTile(
                  key: const Key('menu-logout'),
                  leading: Icon(Icons.logout_rounded, color: scheme.error),
                  title: Text('تسجيل الخروج',
                      style: TextStyle(color: scheme.error)),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    unawaited(widget.cubit.logout());
                  },
                ),
              ],
            ),
          ),
        );
      },
    ));
  }

  /// The flag decides whether the owner's menu offers linked accounts.
  Future<void> _loadFeatures() async {
    final api = widget.platform;
    if (api == null) return;
    final flags = await api.features();
    if (mounted) setState(() => _flags = flags);
  }

  Future<void> _loadUnread() async {
    final api = widget.platform;
    if (api == null) return;
    try {
      final inbox = await api.merchantInbox();
      if (!mounted) return;
      setState(() {
        _inboxAvailable = true;
        _unread = inbox.unreadCount;
      });
    } on Object {
      // The bell is optional.
    }
  }

  void _openInbox() {
    final api = widget.platform;
    if (api == null) return;
    unawaited(Navigator.of(context)
        .push(MaterialPageRoute<void>(
            builder: (_) => MerchantNotificationsPage(api: api)))
        .then((_) => _loadUnread()));
  }

  @override
  void dispose() {
    amountController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.state.workspace!;
    final isLoading = widget.state.status == LoadStatus.loading;

    return Scaffold(
      appBar: AppBar(
        leading: view == MerchantView.dashboard
            ? null
            : IconButton(
                onPressed: isLoading ? null : _goHome,
                icon: const Icon(Icons.arrow_back_rounded),
              ),
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const YallaCashLogo(height: 34, markOnly: true),
            const SizedBox(width: 8),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    snapshot.store.name,
                    key: const Key('merchant-store-name'),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                  Text(
                      snapshot.account.role == MerchantTeamRole.owner
                          ? 'يلا كاش للمحلات'
                          : '${snapshot.account.displayLabel ?? 'حساب المحل'} · ${merchantRoleLabel(snapshot.account.role)}',
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: Theme.of(context).colorScheme.primary,
                          )),
                ],
              ),
            ),
          ],
        ),
        actions: [
          if (view == MerchantView.dashboard && _inboxAvailable)
            MerchantHeaderButton(
              key: const Key('merchant-bell'),
              icon: Icons.notifications_none_rounded,
              tooltip: 'الإشعارات',
              showDot: _unread > 0,
              dotKey: const Key('merchant-unread-dot'),
              onPressed: _openInbox,
            ),
          const SizedBox(width: 6),
          MerchantHeaderButton(
            key: const Key('merchant-menu'),
            icon: Icons.menu_rounded,
            tooltip: 'القائمة',
            onPressed: isLoading ? null : () => _openMenu(snapshot),
          ),
          const SizedBox(width: 10),
        ],
      ),
      body: SafeArea(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          child: switch (view) {
            MerchantView.dashboard => MerchantDashboard(
                snapshot: snapshot,
                isRefreshing: isLoading,
                errorMessage: widget.state.failure == null
                    ? null
                    : merchantFailureMessage(widget.state.failure!),
                onScan: () => setState(() => view = MerchantView.scan),
                onRefresh: () {
                  unawaited(widget.cubit.refresh());
                  unawaited(_loadUnread());
                },
                ownOnly: snapshot.account.role != MerchantTeamRole.owner,
              ),
            MerchantView.scan => MerchantScanner(
                isResolving: isLoading,
                errorMessage: widget.state.failure == null
                    ? null
                    : merchantFailureMessage(widget.state.failure!),
                onPayload: _handlePayload,
              ),
            MerchantView.invoice => MerchantInvoiceForm(
                customer: widget.state.scannedCustomer!,
                amountController: amountController,
                isSubmitting: isLoading,
                errorMessage: widget.state.failure == null
                    ? null
                    : merchantFailureMessage(widget.state.failure!),
                onConfirm: _confirmInvoice,
              ),
            MerchantView.success => MerchantSuccess(
                transaction: widget.state.lastTransaction!,
                onNewSale: _startNewSale,
                onHome: _goHome,
              ),
          },
        ),
      ),
    );
  }

  Future<bool> _handlePayload(String payload) async {
    scannedPayload = payload;
    invoiceIdempotencyKey = _newUuidV4();
    await widget.cubit.resolveQr(payload);
    if (!mounted) return false;

    final customer = widget.cubit.state.scannedCustomer;
    if (customer == null) {
      _showSnack(merchantFailureMessage(widget.cubit.state.failure));
      return false;
    }

    setState(() => view = MerchantView.invoice);
    return true;
  }

  Future<void> _confirmInvoice() async {
    final payload = scannedPayload;
    if (payload == null) return;

    final amount = int.tryParse(amountController.text.replaceAll(',', '')) ?? 0;
    if (amount <= 0) return;

    await widget.cubit.registerInvoice(
      customerQrPayload: payload,
      amountSyp: amount,
      idempotencyKey: invoiceIdempotencyKey ??= _newUuidV4(),
    );
    if (!mounted) return;

    if (widget.cubit.state.lastTransaction == null) {
      _showSnack(merchantFailureMessage(widget.cubit.state.failure));
      return;
    }

    setState(() => view = MerchantView.success);
  }

  void _startNewSale() {
    amountController.clear();
    scannedPayload = null;
    invoiceIdempotencyKey = null;
    widget.cubit.resetSaleFlow();
    setState(() => view = MerchantView.scan);
  }

  void _goHome() {
    amountController.clear();
    scannedPayload = null;
    invoiceIdempotencyKey = null;
    widget.cubit.resetSaleFlow();
    setState(() => view = MerchantView.dashboard);
    unawaited(_loadUnread());
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}

class MerchantScanner extends StatefulWidget {
  const MerchantScanner({
    required this.onPayload,
    required this.isResolving,
    this.errorMessage,
    super.key,
  });

  final Future<bool> Function(String) onPayload;
  final bool isResolving;
  final String? errorMessage;

  @override
  State<MerchantScanner> createState() => _MerchantScannerState();
}

class _MerchantScannerState extends State<MerchantScanner> {
  final controller =
      MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool handled = false;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListView(
        key: const ValueKey('merchant-scan'),
        padding: const EdgeInsets.all(18),
        children: [
          Text(
            'مسح كود الزبون',
            style: Theme.of(context)
                .textTheme
                .titleLarge
                ?.copyWith(fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: AspectRatio(
              aspectRatio: 1,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  MobileScanner(
                    controller: controller,
                    errorBuilder: (context, error) =>
                        _ScannerError(message: scannerErrorMessage(error)),
                    placeholderBuilder: (context) => const ColoredBox(
                      color: Colors.black,
                      child: Center(
                        child: CircularProgressIndicator(color: Colors.white),
                      ),
                    ),
                    onDetect: (capture) {
                      if (handled ||
                          widget.isResolving ||
                          capture.barcodes.isEmpty) {
                        return;
                      }
                      final payload = capture.barcodes.first.rawValue;
                      if (payload == null) {
                        return;
                      }
                      handled = true;
                      unawaited(_resolve(payload));
                    },
                  ),
                  Center(
                    child: Container(
                      width: 230,
                      height: 230,
                      decoration: BoxDecoration(
                        border:
                            Border.all(color: YallaColors.primary, width: 3),
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                  ),
                  if (widget.isResolving)
                    const ColoredBox(
                      color: Color(0x66000000),
                      child: Center(
                        child: CircularProgressIndicator(color: Colors.white),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'وجّه الكاميرا نحو QR الظاهر في تطبيق الزبون.',
            textAlign: TextAlign.center,
          ),
          if (widget.errorMessage != null) ...[
            const SizedBox(height: 14),
            MerchantInlineError(message: widget.errorMessage!),
          ],
        ],
      );

  Future<void> _resolve(String payload) async {
    final accepted = await widget.onPayload(payload);
    if (!accepted && mounted) setState(() => handled = false);
  }
}

class _ScannerError extends StatelessWidget {
  const _ScannerError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: Colors.black,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.videocam_off_rounded,
                    color: Colors.white, size: 42),
                const SizedBox(height: 12),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ),
      );
}

class MerchantInvoiceForm extends StatefulWidget {
  const MerchantInvoiceForm({
    required this.customer,
    required this.amountController,
    required this.onConfirm,
    required this.isSubmitting,
    this.errorMessage,
    super.key,
  });

  final Customer customer;
  final TextEditingController amountController;
  final VoidCallback onConfirm;
  final bool isSubmitting;
  final String? errorMessage;

  @override
  State<MerchantInvoiceForm> createState() => _MerchantInvoiceFormState();
}

class _MerchantInvoiceFormState extends State<MerchantInvoiceForm> {
  @override
  Widget build(BuildContext context) {
    final amount =
        int.tryParse(widget.amountController.text.replaceAll(',', '')) ?? 0;
    return ListView(
      key: const ValueKey('merchant-invoice'),
      padding: const EdgeInsets.all(18),
      children: [
        Text(
          'إضافة الفاتورة',
          style: Theme.of(context)
              .textTheme
              .titleLarge
              ?.copyWith(fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 14),
        Card(
          child: ListTile(
            leading:
                const CircleAvatar(child: Icon(Icons.person_outline_rounded)),
            title: Text(widget.customer.name,
                style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle:
                Text('${widget.customer.governorate} · تم التحقق من الكود'),
            trailing:
                const Icon(Icons.verified_rounded, color: YallaColors.success),
          ),
        ),
        const SizedBox(height: 22),
        TextField(
          key: const Key('invoice-amount'),
          controller: widget.amountController,
          enabled: !widget.isSubmitting,
          keyboardType: TextInputType.number,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900),
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            labelText: 'قيمة الفاتورة بالليرة السورية',
            suffixText: 'ل.س',
          ),
        ),
        if (widget.errorMessage != null) ...[
          const SizedBox(height: 14),
          MerchantInlineError(message: widget.errorMessage!),
        ],
        const SizedBox(height: 18),
        FilledButton(
          key: const Key('confirm-invoice'),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(56),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          ),
          onPressed:
              amount > 0 && !widget.isSubmitting ? widget.onConfirm : null,
          child: widget.isSubmitting
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('تأكيد العملية'),
        ),
      ],
    );
  }
}

class MerchantSuccess extends StatelessWidget {
  const MerchantSuccess({
    required this.transaction,
    required this.onNewSale,
    required this.onHome,
    super.key,
  });

  final LoyaltyTransaction transaction;
  final VoidCallback onNewSale;
  final VoidCallback onHome;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: ListView(
          key: const ValueKey('merchant-success'),
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
          children: [
            const CircleAvatar(
              radius: 36,
              backgroundColor: Color(0x221F9D6B),
              child: Icon(Icons.check_rounded,
                  size: 40, color: YallaColors.success),
            ),
            const SizedBox(height: 14),
            Text(
              'تمت العملية بنجاح',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 4),
            Text(
              'فاتورة بقيمة ${formatNumber(transaction.amountSyp)} ل.س',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge,
            ),
            const SizedBox(height: 22),
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: [
                  ListTile(
                    title: const Text('العمولة المستحقة عليك'),
                    trailing: Text(
                      '${formatNumber(transaction.commissionAmountSyp)} ل.س',
                      style: TextStyle(
                        color: accentColor(context),
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    title: const Text('النقاط المضافة للزبون'),
                    trailing: Text(
                      formatNumber(transaction.customerPointsEarned),
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w900),
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    title: const Text('رقم العملية'),
                    subtitle: SelectableText(
                      transaction.id,
                      textDirection: TextDirection.ltr,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'يتم التحاسب نقداً مطلع كل شهر بناءً على مجموع العمليات المسجلة.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 22),
            FilledButton.icon(
              key: const Key('success-new-sale'),
              onPressed: onNewSale,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(56),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
              ),
              icon: const Icon(Icons.qr_code_scanner_rounded),
              label: const Text('عملية جديدة'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: onHome,
              style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(50)),
              child: const Text('العودة للرئيسية'),
            ),
          ],
        ),
      ),
    );
  }
}

String merchantFailureMessage(YallaCashFailure? failure) {
  if (failure == null) return 'تعذر إتمام الطلب. حاول مرة أخرى.';
  switch (failure.code) {
    case 'network_unavailable':
      return 'تعذر الاتصال بالخادم. تحقق من الشبكة وحاول مرة أخرى.';
    case 'request_timeout':
      return 'انتهت مهلة الاتصال بالخادم. حاول مرة أخرى.';
    case 'unauthorized':
      // The backend returns HTTP 401 with this same generic code for both a
      // real merchant session/login failure AND an expired/invalid scanned
      // Customer QR token (see MerchantService.customerIdFromQr) — the two
      // are distinguished here by the underlying message text so a QR
      // failure is never mistaken for the merchant's own session expiring.
      if (failure.message.contains('QR token')) {
        return 'انتهت صلاحية رمز QR. اطلب من الزبون عرض الرمز الجديد ثم أعد المسح.';
      }
      return 'انتهت الجلسة أو بيانات الدخول غير صحيحة.';
    case 'forbidden':
      return 'هذا الحساب لا يملك صلاحية الوصول إلى بيانات المحل.';
    case 'not_found':
      return 'لم يتم العثور على البيانات المطلوبة.';
    case 'conflict':
      return 'تم تسجيل هذه العملية سابقاً أو توجد حالة تمنع تكرارها.';
    case 'bad_request':
      return 'الطلب غير صالح. تحقق من البيانات وحاول مرة أخرى.';
    default:
      return failure.message.isEmpty
          ? 'تعذر إتمام الطلب. حاول مرة أخرى.'
          : failure.message;
  }
}

String scannerErrorMessage(MobileScannerException error) {
  final raw = error.errorCode.message.toLowerCase();
  if (raw.contains('permission') || raw.contains('denied')) {
    return 'لم يتم منح صلاحية الكاميرا.';
  }
  if (raw.contains('camera')) {
    return 'الكاميرا غير متاحة حالياً.';
  }
  return 'تعذر تشغيل ماسح الكود.';
}

String _newUuidV4() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex =
      bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
