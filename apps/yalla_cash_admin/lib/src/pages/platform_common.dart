part of '../admin_app.dart';

// ---------------------------------------------------------------------------
// Shared building blocks for the platform-expansion pages (CRM, finance,
// campaigns, staff, audit, settlement requests, features). Every figure is
// shown exactly as the server stored it.
// ---------------------------------------------------------------------------

PlatformApi platformApiOf(BuildContext context) =>
    PlatformApi(AdminScope.of(context).repository);

String sypLabel(int value) => '${formatNumber(value)} ل.س';

String dateTimeLabel(DateTime? value) {
  if (value == null) return '—';
  final l = value.toLocal();
  final hh = l.hour.toString().padLeft(2, '0');
  final mm = l.minute.toString().padLeft(2, '0');
  return '${formatDate(l)} $hh:$mm';
}

String dateLabel(DateTime? value) => value == null ? '—' : formatDate(value.toLocal());

void showAdminMessage(BuildContext context, String message, {bool error = false}) =>
    showAdminSnack(context, message, error: error);

/// Runs a change and reports the outcome. Returns true on success.
Future<bool> runAdminAction(
  BuildContext context,
  Future<void> Function() action, {
  required String success,
  String failure = 'تعذرت العملية. حاول مرة أخرى.',
}) async {
  try {
    await action();
    if (context.mounted) showAdminMessage(context, success);
    return true;
  } on Object catch (error) {
    if (context.mounted) {
      showAdminMessage(context, platformErrorMessage(error, fallback: failure), error: true);
    }
    return false;
  }
}

/// Downloads an XLSX report and hands it to the browser.
Future<void> downloadAdminReport(BuildContext context, Future<DownloadedFile> Function() load) async {
  showAdminMessage(context, 'جارٍ تجهيز الملف...');
  try {
    final file = await load();
    final saved = await adminFileSaver(file.bytes, file.fileName, file.contentType);
    if (!context.mounted) return;
    showAdminMessage(
      context,
      saved ? 'تم تنزيل الملف ${file.fileName}' : 'التنزيل متاح من متصفح الويب فقط.',
      error: !saved,
    );
  } on Object catch (error) {
    if (context.mounted) {
      showAdminMessage(context, platformErrorMessage(error, fallback: 'تعذر تنزيل الملف.'), error: true);
    }
  }
}

/// Shown when the staff member's role does not include a page.
class AdminNoAccess extends StatelessWidget {
  const AdminNoAccess({this.title = 'لا تملك صلاحية لعرض هذه الصفحة', super.key});

  final String title;

  @override
  Widget build(BuildContext context) => AdminEmptyState(
        key: const Key('admin-no-access'),
        icon: Icons.lock_outline_rounded,
        title: title,
        message: 'اطلب من المدير العام إضافة الصلاحية إلى دورك إذا كنت تحتاج إليها.',
      );
}

/// Loads data once (and on [reload]) with loading, error, "needs the
/// server" and "no permission" states.
class PlatformLoader<T> extends StatefulWidget {
  const PlatformLoader({
    required this.load,
    required this.builder,
    this.skeletonRows = 6,
    this.reloadKey,
    this.api,
    super.key,
  });

  /// Defaults to the repository of the surrounding [AdminScope].
  final PlatformApi? api;
  final Future<T> Function(PlatformApi api) load;
  final Widget Function(BuildContext context, T data, Future<void> Function() reload) builder;
  final int skeletonRows;

  /// Changing it reloads (filters, page, period).
  final Object? reloadKey;

  @override
  State<PlatformLoader<T>> createState() => _PlatformLoaderState<T>();
}

class _PlatformLoaderState<T> extends State<PlatformLoader<T>> {
  T? _data;
  Object? _error;
  var _loading = true;
  var _generation = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_generation == 0) unawaited(_reload());
  }

  @override
  void didUpdateWidget(covariant PlatformLoader<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reloadKey != widget.reloadKey) unawaited(_reload());
  }

  Future<void> _reload() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.load(widget.api ?? platformApiOf(context));
      if (!mounted || generation != _generation) return;
      setState(() {
        _data = data;
        _loading = false;
      });
    } on Object catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    if (_error != null) {
      if (isPlatformUnavailable(_error!)) {
        return const AdminEmptyState(
          key: Key('platform-unavailable'),
          icon: Icons.cloud_off_outlined,
          title: 'هذه الصفحة تعمل مع خادم يلا كاش فقط',
          message: 'لا تتوفر بياناتها في وضع العرض التجريبي أو على خادم أقدم.',
        );
      }
      if (isForbidden(_error!)) return const AdminNoAccess();
      return AdminErrorState(
        message: platformErrorMessage(_error!, fallback: 'تعذر تحميل البيانات.'),
        onRetry: _reload,
      );
    }
    if (data == null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(AdminSpace.xl),
          child: AdminSkeleton(rows: widget.skeletonRows),
        ),
      );
    }
    return Stack(
      children: [
        widget.builder(context, data, _reload),
        if (_loading)
          const Positioned(top: 0, left: 0, right: 0, child: LinearProgressIndicator(minHeight: 2)),
      ],
    );
  }
}

/// Previous / next controls for server-paged lists.
class PagerBar extends StatelessWidget {
  const PagerBar({
    required this.page,
    required this.pageCount,
    required this.total,
    required this.onPage,
    super.key,
  });

  final int page;
  final int pageCount;
  final int total;
  final ValueChanged<int> onPage;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: AdminSpace.md),
        child: Row(
          children: [
            Expanded(
              child: Text('الإجمالي: ${formatNumber(total)} • صفحة $page من $pageCount',
                  style: context.text.bodySmall?.copyWith(color: context.palette.textSecondary)),
            ),
            IconButton(
              key: const Key('pager-prev'),
              tooltip: 'الصفحة السابقة',
              onPressed: page > 1 ? () => onPage(page - 1) : null,
              icon: const Icon(Icons.chevron_right_rounded),
            ),
            IconButton(
              key: const Key('pager-next'),
              tooltip: 'الصفحة التالية',
              onPressed: page < pageCount ? () => onPage(page + 1) : null,
              icon: const Icon(Icons.chevron_left_rounded),
            ),
          ],
        ),
      );
}

/// A reporting period: preset chips plus a custom range picker. [to] is
/// exclusive (the start of the day after the last day shown).
class ReportPeriod {
  const ReportPeriod(this.from, this.to, this.label);

  factory ReportPeriod.lastDays(int days, {DateTime? now}) {
    final today = _dayStart(now ?? DateTime.now());
    final to = today.add(const Duration(days: 1));
    return ReportPeriod(to.subtract(Duration(days: days)), to, 'آخر $days يوماً');
  }

  factory ReportPeriod.thisMonth({DateTime? now}) {
    final n = now ?? DateTime.now();
    return ReportPeriod(DateTime(n.year, n.month), _dayStart(n).add(const Duration(days: 1)), 'هذا الشهر');
  }

  final DateTime from;
  final DateTime to;
  final String label;

  int get days => to.difference(from).inDays;

  static DateTime _dayStart(DateTime d) => DateTime(d.year, d.month, d.day);

  @override
  bool operator ==(Object other) => other is ReportPeriod && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);
}

class PeriodSelector extends StatelessWidget {
  const PeriodSelector({required this.value, required this.onChanged, super.key});

  final ReportPeriod value;
  final ValueChanged<ReportPeriod> onChanged;

  @override
  Widget build(BuildContext context) {
    final presets = [
      ReportPeriod.lastDays(7),
      ReportPeriod.lastDays(30),
      ReportPeriod.thisMonth(),
      ReportPeriod.lastDays(90),
    ];
    final isPreset = presets.contains(value);
    return Wrap(
      spacing: AdminSpace.sm,
      runSpacing: AdminSpace.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final preset in presets)
          ChoiceChip(
            label: Text(preset.label),
            selected: preset == value,
            onSelected: (_) => onChanged(preset),
          ),
        ActionChip(
          key: const Key('period-custom'),
          avatar: const Icon(Icons.date_range_outlined, size: 18),
          label: Text(isPreset
              ? 'فترة مخصصة'
              : '${formatDate(value.from)} – ${formatDate(value.to.subtract(const Duration(days: 1)))}'),
          onPressed: () async {
            final now = DateTime.now();
            final picked = await showDateRangePicker(
              context: context,
              firstDate: DateTime(2024),
              lastDate: now,
              initialDateRange: DateTimeRange(
                start: value.from,
                end: value.to.subtract(const Duration(days: 1)).isAfter(now)
                    ? now
                    : value.to.subtract(const Duration(days: 1)),
              ),
              locale: const Locale('ar'),
            );
            if (picked == null) return;
            onChanged(ReportPeriod(
              DateTime(picked.start.year, picked.start.month, picked.start.day),
              DateTime(picked.end.year, picked.end.month, picked.end.day).add(const Duration(days: 1)),
              'فترة مخصصة',
            ));
          },
        ),
      ],
    );
  }
}

/// Asks for an optional reason before a sensitive change (kept in the
/// audit log). Returns null when cancelled.
Future<String?> askAdminReason(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  bool required = false,
  bool danger = false,
  String hint = 'السبب (يُحفظ في سجل التدقيق)',
}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _ReasonDialog(
        title: title,
        message: message,
        confirmLabel: confirmLabel,
        required: required,
        danger: danger,
        hint: hint,
      ),
    );

/// Owns its controller, so it is disposed only after the closing animation.
class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({
    required this.title,
    required this.message,
    required this.confirmLabel,
    required this.required,
    required this.danger,
    required this.hint,
  });

  final String title;
  final String message;
  final String confirmLabel;
  final bool required;
  final bool danger;
  final String hint;

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AdminThemed(
        child: Builder(
          builder: (context) => AlertDialog(
            key: const Key('admin-reason-dialog'),
            title: Text(widget.title),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(widget.message),
                    const SizedBox(height: AdminSpace.md),
                    TextField(
                      key: const Key('admin-reason-field'),
                      controller: _controller,
                      maxLength: 500,
                      maxLines: 2,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(labelText: widget.hint),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
              FilledButton(
                key: const Key('admin-reason-confirm'),
                style: widget.danger ? FilledButton.styleFrom(backgroundColor: context.palette.danger) : null,
                onPressed: widget.required && _controller.text.trim().isEmpty
                    ? null
                    : () => Navigator.pop(context, _controller.text.trim()),
                child: Text(widget.confirmLabel),
              ),
            ],
          ),
        ),
      );
}

/// Shows a one-time password once, with a copy button. It is never stored.
Future<void> showTemporaryPassword(BuildContext context, {required String title, required String password}) =>
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AdminThemed(
        child: AlertDialog(
          key: const Key('temporary-password-dialog'),
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('كلمة المرور المؤقتة تظهر مرة واحدة فقط. سلّمها لصاحب الحساب بطريقة آمنة.'),
              const SizedBox(height: AdminSpace.md),
              SelectableText(
                password,
                key: const Key('temporary-password'),
                textDirection: TextDirection.ltr,
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: 2),
              ),
            ],
          ),
          actions: [
            TextButton.icon(
              onPressed: () => Clipboard.setData(ClipboardData(text: password)),
              icon: const Icon(Icons.copy_rounded, size: 18),
              label: const Text('نسخ'),
            ),
            FilledButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('تم')),
          ],
        ),
      ),
    );
