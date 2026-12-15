part of '../admin_app.dart';

// ---------------------------------------------------------------------------
// Feature flags (all off by default), customer-app usage analytics and store
// ratings. Analytics hold no typed text, passwords, codes or locations.
// ---------------------------------------------------------------------------

String _screenLabel(String screen) => switch (screen) {
      'home' => 'الرئيسية',
      'stores' => 'المتاجر',
      'store' => 'صفحة متجر',
      'offers' => 'العروض',
      'wallet' => 'المحفظة',
      'rewards' => 'المكافآت',
      'notifications' => 'الإشعارات',
      'profile' => 'الحساب',
      'map' => 'الخريطة',
      'assistant' => 'المساعد',
      _ => screen,
    };

class FeaturesAdmin extends StatefulWidget {
  const FeaturesAdmin({super.key});

  @override
  State<FeaturesAdmin> createState() => _FeaturesAdminState();
}

class _FeaturesAdminState extends State<FeaturesAdmin> {
  ReportPeriod _period = ReportPeriod.lastDays(30);
  var _flagsVersion = 0;

  @override
  Widget build(BuildContext context) {
    final access = AdminScope.of(context).state.access;
    final canManage = access?.can(AdminPermissions.settingsManage) ?? true;
    final canDashboard = access?.can(AdminPermissions.dashboardView) ?? true;
    final canStores = access?.can(AdminPermissions.storesView) ?? true;
    return AdminPage(spacing: AdminSpace.lg, children: [
      const PageHeader(
        title: 'الميزات والتحليلات',
        subtitle: 'تشغيل الميزات الجديدة تدريجياً ومتابعة استخدام تطبيق العميل',
      ),
      if (canDashboard || canManage)
        PlatformLoader<FeatureFlags>(
          key: const Key('feature-flags'),
          reloadKey: _flagsVersion,
          load: (api) => api.adminFeatures(),
          builder: (context, flags, _) => SectionCard(
            title: 'الميزات',
            subtitle: 'كل ميزة متوقفة حتى تُفعَّل هنا. الإصدارات القديمة من التطبيقات تتجاهلها.',
            child: Column(children: [
              for (final e in flags.toJson().entries)
                SwitchListTile(
                  key: Key('flag-${e.key}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(FeatureFlags.labels[e.key] ?? e.key),
                  subtitle: Text(e.value ? 'مفعّلة' : 'متوقفة'),
                  value: e.value,
                  onChanged: !canManage
                      ? null
                      : (on) async {
                          final reason = await askAdminReason(
                            context,
                            title: on ? 'تفعيل الميزة' : 'إيقاف الميزة',
                            message: '${FeatureFlags.labels[e.key] ?? e.key}: '
                                '${on ? 'ستظهر للمستخدمين فور تحديث تطبيقاتهم للإعدادات.' : 'ستختفي من التطبيقات دون حذف أي بيانات.'}',
                            confirmLabel: on ? 'تفعيل' : 'إيقاف',
                          );
                          if (reason == null || !context.mounted) return;
                          final ok = await runAdminAction(
                            context,
                            () => platformApiOf(context).setFeatures({e.key: on}, reason: reason),
                            success: on ? 'تم تفعيل الميزة.' : 'تم إيقاف الميزة.',
                          );
                          if (ok && mounted) setState(() => _flagsVersion++);
                        },
                ),
            ]),
          ),
        ),
      if (canDashboard) ...[
        Text('تحليلات الاستخدام', style: context.text.titleMedium),
        PeriodSelector(value: _period, onChanged: (p) => setState(() => _period = p)),
        PlatformLoader<AnalyticsSummary>(
          key: const Key('analytics-summary'),
          reloadKey: _period,
          load: (api) => api.analyticsSummary(from: _period.from, to: _period.to),
          builder: (context, a, _) => _AnalyticsView(summary: a),
        ),
      ],
      if (canStores)
        PlatformLoader<List<StoreRatingRow>>(
          key: const Key('store-ratings'),
          load: (api) => api.adminRatings(),
          builder: (context, rows, _) => AdminDataTable<StoreRatingRow>(
            title: 'تقييمات المحلات',
            subtitle: 'تقييم واحد لكل عميل اشترى من المحل',
            rows: rows,
            searchText: (r) => r.storeName,
            pageSize: 10,
            emptyTitle: 'لا توجد تقييمات بعد',
            emptyIcon: Icons.star_outline_rounded,
            onRowTap: (r) => openAdminLocation(context, '/stores/${r.storeId}'),
            columns: [
              AdminColumn(label: 'المحل', flex: 3, cell: (c, r) => CellText(r.storeName, bold: true)),
              AdminColumn(
                label: 'المتوسط',
                numeric: true,
                sortValue: (r) => r.average,
                cell: (c, r) => CellText('${r.average.toStringAsFixed(1)} / 5'),
              ),
              AdminColumn(
                  label: 'عدد التقييمات',
                  numeric: true,
                  sortValue: (r) => r.count,
                  cell: (c, r) => CellText(formatNumber(r.count))),
            ],
          ),
        ),
    ]);
  }
}

class _AnalyticsView extends StatelessWidget {
  const _AnalyticsView({required this.summary});

  final AnalyticsSummary summary;

  @override
  Widget build(BuildContext context) {
    final a = summary;
    final daily = [for (final d in a.daily) (label: _shortDay(d.date), value: d.activeCustomers)];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (a.appOpens == 0)
          const Padding(
            padding: EdgeInsets.only(bottom: AdminSpace.md),
            child: AdminBanner(
              icon: Icons.info_outline_rounded,
              message: 'لا توجد أحداث في هذه الفترة. تُجمع التحليلات فقط بعد تفعيل ميزة "تحليلات الاستخدام" '
                  'ومن إصدارات التطبيق التي تدعمها.',
            ),
          ),
        StatGrid(maxColumns: 3, children: [
          StatCard(
            label: 'عملاء نشطون',
            value: formatNumber(a.activeCustomers),
            icon: Icons.person_pin_outlined,
            caption: a.activeCustomersExact ? null : 'حد أدنى: الفترة تشمل أياماً مؤرشفة (أقدم من 90 يوماً)',
          ),
          StatCard(label: 'مرات فتح التطبيق', value: formatNumber(a.appOpens), icon: Icons.open_in_new_rounded),
          StatCard(
            label: 'فتح الإشعارات',
            value: formatNumber(a.notificationOpens),
            icon: Icons.notifications_none_rounded,
            caption: 'منفصل عن فتح التطبيق',
          ),
          StatCard(label: 'مشاهدات الصفحات', value: formatNumber(a.screenViews), icon: Icons.visibility_outlined, tone: AdminTone.neutral),
          StatCard(label: 'مشاهدات المحلات', value: formatNumber(a.storeViews), icon: Icons.storefront_outlined, tone: AdminTone.neutral),
          StatCard(label: 'مشاهدات العروض', value: formatNumber(a.offerViews), icon: Icons.local_offer_outlined, tone: AdminTone.neutral),
        ]),
        const SizedBox(height: AdminSpace.lg),
        ChartCard(
          title: 'العملاء النشطون يومياً',
          valueLabel: 'عملاء',
          points: daily,
          emptyMessage: 'لا توجد أحداث في هذه الفترة.',
          chart: AdminColumnChart(points: daily),
        ),
        const SizedBox(height: AdminSpace.lg),
        LayoutBuilder(builder: (context, constraints) {
          final cards = [
            _TopList(title: 'أكثر الصفحات زيارة', rows: [
              for (final r in a.topScreens) (label: _screenLabel(r.label), value: r.count),
            ]),
            _TopList(title: 'أكثر المحلات مشاهدة', rows: [
              for (final r in a.topStores) (label: r.label.isEmpty ? '—' : r.label, value: r.count),
            ]),
            _TopList(title: 'أكثر العروض مشاهدة', rows: [
              for (final r in a.topOffers) (label: r.label.isEmpty ? '—' : r.label, value: r.count),
            ]),
          ];
          if (constraints.maxWidth < 900) {
            return Column(children: [
              for (final c in cards) Padding(padding: const EdgeInsets.only(bottom: AdminSpace.lg), child: c),
            ]);
          }
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final (i, c) in cards.indexed) ...[
              if (i > 0) const SizedBox(width: AdminSpace.lg),
              Expanded(child: c),
            ],
          ]);
        }),
      ],
    );
  }
}

class _TopList extends StatelessWidget {
  const _TopList({required this.title, required this.rows});

  final String title;
  final List<ChartPoint> rows;

  @override
  Widget build(BuildContext context) => SectionCard(
        title: title,
        child: rows.isEmpty
            ? const AdminEmptyState(title: 'لا توجد بيانات', compact: true)
            : AdminRankedBars(points: rows),
      );
}
