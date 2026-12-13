import 'dart:async';

import 'package:flutter/material.dart' hide Banner;
import 'package:url_launcher/url_launcher.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_customer/src/ui/components.dart';
import 'package:yalla_cash_customer/src/ui/premium.dart';
import 'package:yalla_cash_customer/src/ui/tokens.dart';

/// "حذف الحساب": explains what deletion removes and keeps, then sends a
/// deletion request. The Yalla Cash team carries out the deletion (within 30
/// days) after settling pending requests and the remaining balance; nothing
/// is deleted from this page.
class AccountDeletionPage extends StatefulWidget {
  const AccountDeletionPage({
    required this.repository,
    required this.pointsBalance,
    this.openLink,
    super.key,
  });

  final YallaCashRepository repository;
  final int pointsBalance;

  /// Opens the public deletion page; injectable for tests.
  final Future<void> Function(Uri uri)? openLink;

  @override
  State<AccountDeletionPage> createState() => _AccountDeletionPageState();
}

class _AccountDeletionPageState extends State<AccountDeletionPage> {
  AccountDeletionStatus? _status;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final status = await widget.repository.getAccountDeletionStatus();
      if (!mounted) return;
      setState(() => _status = status);
    } on YallaCashFailure catch (failure) {
      if (!mounted) return;
      setState(() => _error = _message(failure));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _request() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('تأكيد طلب حذف الحساب'),
        content: Text(
          widget.pointsBalance > 0
              ? 'سيُحذف حسابك خلال 30 يوماً. رصيدك الحالي '
                  '${formatNumber(widget.pointsBalance)} نقطة لن يكون قابلاً '
                  'للاستخدام بعد الحذف. هل تريد المتابعة؟'
              : 'سيُحذف حسابك خلال 30 يوماً. هل تريد المتابعة؟',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            key: const Key('account-deletion-confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('إرسال الطلب'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final status = await widget.repository.requestAccountDeletion();
      if (!mounted) return;
      setState(() => _status = status);
    } on YallaCashFailure catch (failure) {
      if (!mounted) return;
      setState(() => _error = _message(failure));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openWebPage() async {
    final uri = Uri.parse(accountDeletionPageUrl);
    final open = widget.openLink;
    if (open != null) return open(uri);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    const gap = SizedBox(height: YcSpace.md);
    return Scaffold(
      appBar: AppBar(title: const Text('حذف الحساب')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          YcSpace.gutter,
          YcSpace.md,
          YcSpace.gutter,
          YcSpace.xxl,
        ),
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (_error != null) ...[
            YcInlineBanner(
              key: const Key('account-deletion-error'),
              message: _error!,
              tone: YcTone.danger,
              actionLabel: 'إعادة المحاولة',
              onAction: () => unawaited(status == null ? _load() : _request()),
            ),
            gap,
          ],
          if (status != null && status.requested) ...[
            YcInlineBanner(
              key: const Key('account-deletion-requested'),
              tone: YcTone.warning,
              icon: Icons.hourglass_top_rounded,
              message: 'طلب الحذف قيد المعالجة'
                  '${status.requestedAt == null ? '' : ' منذ ${_date(status.requestedAt!)}'}'
                  '. سيتواصل معك فريق يلا كاش، ويُنفَّذ الحذف خلال 30 يوماً.',
            ),
            gap,
          ],
          const _Section(
            icon: Icons.delete_outline_rounded,
            title: 'ما الذي يُحذف',
            lines: [
              'اسمك ورقم هاتفك وبريدك الإلكتروني.',
              'بيانات تسجيل الدخول، بما فيها حساب Google المرتبط.',
              'الإشعارات، أسئلتك للمساعد، والمدينة المختارة.',
            ],
          ),
          gap,
          const _Section(
            icon: Icons.receipt_long_outlined,
            title: 'ما الذي يُحفظ دون اسمك',
            lines: [
              'سجلات المشتريات والاستبدال وتسويات المتاجر وعمولاتها، دون أي '
                  'بيانات شخصية، بقدر ما يلزم لتسوية حسابات المتاجر والمحاسبة '
                  'والالتزامات القانونية.',
            ],
          ),
          gap,
          _Section(
            icon: Icons.account_balance_wallet_outlined,
            title: 'رصيدك',
            lines: [
              'رصيدك الحالي: ${formatNumber(widget.pointsBalance)} نقطة.',
              'يمكنك استخدام رصيدك حتى تنفيذ الحذف. بعد الحذف لن يكون الرصيد '
                  'المتبقي قابلاً للاستخدام، وسيتواصل معك الفريق قبل التنفيذ.',
              'إن كان لديك طلب سحب نقدي أو منتج رقمي قيد المراجعة، يُستكمل أولاً.',
            ],
          ),
          gap,
          const _Section(
            icon: Icons.schedule_rounded,
            title: 'المدة',
            lines: ['يُنفَّذ الحذف خلال 30 يوماً من الطلب.'],
          ),
          const SizedBox(height: YcSpace.lg),
          if (status != null && !status.requested)
            FilledButton.icon(
              key: const Key('account-deletion-request'),
              onPressed: _busy ? null : _request,
              icon: const Icon(Icons.delete_forever_rounded),
              label: const Text('طلب حذف الحساب'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 48),
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
            ),
          TextButton.icon(
            key: const Key('account-deletion-web-page'),
            onPressed: _openWebPage,
            icon: const Icon(Icons.open_in_new_rounded),
            label: const Text('صفحة حذف الحساب على الويب'),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(
      {required this.icon, required this.title, required this.lines});

  final IconData icon;
  final String title;
  final List<String> lines;

  @override
  Widget build(BuildContext context) => YcCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                YcIconBadge(icon, size: 36),
                const SizedBox(width: YcSpace.sm),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(title, style: YcType.item(context)),
                  ),
                ),
              ],
            ),
            for (final line in lines)
              Padding(
                padding: const EdgeInsets.only(top: YcSpace.xs),
                child: Text(line, style: YcType.body(context)),
              ),
          ],
        ),
      );
}

String _date(DateTime value) {
  final local = value.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}/${two(local.month)}/${two(local.day)}';
}

String _message(YallaCashFailure failure) {
  if (failure.statusCode == 401 || failure.code == 'unauthorized') {
    return 'انتهت الجلسة. سجّل الدخول مرة أخرى.';
  }
  if (failure.code == 'network_error') {
    return 'تعذر الاتصال بالخادم. تحقق من الشبكة وحاول مجدداً.';
  }
  return 'تعذر إتمام العملية. حاول مجدداً.';
}
