import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_merchant/src/team/merchant_files.dart';

// ---------------------------------------------------------------------------
// Store team features (behind the `merchantTeams` flag): team accounts,
// per-account performance, settlements and settlement requests, the store
// inbox and XLSX exports. Every amount is the server's stored figure.
// Attribution always comes from the signed-in account on the server.
// ---------------------------------------------------------------------------

String _syp(int value) => '${formatNumber(value)} ل.س';

String _dateTime(DateTime? d) {
  if (d == null) return '—';
  final l = d.toLocal();
  return '${formatDate(l)} ${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
}

/// Replaces any visible message so a result never waits behind "preparing".
void _snack(BuildContext context, String message) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..removeCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

String _errorText(Object error, String fallback) => platformErrorMessage(error, fallback: fallback);

/// A period of whole local days; [to] is exclusive.
class MerchantPeriod {
  const MerchantPeriod(this.from, this.to, this.label);

  factory MerchantPeriod.thisMonth([DateTime? now]) {
    final n = now ?? DateTime.now();
    return MerchantPeriod(DateTime(n.year, n.month), DateTime(n.year, n.month, n.day + 1), 'هذا الشهر');
  }

  factory MerchantPeriod.lastDays(int days, [DateTime? now]) {
    final n = now ?? DateTime.now();
    final to = DateTime(n.year, n.month, n.day + 1);
    return MerchantPeriod(to.subtract(Duration(days: days)), to, 'آخر $days يوماً');
  }

  final DateTime from;
  final DateTime to;
  final String label;

  @override
  bool operator ==(Object other) => other is MerchantPeriod && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);
}

Future<void> _export(BuildContext context, Future<DownloadedFile> Function() load) async {
  _snack(context, 'جارٍ تجهيز الملف...');
  try {
    final file = await load();
    final where = await merchantFileSaver(file);
    if (!context.mounted) return;
    _snack(context, where == null ? 'تعذر حفظ الملف على هذا الجهاز.' : 'حُفظ الملف في: $where');
  } on Object catch (e) {
    if (context.mounted) _snack(context, _errorText(e, 'تعذر تنزيل الملف.'));
  }
}

/// Entry tiles on the dashboard. Owners manage the team and settlements;
/// cashiers and employees export their own sales only.
class MerchantTeamSection extends StatelessWidget {
  const MerchantTeamSection({
    required this.api,
    required this.account,
    this.unreadCount = 0,
    this.onInboxClosed,
    super.key,
  });

  final PlatformApi api;
  final MerchantAccount account;
  final int unreadCount;
  final VoidCallback? onInboxClosed;

  bool get _owner => account.role == MerchantTeamRole.owner;

  void _open(BuildContext context, Widget page, {VoidCallback? then}) {
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)).then((_) => then?.call()));
  }

  @override
  Widget build(BuildContext context) {
    final tiles = <Widget>[
      if (_owner) ...[
        _Tile(
          key: const Key('team-tile-members'),
          icon: Icons.groups_2_outlined,
          label: 'فريق المحل',
          onTap: () => _open(context, TeamMembersPage(api: api)),
        ),
        _Tile(
          key: const Key('team-tile-report'),
          icon: Icons.leaderboard_outlined,
          label: 'أداء الفريق',
          onTap: () => _open(context, TeamReportPage(api: api)),
        ),
        _Tile(
          key: const Key('team-tile-settlements'),
          icon: Icons.account_balance_outlined,
          label: 'التسويات',
          onTap: () => _open(context, MerchantSettlementsPage(api: api)),
        ),
        _Tile(
          key: const Key('team-tile-inbox'),
          icon: Icons.notifications_none_rounded,
          label: 'الإشعارات',
          badge: unreadCount,
          onTap: () => _open(context, MerchantInboxPage(api: api), then: onInboxClosed),
        ),
      ],
      _Tile(
        key: const Key('team-tile-export'),
        icon: Icons.download_rounded,
        label: _owner ? 'تصدير العمليات' : 'تصدير عملياتي',
        onTap: () => _open(context, ExportTransactionsPage(api: api, ownOnly: !_owner)),
      ),
    ];
    return GridView.count(
      crossAxisCount: 3,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 1.15,
      children: tiles,
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.icon, required this.label, required this.onTap, this.badge = 0, super.key});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final int badge;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Badge(
                isLabelVisible: badge > 0,
                label: Text('$badge'),
                child: Icon(icon, color: scheme.primary, size: 28),
              ),
              const SizedBox(height: 8),
              Text(label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Loading, error and retry for one request.
class _Loader<T> extends StatefulWidget {
  const _Loader({required this.load, required this.builder, this.reloadKey});

  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data, Future<void> Function() reload) builder;
  final Object? reloadKey;

  @override
  State<_Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<_Loader<T>> {
  T? _data;
  Object? _error;
  var _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  @override
  void didUpdateWidget(covariant _Loader<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reloadKey != widget.reloadKey) unawaited(_reload());
  }

  Future<void> _reload() async {
    final generation = ++_generation;
    setState(() => _error = null);
    try {
      final data = await widget.load();
      if (mounted && generation == _generation) setState(() => _data = data);
    } on Object catch (e) {
      if (mounted && generation == _generation) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_error is YallaCashFailure && (_error! as YallaCashFailure).statusCode == 403
                ? 'هذه الصفحة متاحة لمالك المحل فقط.'
                : _error is YallaCashFailure && isPlatformUnavailable(_error!)
                    ? 'هذه الخدمة غير متاحة حالياً.'
                    : _errorText(_error!, 'تعذر تحميل البيانات.'),
                textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _reload, child: const Text('إعادة المحاولة')),
          ]),
        ),
      );
    }
    final data = _data;
    if (data == null) return const Center(child: CircularProgressIndicator());
    return widget.builder(context, data, _reload);
  }
}

// ---- team members ----

class TeamMembersPage extends StatefulWidget {
  const TeamMembersPage({required this.api, super.key});

  final PlatformApi api;

  @override
  State<TeamMembersPage> createState() => _TeamMembersPageState();
}

class _TeamMembersPageState extends State<TeamMembersPage> {
  var _version = 0;

  Future<void> _add() async {
    final input = await showDialog<(String, String, String)>(context: context, builder: (_) => const _MemberDialog());
    if (input == null || !mounted) return;
    try {
      final created = await widget.api.addTeamMember(displayLabel: input.$1, email: input.$2, role: input.$3);
      if (!mounted) return;
      setState(() => _version++);
      await _showPassword(context, created.account.displayLabel, created.temporaryPassword);
    } on Object catch (e) {
      if (mounted) _snack(context, _errorText(e, 'تعذر إضافة الحساب.'));
    }
  }

  Future<void> _edit(TeamAccount member) async {
    final result = await showDialog<(String, String, bool)>(
      context: context,
      builder: (_) => _MemberDialog(member: member),
    );
    if (result == null || !mounted) return;
    try {
      await widget.api.updateTeamMember(member.id, displayLabel: result.$1, role: result.$2, isActive: result.$3);
      if (!mounted) return;
      setState(() => _version++);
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
        content: Text('ستُلغى كلمة المرور الحالية لحساب ${member.displayLabel} ويُسجَّل خروجه من كل الأجهزة.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('متابعة')),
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

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('فريق المحل')),
        floatingActionButton: FloatingActionButton.extended(
          key: const Key('team-add'),
          onPressed: _add,
          icon: const Icon(Icons.person_add_alt_1_outlined),
          label: const Text('إضافة حساب'),
        ),
        body: _Loader<List<TeamAccount>>(
          reloadKey: _version,
          load: widget.api.team,
          builder: (context, members, reload) => RefreshIndicator(
            onRefresh: reload,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              children: [
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(14),
                    child: Text('يسجّل كل موظف دخوله بحسابه الخاص، وتُنسب كل عملية إلى الحساب الذي سجّلها. '
                        'يرى الكاشير والموظف عملياتهما فقط.'),
                  ),
                ),
                const SizedBox(height: 8),
                for (final m in members)
                  Card(
                    key: Key('team-member-${m.id}'),
                    child: ListTile(
                      leading: CircleAvatar(child: Icon(m.isOwner ? Icons.workspace_premium_outlined : Icons.person_outline)),
                      title: Text(m.displayLabel, style: const TextStyle(fontWeight: FontWeight.w800)),
                      subtitle: Text([
                        MerchantTeamRole.label(m.role),
                        if (!m.isActive) 'موقوف',
                        if (m.email != null) m.email!,
                      ].join(' · ')),
                      trailing: m.isOwner
                          ? null
                          : PopupMenuButton<String>(
                              key: Key('team-member-menu-${m.id}'),
                              onSelected: (v) => v == 'edit' ? _edit(m) : _reset(m),
                              itemBuilder: (_) => const [
                                PopupMenuItem(value: 'edit', child: Text('تعديل')),
                                PopupMenuItem(value: 'password', child: Text('كلمة مرور جديدة')),
                              ],
                            ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
}

Future<void> _showPassword(BuildContext context, String label, String password) => showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const Key('team-temporary-password'),
        title: Text('حساب $label'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('كلمة المرور المؤقتة تظهر مرة واحدة فقط. سلّمها للموظف مباشرة.'),
          const SizedBox(height: 12),
          SelectableText(password,
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: 2)),
        ]),
        actions: [
          TextButton(
            onPressed: () => Clipboard.setData(ClipboardData(text: password)),
            child: const Text('نسخ'),
          ),
          FilledButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('تم')),
        ],
      ),
    );

class _MemberDialog extends StatefulWidget {
  const _MemberDialog({this.member});

  final TeamAccount? member;

  @override
  State<_MemberDialog> createState() => _MemberDialogState();
}

class _MemberDialogState extends State<_MemberDialog> {
  late final _label = TextEditingController(text: widget.member?.displayLabel ?? '');
  final _email = TextEditingController();
  late var _role = widget.member?.role ?? MerchantTeamRole.cashier;
  late var _active = widget.member?.isActive ?? true;

  bool get _isNew => widget.member == null;

  @override
  void dispose() {
    _label.dispose();
    _email.dispose();
    super.dispose();
  }

  bool get _valid => _label.text.trim().length >= 2 && (!_isNew || _email.text.trim().contains('@'));

  @override
  Widget build(BuildContext context) => AlertDialog(
        key: const Key('team-member-dialog'),
        title: Text(_isNew ? 'إضافة حساب للفريق' : 'تعديل الحساب'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(
              key: const Key('team-member-label'),
              controller: _label,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'اسم الموظف'),
            ),
            if (_isNew) ...[
              const SizedBox(height: 12),
              TextField(
                key: const Key('team-member-email'),
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                textDirection: TextDirection.ltr,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'البريد الإلكتروني لتسجيل الدخول'),
              ),
            ],
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: MerchantTeamRole.cashier, label: Text('كاشير')),
                ButtonSegment(value: MerchantTeamRole.employee, label: Text('موظف')),
              ],
              selected: {_role},
              onSelectionChanged: (v) => setState(() => _role = v.first),
            ),
            if (!_isNew)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('الحساب نشط'),
                value: _active,
                onChanged: (v) => setState(() => _active = v),
              ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
          FilledButton(
            key: const Key('team-member-save'),
            onPressed: !_valid
                ? null
                : () => Navigator.pop(
                      context,
                      _isNew
                          ? (_label.text.trim(), _email.text.trim(), _role)
                          : (_label.text.trim(), _role, _active),
                    ),
            child: Text(_isNew ? 'إضافة' : 'حفظ'),
          ),
        ],
      );
}

// ---- team performance ----

class TeamReportPage extends StatefulWidget {
  const TeamReportPage({required this.api, super.key});

  final PlatformApi api;

  @override
  State<TeamReportPage> createState() => _TeamReportPageState();
}

class _TeamReportPageState extends State<TeamReportPage> {
  MerchantPeriod _period = MerchantPeriod.thisMonth();

  static String _change(int current, int previous) {
    if (previous == 0) return current == 0 ? '—' : 'جديد';
    final pct = ((current - previous) * 100 / previous).round();
    return '${pct > 0 ? '+' : ''}$pct%';
  }

  @override
  Widget build(BuildContext context) {
    final presets = [MerchantPeriod.thisMonth(), MerchantPeriod.lastDays(7), MerchantPeriod.lastDays(30)];
    return Scaffold(
      appBar: AppBar(title: const Text('أداء الفريق')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Wrap(spacing: 8, children: [
            for (final p in presets)
              ChoiceChip(label: Text(p.label), selected: p == _period, onSelected: (_) => setState(() => _period = p)),
          ]),
        ),
        Expanded(
          child: _Loader<TeamReport>(
            reloadKey: _period,
            load: () => widget.api.teamReport(from: _period.from, to: _period.to),
            builder: (context, report, reload) => RefreshIndicator(
              onRefresh: reload,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('إجمالي المحل', style: TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      Text(_syp(report.current.salesSyp),
                          style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900)),
                      Text('${formatNumber(report.current.transactionCount)} عملية · '
                          'التغيير عن الفترة السابقة ${_change(report.current.salesSyp, report.previous.salesSyp)}'),
                      Text('العمولة: ${_syp(report.current.commissionSyp)}'),
                    ]),
                  ),
                ),
                const SizedBox(height: 8),
                for (final row in report.items)
                  Card(
                    key: Key('team-report-${row.accountId}'),
                    child: ListTile(
                      title: Text(row.displayLabel, style: const TextStyle(fontWeight: FontWeight.w800)),
                      subtitle: Text('${MerchantTeamRole.label(row.role)}${row.isActive ? '' : ' · موقوف'} · '
                          '${formatNumber(row.current.transactionCount)} عملية '
                          '(السابقة ${formatNumber(row.previous.transactionCount)})'),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(_syp(row.current.salesSyp), style: const TextStyle(fontWeight: FontWeight.w800)),
                          Text(_change(row.current.salesSyp, row.previous.salesSyp),
                              style: Theme.of(context).textTheme.bodySmall),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                Text(
                  'كل عملية محسوبة مرة واحدة فقط ضمن الحساب الذي سجّلها، ومجموع الحسابات يساوي إجمالي المحل. '
                  'العمليات المسجلة قبل إنشاء حسابات الفريق تبقى باسم الحساب الذي سجّلها فعلاً.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}

// ---- settlements and requests ----

class MerchantSettlementsPage extends StatefulWidget {
  const MerchantSettlementsPage({required this.api, super.key});

  final PlatformApi api;

  @override
  State<MerchantSettlementsPage> createState() => _MerchantSettlementsPageState();
}

class _MerchantSettlementsPageState extends State<MerchantSettlementsPage> {
  var _version = 0;

  Future<void> _request(MerchantSettlements data) async {
    final note = await showDialog<String>(context: context, builder: (_) => _RequestDialog(data: data));
    if (note == null || !mounted) return;
    try {
      await widget.api.requestSettlement(note: note);
      if (!mounted) return;
      setState(() => _version++);
      _snack(context, 'أُرسل طلب التسوية إلى الإدارة.');
    } on Object catch (e) {
      if (mounted) _snack(context, _errorText(e, 'تعذر إرسال الطلب.'));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('التسويات')),
        body: _Loader<(MerchantSettlements, List<SettlementRequest>)>(
          reloadKey: _version,
          load: () async => (await widget.api.merchantSettlements(), await widget.api.mySettlementRequests()),
          builder: (context, data, reload) {
            final (s, requests) = data;
            final pending = s.pendingRequestId != null;
            return RefreshIndicator(
              onRefresh: reload,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      const Text('مستحقات غير مسوّاة', style: TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      Text(_syp(s.outstandingCommissionSyp),
                          key: const Key('outstanding-commission'),
                          style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900)),
                      Text('${formatNumber(s.outstandingCount)} عملية بقيمة ${_syp(s.outstandingSalesSyp)}'
                          '${s.outstandingSince == null ? '' : ' منذ ${formatDate(s.outstandingSince!.toLocal())}'}'),
                      const SizedBox(height: 12),
                      if (pending)
                        Text('لديك طلب تسوية قيد المراجعة منذ ${_dateTime(s.pendingRequestAt)}.',
                            key: const Key('pending-request-note'))
                      else
                        FilledButton.icon(
                          key: const Key('request-settlement'),
                          onPressed: s.outstandingCount == 0 ? null : () => _request(s),
                          icon: const Icon(Icons.send_rounded),
                          label: const Text('طلب تسوية'),
                        ),
                      const SizedBox(height: 8),
                      Text('الطلب يُبلغ الإدارة فقط ولا يعني أن المبلغ دُفع. تُسجَّل التسوية بعد استلام الدفعة.',
                          style: Theme.of(context).textTheme.bodySmall),
                    ]),
                  ),
                ),
                const SizedBox(height: 16),
                Text('سجل التسويات', style: Theme.of(context).textTheme.titleMedium),
                if (s.items.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('لا توجد تسويات بعد.')),
                for (final item in s.items)
                  Card(
                    child: ListTile(
                      title: Text(_syp(item.commissionSyp), style: const TextStyle(fontWeight: FontWeight.w800)),
                      subtitle: Text('${item.kind == 'MONTHLY' ? 'شهرية' : 'دورية'} · '
                          '${item.periodStart == null ? '' : formatDate(item.periodStart!.toLocal())} – '
                          '${item.periodEnd == null ? '' : formatDate(item.periodEnd!.toLocal())} · '
                          '${formatNumber(item.transactionCount)} عملية · '
                          '${item.isSettled ? 'مكتملة ${_dateTime(item.settledAt)}' : 'مفتوحة'}'),
                      trailing: IconButton(
                        key: Key('statement-${item.id}'),
                        tooltip: 'كشف التسوية (Excel)',
                        onPressed: () => _export(context, () => widget.api.settlementStatement(item.id)),
                        icon: const Icon(Icons.download_rounded),
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                Text('طلبات التسوية', style: Theme.of(context).textTheme.titleMedium),
                if (requests.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('لا توجد طلبات.')),
                for (final r in requests)
                  Card(
                    key: Key('my-request-${r.id}'),
                    child: ListTile(
                      title: Text('${r.statusLabel} · ${_dateTime(r.createdAt)}'),
                      subtitle: Text([
                        'العمولة عند الطلب: ${_syp(r.outstandingCommissionSyp)}',
                        if (r.note != null) 'ملاحظتك: ${r.note}',
                        if (r.adminNote != null) 'رد الإدارة: ${r.adminNote}',
                      ].join('\n')),
                    ),
                  ),
              ]),
            );
          },
        ),
      );
}

class _RequestDialog extends StatefulWidget {
  const _RequestDialog({required this.data});

  final MerchantSettlements data;

  @override
  State<_RequestDialog> createState() => _RequestDialogState();
}

class _RequestDialogState extends State<_RequestDialog> {
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        key: const Key('settlement-request-dialog'),
        title: const Text('طلب تسوية'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('العمولة المستحقة حالياً: ${_syp(widget.data.outstandingCommissionSyp)} '
              'عن ${formatNumber(widget.data.outstandingCount)} عملية.'),
          const SizedBox(height: 12),
          TextField(
            controller: _note,
            maxLength: 500,
            decoration: const InputDecoration(labelText: 'ملاحظة للإدارة (اختيارية)'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
          FilledButton(
            key: const Key('settlement-request-send'),
            onPressed: () => Navigator.pop(context, _note.text.trim()),
            child: const Text('إرسال الطلب'),
          ),
        ],
      );
}

// ---- inbox ----

class MerchantInboxPage extends StatefulWidget {
  const MerchantInboxPage({required this.api, super.key});

  final PlatformApi api;

  @override
  State<MerchantInboxPage> createState() => _MerchantInboxPageState();
}

class _MerchantInboxPageState extends State<MerchantInboxPage> {
  final _read = <String>{};

  Future<void> _open(MerchantInboxItem item) async {
    if (item.isRead || _read.contains(item.id)) return;
    setState(() => _read.add(item.id));
    try {
      await widget.api.markMerchantNotificationRead(item.id);
    } on Object {
      if (mounted) setState(() => _read.remove(item.id));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('إشعارات المحل')),
        body: _Loader<MerchantInbox>(
          load: widget.api.merchantInbox,
          builder: (context, inbox, reload) => RefreshIndicator(
            onRefresh: reload,
            child: inbox.items.isEmpty
                ? ListView(children: const [
                    SizedBox(height: 120),
                    Center(child: Text('لا توجد إشعارات.')),
                  ])
                : ListView(padding: const EdgeInsets.all(16), children: [
                    for (final item in inbox.items)
                      Card(
                        key: Key('merchant-inbox-${item.id}'),
                        child: ListTile(
                          onTap: () => _open(item),
                          leading: Icon(
                            item.isRead || _read.contains(item.id)
                                ? Icons.notifications_none_rounded
                                : Icons.notifications_active_rounded,
                          ),
                          title: Text(item.title,
                              style: TextStyle(
                                  fontWeight:
                                      item.isRead || _read.contains(item.id) ? FontWeight.w500 : FontWeight.w900)),
                          subtitle: Text('${item.body}\n${_dateTime(item.createdAt)}'),
                        ),
                      ),
                  ]),
          ),
        ),
      );
}

// ---- export ----

class ExportTransactionsPage extends StatefulWidget {
  const ExportTransactionsPage({required this.api, required this.ownOnly, super.key});

  final PlatformApi api;
  final bool ownOnly;

  @override
  State<ExportTransactionsPage> createState() => _ExportTransactionsPageState();
}

class _ExportTransactionsPageState extends State<ExportTransactionsPage> {
  MerchantPeriod _period = MerchantPeriod.thisMonth();

  @override
  Widget build(BuildContext context) {
    final presets = [MerchantPeriod.thisMonth(), MerchantPeriod.lastDays(7), MerchantPeriod.lastDays(30), MerchantPeriod.lastDays(90)];
    return Scaffold(
      appBar: AppBar(title: Text(widget.ownOnly ? 'تصدير عملياتي' : 'تصدير العمليات')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(widget.ownOnly
            ? 'ملف Excel يضم العمليات التي سجّلتها بحسابك فقط.'
            : 'ملف Excel يضم كل عمليات المحل مع اسم الحساب الذي سجّل كل عملية.'),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final p in presets)
            ChoiceChip(label: Text(p.label), selected: p == _period, onSelected: (_) => setState(() => _period = p)),
        ]),
        const SizedBox(height: 16),
        FilledButton.icon(
          key: const Key('export-transactions'),
          onPressed: () => _export(
            context,
            () => widget.api.exportMerchantTransactions(from: _period.from, to: _period.to),
          ),
          icon: const Icon(Icons.download_rounded),
          label: const Text('تنزيل ملف Excel'),
        ),
      ]),
    );
  }
}
