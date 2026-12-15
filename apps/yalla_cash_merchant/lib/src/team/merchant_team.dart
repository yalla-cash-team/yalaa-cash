import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_merchant/src/ui/merchant_summary.dart';

// ---------------------------------------------------------------------------
// Store accounts (owner only, behind the `merchantTeams` flag) and the
// account's notifications. Every amount is the server's stored figure;
// attribution, store scoping and the owner-only rules are enforced on the
// server. Settlements, settlement requests and exports stay in the backend
// and the Admin dashboard; the Merchant app no longer shows them.
// ---------------------------------------------------------------------------

String _syp(int value) => '${formatNumber(value)} ل.س';

String _two(int n) => n.toString().padLeft(2, '0');

String _time(DateTime d) {
  final l = d.toLocal();
  return '${_two(l.hour)}:${_two(l.minute)}';
}

String _dateTime(DateTime? d) {
  if (d == null) return '—';
  return '${formatDate(d.toLocal())} · ${_time(d)}';
}

/// Replaces any visible message so a result never waits behind another.
void _snack(BuildContext context, String message) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..removeCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

String _errorText(Object error, String fallback) =>
    platformErrorMessage(error, fallback: fallback);

/// The Merchant app shows two roles: the owner and "موظف" (cashiers and
/// employees have the same permissions; only the stored name differs).
String merchantRoleLabel(String role) =>
    role.toLowerCase() == MerchantTeamRole.owner ? 'مالك' : 'موظف';

// ---- header ----

/// The 44dp tinted square header button of the Customer app, used for the
/// bell and sign-out. [showDot] adds the small red unread dot (no number).
class MerchantHeaderButton extends StatelessWidget {
  const MerchantHeaderButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.showDot = false,
    this.dotKey,
    super.key,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool showDot;
  final Key? dotKey;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      style: IconButton.styleFrom(
        fixedSize: const Size(44, 44),
        tapTargetSize: MaterialTapTargetSize.padded,
        backgroundColor: Theme.of(context).cardTheme.color ?? scheme.surface,
        foregroundColor: scheme.onSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      icon: showDot
          ? Badge(
              key: dotKey,
              smallSize: 8,
              backgroundColor: YallaColors.danger,
              child: Icon(icon),
            )
          : Icon(icon),
    );
  }
}

// ---- notifications ----

/// The account's unread notifications. Opening one shows it and removes it
/// from the list at once (same behaviour as the Customer app).
class MerchantNotificationsPage extends StatefulWidget {
  const MerchantNotificationsPage({required this.api, super.key});

  final PlatformApi api;

  @override
  State<MerchantNotificationsPage> createState() =>
      _MerchantNotificationsPageState();
}

class _MerchantNotificationsPageState extends State<MerchantNotificationsPage> {
  List<MerchantInboxItem>? _items;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final inbox = await widget.api.merchantInbox();
      if (!mounted) return;
      setState(() =>
          _items = inbox.items.where((i) => !i.isRead).toList(growable: true));
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _open(MerchantInboxItem item) async {
    final items = _items;
    if (items == null) return;
    final index = items.indexOf(item);
    setState(() => items.remove(item));
    unawaited(_markRead(item, index));
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          key: const Key('merchant-notification-detail'),
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(item.title,
                  style: Theme.of(sheetContext)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w900)),
              const SizedBox(height: 4),
              Text(_dateTime(item.createdAt),
                  style: Theme.of(sheetContext).textTheme.bodySmall),
              const SizedBox(height: 14),
              Text(item.body),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _markRead(MerchantInboxItem item, int index) async {
    try {
      await widget.api.markMerchantNotificationRead(item.id);
    } on Object catch (e) {
      if (!mounted) return;
      final items = _items;
      if (items != null) {
        setState(() => items.insert(index.clamp(0, items.length), item));
      }
      _snack(context, _errorText(e, 'تعذر تحديث الإشعار.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: const Text('الإشعارات')),
      body: _error != null
          ? _Retry(
              message: _errorText(_error!, 'تعذر تحميل الإشعارات.'),
              onRetry: _load)
          : items == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: items.isEmpty
                      ? ListView(children: const [
                          SizedBox(height: 120),
                          _EmptyState(
                            icon: Icons.notifications_none_rounded,
                            text: 'لا توجد إشعارات جديدة',
                          ),
                        ])
                      : ListView.separated(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          itemCount: items.length,
                          separatorBuilder: (_, __) =>
                              const Divider(height: 1, indent: 72),
                          itemBuilder: (context, i) {
                            final item = items[i];
                            return ListTile(
                              key: Key('merchant-inbox-${item.id}'),
                              onTap: () => _open(item),
                              leading: CircleAvatar(
                                backgroundColor: YallaColors.surfaceAlt,
                                foregroundColor: YallaColors.primaryStrong,
                                child: const Icon(
                                    Icons.notifications_active_outlined),
                              ),
                              title: Text(item.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w800)),
                              subtitle: Text(
                                item.body,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: Text(
                                item.createdAt == null
                                    ? ''
                                    : formatDate(item.createdAt!.toLocal()),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            );
                          },
                        ),
                ),
    );
  }
}

// ---- linked store accounts ----

/// "الحسابات المرتبطة بالمحل" (owner menu): the store's accounts with their
/// role. Tapping one opens its unsettled sales of this month; adding and
/// managing accounts happens here too.
class LinkedAccountsPage extends StatefulWidget {
  const LinkedAccountsPage({required this.api, super.key});

  final PlatformApi api;

  @override
  State<LinkedAccountsPage> createState() => _LinkedAccountsPageState();
}

class _LinkedAccountsPageState extends State<LinkedAccountsPage> {
  List<TeamAccount>? _accounts;
  Object? _error;
  var _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final generation = ++_generation;
    try {
      final accounts = await widget.api.team();
      if (mounted && generation == _generation) {
        setState(() {
          _accounts = accounts;
          _error = null;
        });
      }
    } on Object catch (e) {
      if (mounted && generation == _generation) setState(() => _error = e);
    }
  }

  Future<void> _add() async {
    final input = await showDialog<(String, String)>(
        context: context, builder: (_) => const _NewMemberDialog());
    if (input == null || !mounted) return;
    try {
      final created = await widget.api.addTeamMember(
          displayLabel: input.$1,
          email: input.$2,
          role: MerchantTeamRole.employee);
      if (!mounted) return;
      unawaited(_load());
      await _showPassword(
          context, created.account.displayLabel, created.temporaryPassword);
    } on Object catch (e) {
      if (mounted) _snack(context, _errorText(e, 'تعذر إضافة الحساب.'));
    }
  }

  Future<void> _edit(TeamAccount member) async {
    final result = await showDialog<(String, bool)>(
      context: context,
      builder: (_) => _EditMemberDialog(member: member),
    );
    if (result == null || !mounted) return;
    try {
      // The role is never changed here (both staff roles are "موظف").
      await widget.api.updateTeamMember(member.id,
          displayLabel: result.$1, isActive: result.$2);
      if (!mounted) return;
      unawaited(_load());
      _snack(context, 'تم تحديث الحساب.');
    } on Object catch (e) {
      if (mounted) _snack(context, _errorText(e, 'تعذر تحديث الحساب.'));
    }
  }

  Future<void> _reset(TeamAccount member) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('كلمة مرور جديدة'),
        content: Text(
            'ستُلغى كلمة المرور الحالية لحساب ${member.displayLabel} ويُسجَّل خروجه من كل الأجهزة.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('متابعة')),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    try {
      final password = await widget.api.resetTeamMemberPassword(member.id);
      if (mounted) await _showPassword(context, member.displayLabel, password);
    } on Object catch (e) {
      if (mounted) _snack(context, _errorText(e, 'تعذر إنشاء كلمة المرور.'));
    }
  }

  void _openAccount(TeamAccount account) {
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => AccountTransactionsPage(api: widget.api, account: account),
    )));
  }

  @override
  Widget build(BuildContext context) {
    final accounts = _accounts;
    final Widget body;
    if (accounts == null && _error != null) {
      body = _Retry(
          message: _errorText(_error!, 'تعذر تحميل الحسابات.'),
          onRetry: _load);
    } else if (accounts == null) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      body = RefreshIndicator(
        onRefresh: _load,
        child: _Constrained(
          child: ListView(
            key: const Key('linked-accounts'),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              Text(
                'يسجّل كل موظف دخوله بحسابه، وتُنسب كل عملية إلى الحساب الذي سجّلها. '
                'اضغط على أي حساب لعرض عملياته غير المسوّاة هذا الشهر.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (final (i, m) in accounts.indexed) ...[
                      if (i > 0) const Divider(height: 1, indent: 68),
                      _AccountRow(
                        account: m,
                        onTap: () => _openAccount(m),
                        onEdit: m.isOwner ? null : () => _edit(m),
                        onResetPassword: m.isOwner ? null : () => _reset(m),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('الحسابات المرتبطة'),
        actions: [
          IconButton(
            key: const Key('team-add'),
            tooltip: 'إضافة موظف',
            onPressed: _add,
            icon: const Icon(Icons.person_add_alt_1_outlined),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: body,
    );
  }
}

class _AccountRow extends StatelessWidget {
  const _AccountRow({
    required this.account,
    required this.onTap,
    this.onEdit,
    this.onResetPassword,
  });

  final TeamAccount account;
  final VoidCallback onTap;
  final VoidCallback? onEdit;
  final VoidCallback? onResetPassword;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = account.displayLabel.trim();
    return ListTile(
      key: Key('linked-account-${account.id}'),
      onTap: onTap,
      contentPadding: const EdgeInsetsDirectional.only(start: 16, end: 4),
      leading: CircleAvatar(
        backgroundColor: YallaColors.surfaceAlt,
        foregroundColor: YallaColors.primaryStrong,
        child: account.isOwner
            ? const Icon(Icons.storefront_outlined, size: 20)
            : Text(name.isEmpty ? '؟' : name.characters.first,
                style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      title: Text(name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w800)),
      subtitle: Text(
        account.isActive
            ? merchantRoleLabel(account.role)
            : '${merchantRoleLabel(account.role)} · موقوف',
        style: TextStyle(
            color: account.isActive ? scheme.onSurfaceVariant : scheme.error),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onEdit != null)
            PopupMenuButton<String>(
              key: Key('team-member-menu-${account.id}'),
              tooltip: 'إدارة الحساب',
              icon: const Icon(Icons.more_vert_rounded),
              onSelected: (v) =>
                  v == 'edit' ? onEdit!() : onResetPassword?.call(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('تعديل')),
                PopupMenuItem(
                    value: 'password', child: Text('كلمة مرور جديدة')),
              ],
            ),
          const Padding(
            padding: EdgeInsetsDirectional.only(end: 8),
            child: Icon(Icons.chevron_right_rounded),
          ),
        ],
      ),
    );
  }
}

/// One account's sales of this month that no completed settlement covers
/// yet. A settlement request does not remove anything; once a settlement is
/// completed its sales leave this list (they stay in the store's records).
class AccountTransactionsPage extends StatefulWidget {
  const AccountTransactionsPage({
    required this.api,
    required this.account,
    super.key,
  });

  final PlatformApi api;
  final TeamAccount account;

  @override
  State<AccountTransactionsPage> createState() =>
      _AccountTransactionsPageState();
}

class _AccountTransactionsPageState extends State<AccountTransactionsPage> {
  AccountOpenTransactions? _data;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final data = await widget.api.accountOpenTransactions(widget.account.id);
      if (mounted) setState(() => _data = data);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.account.displayLabel,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w900)),
            Text(merchantRoleLabel(widget.account.role),
                style: theme.textTheme.labelSmall),
          ],
        ),
      ),
      body: _error != null && data == null
          ? _Retry(
              message: _errorText(_error!, 'تعذر تحميل العمليات.'),
              onRetry: _load)
          : data == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: _Constrained(
                    child: ListView(
                      key: const Key('account-open-transactions'),
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                      children: [
                        SummaryContext(
                          title: 'غير المسوّاة هذا الشهر',
                          detail: data.from == null
                              ? null
                              : 'منذ ${formatDate(data.from!.toLocal())}',
                        ),
                        PrimaryFigureCard(
                          label: 'العمولة المستحقة',
                          amountSyp: data.commissionSyp,
                        ),
                        const SizedBox(height: 8),
                        MetricRow(children: [
                          MetricTile(
                            key: const Key('account-open-count'),
                            label: 'عدد العمليات',
                            value: formatNumber(data.transactionCount),
                          ),
                          MetricTile(
                            key: const Key('account-open-sales'),
                            label: 'قيمة المبيعات',
                            value: formatNumber(data.salesSyp),
                            unit: 'ل.س',
                          ),
                        ]),
                        const SizedBox(height: 24),
                        const _SectionHeader(title: 'العمليات'),
                        if (data.items.isEmpty)
                          const Card(
                            margin: EdgeInsets.zero,
                            child: Padding(
                              padding: EdgeInsets.symmetric(vertical: 28),
                              child: _EmptyState(
                                icon: Icons.task_alt_rounded,
                                text: 'لا توجد عمليات غير مسوّاة هذا الشهر',
                              ),
                            ),
                          )
                        else
                          Card(
                            margin: EdgeInsets.zero,
                            clipBehavior: Clip.antiAlias,
                            child: Column(children: [
                              for (final (i, t) in data.items.indexed) ...[
                                if (i > 0) const Divider(height: 1),
                                _OpenTransactionRow(transaction: t),
                              ],
                            ]),
                          ),
                        const SizedBox(height: 12),
                        Text(
                          'تُزال العمليات من هذه القائمة بعد إتمام تسويتها، وتبقى محفوظة في سجلات المحل.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
    );
  }
}

class _OpenTransactionRow extends StatelessWidget {
  const _OpenTransactionRow({required this.transaction});

  final OpenTransaction transaction;

  @override
  Widget build(BuildContext context) {
    final at = transaction.createdAt;
    return ListTile(
      key: Key('open-transaction-${transaction.id}'),
      title: Text(_syp(transaction.amountSyp),
          style: const TextStyle(fontWeight: FontWeight.w800)),
      subtitle: Text(at == null ? '—' : _dateTime(at)),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text('العمولة', style: Theme.of(context).textTheme.labelSmall),
          Text(_syp(transaction.commissionSyp),
              style: TextStyle(
                  color: accentColor(context),
                  fontWeight: FontWeight.w800)),
        ],
      ),
    );
  }
}

// ---- shared pieces ----

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(title,
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w900)),
      );
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 40, color: scheme.outline),
        const SizedBox(height: 10),
        Text(text,
            textAlign: TextAlign.center,
            style: TextStyle(color: scheme.onSurfaceVariant)),
      ],
    );
  }
}

class _Retry extends StatelessWidget {
  const _Retry({required this.message, required this.onRetry});

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton(
                onPressed: onRetry, child: const Text('إعادة المحاولة')),
          ]),
        ),
      );
}

/// Keeps content at a readable width on tablets and wide windows.
class _Constrained extends StatelessWidget {
  const _Constrained({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: child,
        ),
      );
}

Future<void> _showPassword(
        BuildContext context, String label, String password) =>
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const Key('team-temporary-password'),
        title: Text('حساب $label'),
        content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                  'كلمة المرور المؤقتة تظهر مرة واحدة فقط. سلّمها للموظف مباشرة.'),
              const SizedBox(height: 12),
              SelectableText(password,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 2)),
            ]),
        actions: [
          TextButton(
            onPressed: () => Clipboard.setData(ClipboardData(text: password)),
            child: const Text('نسخ'),
          ),
          FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('تم')),
        ],
      ),
    );

class _NewMemberDialog extends StatefulWidget {
  const _NewMemberDialog();

  @override
  State<_NewMemberDialog> createState() => _NewMemberDialogState();
}

class _NewMemberDialogState extends State<_NewMemberDialog> {
  final _label = TextEditingController();
  final _email = TextEditingController();

  @override
  void dispose() {
    _label.dispose();
    _email.dispose();
    super.dispose();
  }

  bool get _valid =>
      _label.text.trim().length >= 2 && _email.text.trim().contains('@');

  @override
  Widget build(BuildContext context) => AlertDialog(
        key: const Key('team-member-dialog'),
        title: const Text('إضافة موظف'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('team-member-label'),
                controller: _label,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'اسم الموظف'),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('team-member-email'),
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                textDirection: TextDirection.ltr,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                    labelText: 'البريد الإلكتروني لتسجيل الدخول'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('إلغاء')),
          FilledButton(
            key: const Key('team-member-save'),
            onPressed: !_valid
                ? null
                : () => Navigator.pop(
                    context, (_label.text.trim(), _email.text.trim())),
            child: const Text('إضافة'),
          ),
        ],
      );
}

class _EditMemberDialog extends StatefulWidget {
  const _EditMemberDialog({required this.member});

  final TeamAccount member;

  @override
  State<_EditMemberDialog> createState() => _EditMemberDialogState();
}

class _EditMemberDialogState extends State<_EditMemberDialog> {
  late final _label = TextEditingController(text: widget.member.displayLabel);
  late var _active = widget.member.isActive;

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        key: const Key('team-member-dialog'),
        title: const Text('تعديل الحساب'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('team-member-label'),
              controller: _label,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'اسم الموظف'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('الحساب نشط'),
              value: _active,
              onChanged: (v) => setState(() => _active = v),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('إلغاء')),
          FilledButton(
            key: const Key('team-member-save'),
            onPressed: _label.text.trim().length < 2
                ? null
                : () => Navigator.pop(context, (_label.text.trim(), _active)),
            child: const Text('حفظ'),
          ),
        ],
      );
}
