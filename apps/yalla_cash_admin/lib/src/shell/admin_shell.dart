part of '../admin_app.dart';

// ---------------------------------------------------------------------------
// App root, routing and authentication gate.
// ---------------------------------------------------------------------------

class YallaCashAdminApp extends StatefulWidget {
  const YallaCashAdminApp({
    super.key,
    this.store,
    this.runtime,
    this.skipLogin = false,
    this.initialDarkMode = false,
    this.repository,
  });

  /// Tests only: serve the app from this repository.
  final YallaCashRepository? repository;
  final YallaCashStore? store;
  final YallaCashRuntime? runtime;
  final bool skipLogin;
  final bool initialDarkMode;

  @override
  State<YallaCashAdminApp> createState() => _YallaCashAdminAppState();
}

class _YallaCashAdminAppState extends State<YallaCashAdminApp> {
  late final YallaCashRuntime? runtime = widget.runtime ??
      (widget.store == null && widget.repository == null
          ? YallaCashRuntime.fromEnvironment()
          : null);
  late final YallaCashStore? store = widget.store ?? runtime?.demoStore;
  late final YallaCashRepository repository = widget.repository ??
      runtime?.repository ??
      InMemoryYallaCashRepository(store!);
  late final AdminAppCubit adminCubit = AdminAppCubit(repository);

  /// Signed in or not. Only flipped by the existing sign-in / sign-out flow;
  /// the router listens to it to show the login page or the dashboard.
  late final ValueNotifier<bool> _authenticated =
      ValueNotifier(widget.skipLogin);
  late var darkMode = widget.initialDarkMode;
  late final GoRouter _router = _buildRouter();

  @override
  void initState() {
    super.initState();
    if (widget.skipLogin) unawaited(adminCubit.refresh());
  }

  @override
  void dispose() {
    _router.dispose();
    _authenticated.dispose();
    adminCubit.close();
    if (widget.store == null &&
        widget.runtime == null &&
        widget.repository == null) {
      runtime?.dispose();
    }
    super.dispose();
  }

  GoRouter _buildRouter() => GoRouter(
        initialLocation: AdminSection.overview.path,
        refreshListenable: _authenticated,
        redirect: (context, state) {
          final signedIn = _authenticated.value;
          final atLogin = state.matchedLocation == '/login';
          if (!signedIn && !atLogin) {
            final from = state.uri.toString();
            return from == '/' || from == AdminSection.overview.path
                ? '/login'
                : '/login?from=${Uri.encodeComponent(from)}';
          }
          if (signedIn && atLogin) {
            final from = state.uri.queryParameters['from'];
            return from == null || !from.startsWith('/')
                ? AdminSection.overview.path
                : from;
          }
          if (state.uri.path == '/') return AdminSection.overview.path;
          return null;
        },
        errorPageBuilder: (context, state) => const NoTransitionPage(
          child: _AdminFrame(location: '', child: _NotFoundPage()),
        ),
        routes: [
          GoRoute(path: '/', redirect: (_, __) => AdminSection.overview.path),
          GoRoute(
            path: '/login',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: _LoginRoute()),
          ),
          ShellRoute(
            builder: (context, state, child) =>
                _AdminFrame(location: state.uri.path, child: child),
            routes: [
              for (final section in AdminSection.values)
                GoRoute(
                  path: section.path,
                  pageBuilder: (context, state) => NoTransitionPage(
                    key: state.pageKey,
                    child: _SectionRoute(section: section),
                  ),
                ),
              GoRoute(
                path: '/customers/:id',
                pageBuilder: (context, state) => _subPage(
                    state,
                    CustomerProfileRoute(
                        customerId: state.pathParameters['id']!,
                        tab: state.uri.queryParameters['tab'])),
              ),
              GoRoute(
                path: '/stores/:id',
                pageBuilder: (context, state) => _subPage(
                    state, StoreDetailRoute(storeId: state.pathParameters['id']!)),
              ),
              GoRoute(
                path: '/stores/:id/offers',
                pageBuilder: (context, state) => _subPage(state,
                    _StoreOffersRoute(storeId: state.pathParameters['id']!)),
              ),
              GoRoute(
                path: '/governorates/:id/cities',
                pageBuilder: (context, state) => _subPage(
                    state,
                    _CitiesRoute(
                        governorateId: state.pathParameters['id']!,
                        governorate: state.extra is Governorate
                            ? state.extra! as Governorate
                            : null)),
              ),
            ],
          ),
        ],
      );

  static Page<void> _subPage(GoRouterState state, Widget child) =>
      CustomTransitionPage<void>(
        key: state.pageKey,
        child: child,
        transitionDuration: const Duration(milliseconds: 160),
        reverseTransitionDuration: const Duration(milliseconds: 120),
        transitionsBuilder: (context, animation, secondary, child) =>
            FadeTransition(opacity: animation, child: child),
      );

  Future<void> _logout() async {
    await adminCubit.logout();
    if (mounted) _authenticated.value = false;
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
        debugShowCheckedModeBanner: false,
        title: 'لوحة تحكم يلا كاش',
        theme: buildAdminTheme(Brightness.light),
        darkTheme: buildAdminTheme(Brightness.dark),
        themeMode: darkMode ? ThemeMode.dark : ThemeMode.light,
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        routerConfig: _router,
        builder: (context, child) => StreamBuilder<AdminAppState>(
          stream: adminCubit.stream,
          initialData: adminCubit.state,
          builder: (context, snapshot) => AdminScope(
            cubit: adminCubit,
            state: snapshot.data ?? adminCubit.state,
            repository: repository,
            darkMode: darkMode,
            onDarkModeChanged: (value) => setState(() => darkMode = value),
            onLogout: _logout,
            onAuthenticated: () => _authenticated.value = true,
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: child ?? const SizedBox.shrink(),
            ),
          ),
        ),
      );
}

/// Everything a routed page needs, provided above the router's navigator.
class AdminScope extends InheritedWidget {
  const AdminScope({
    required this.cubit,
    required this.state,
    required this.repository,
    required this.darkMode,
    required this.onDarkModeChanged,
    required this.onLogout,
    required this.onAuthenticated,
    required super.child,
    super.key,
  });

  final AdminAppCubit cubit;
  final AdminAppState state;
  final YallaCashRepository repository;
  final bool darkMode;
  final ValueChanged<bool> onDarkModeChanged;
  final VoidCallback onLogout;
  final VoidCallback onAuthenticated;

  static AdminScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AdminScope>()!;

  static AdminScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AdminScope>();

  @override
  bool updateShouldNotify(AdminScope oldWidget) =>
      state != oldWidget.state || darkMode != oldWidget.darkMode;
}

// ---------------------------------------------------------------------------
// Navigation model: the sections, grouped, each with the permissions that
// open it.
// ---------------------------------------------------------------------------

enum AdminNavGroup {
  home(null),
  requests('الطلبات'),
  people('العملاء والمحلات'),
  content('المحتوى والتسويق'),
  finance('المالية'),
  system('الإدارة والنظام');

  const AdminNavGroup(this.label);
  final String? label;
}

typedef _P = AdminPermissions;

enum AdminSection {
  overview('نظرة عامة', Icons.space_dashboard_outlined, '/overview',
      AdminNavGroup.home, [_P.dashboardView]),
  cashRequests('طلبات الكاش', Icons.payments_outlined, '/requests/cash',
      AdminNavGroup.requests, [_P.requestsView]),
  productRedemptions('طلبات المنتجات', Icons.card_giftcard_outlined,
      '/requests/products', AdminNavGroup.requests, [_P.requestsView]),
  customers('المستخدمون', Icons.people_alt_outlined, '/customers',
      AdminNavGroup.people, [_P.customersView]),
  crm('شرائح العملاء', Icons.insights_outlined, '/crm', AdminNavGroup.people,
      [_P.customersView]),
  stores('المحلات', Icons.storefront_outlined, '/stores', AdminNavGroup.people,
      [_P.storesView]),
  merchantAccounts('حسابات المحلات', Icons.badge_outlined, '/merchant-accounts',
      AdminNavGroup.people, [_P.storesView]),
  governorates('المحافظات والمدن', Icons.map_outlined, '/governorates',
      AdminNavGroup.people, [_P.storesView, _P.storesManage]),
  banners('الإعلانات', Icons.campaign_outlined, '/banners',
      AdminNavGroup.content, [_P.contentManage]),
  homeAds('الشريط الثانوي والخريطة', Icons.view_carousel_outlined, '/home-ads',
      AdminNavGroup.content, [_P.contentManage]),
  proximityBanner('بانر تنبيهات القرب', Icons.notifications_active_outlined,
      '/proximity-banner', AdminNavGroup.content, [_P.contentManage]),
  products('المنتجات الرقمية', Icons.redeem_outlined, '/products',
      AdminNavGroup.content, [_P.contentManage, _P.requestsView]),
  notifications('الإشعارات', Icons.send_outlined, '/notifications',
      AdminNavGroup.content, [_P.notificationsView]),
  campaigns('حملات الإشعارات', Icons.forward_to_inbox_outlined, '/campaigns',
      AdminNavGroup.content, [_P.notificationsView, _P.notificationsSend]),
  settlements('التحاسب الشهري', Icons.account_balance_outlined, '/settlements',
      AdminNavGroup.finance, [_P.financeView]),
  financeReports('التقارير المالية', Icons.query_stats_outlined, '/finance',
      AdminNavGroup.finance, [_P.financeView]),
  financeReview('المطابقة والتنبيهات', Icons.fact_check_outlined,
      '/finance-review', AdminNavGroup.finance, [_P.financeView]),
  settlementRequests('طلبات التسوية', Icons.request_quote_outlined,
      '/settlement-requests', AdminNavGroup.finance, [_P.financeView]),
  settings('الإعدادات', Icons.tune_rounded, '/settings', AdminNavGroup.finance,
      [_P.settingsManage, _P.dashboardView]),
  staff('فريق الإدارة', Icons.admin_panel_settings_outlined, '/staff',
      AdminNavGroup.system, [_P.staffManage]),
  audit('سجل التدقيق', Icons.history_rounded, '/audit', AdminNavGroup.system,
      [_P.auditView]),
  features('الميزات والتحليلات', Icons.toggle_on_outlined, '/features',
      AdminNavGroup.system, [_P.dashboardView, _P.settingsManage]);

  const AdminSection(
      this.label, this.icon, this.path, this.group, this.permissions);
  final String label;
  final IconData icon;
  final String path;
  final AdminNavGroup group;

  /// Any one of these is enough to open the section. The server enforces
  /// the same rules; hiding only keeps the menu relevant to the role.
  final List<String> permissions;

  /// Before `/admin/me` answers nothing is hidden (the server still decides).
  bool allowedFor(AdminAppState state) {
    final access = state.access;
    if (access == null) return true;
    if (this == AdminSection.staff) return access.isSuperAdmin;
    return access.canAny(permissions);
  }

  static AdminSection? forLocation(String location) {
    AdminSection? best;
    for (final section in values) {
      if (location == section.path ||
          location.startsWith('${section.path}/')) {
        if (best == null || section.path.length > best.path.length) {
          best = section;
        }
      }
    }
    return best;
  }

  /// Pending work shown as a sidebar badge (real counts from loaded data).
  int badge(AdminAppState state) => switch (this) {
        AdminSection.cashRequests => state.cashRequests
            .where((r) => r.status == CashRequestStatus.pending)
            .length,
        AdminSection.productRedemptions => state.productRedemptions
            .where((r) => r.status == RedemptionStatus.pending)
            .length,
        AdminSection.customers => state.deletionRequests.length,
        _ => 0,
      };
}

// ---------------------------------------------------------------------------
// Routed pages
// ---------------------------------------------------------------------------

class _LoginRoute extends StatelessWidget {
  const _LoginRoute();

  @override
  Widget build(BuildContext context) {
    final scope = AdminScope.of(context);
    return AdminLoginScreen(
      cubit: scope.cubit,
      state: scope.state,
      onAuthenticated: scope.onAuthenticated,
    );
  }
}

class _SectionRoute extends StatelessWidget {
  const _SectionRoute({required this.section});

  final AdminSection section;

  @override
  Widget build(BuildContext context) {
    final scope = AdminScope.of(context);
    final state = scope.state;
    final cubit = scope.cubit;
    final repository = scope.repository;
    if (!section.allowedFor(state)) {
      return const AdminPage(children: [AdminNoAccess()]);
    }
    return switch (section) {
      AdminSection.overview => AdminOverview(state: state),
      AdminSection.crm => const CrmAdmin(),
      AdminSection.campaigns => const CampaignsAdmin(),
      AdminSection.financeReports => const FinanceReportsAdmin(),
      AdminSection.financeReview => const FinanceReviewAdmin(),
      AdminSection.settlementRequests => const SettlementRequestsAdmin(),
      AdminSection.staff => const StaffAdmin(),
      AdminSection.audit => const AuditLogAdmin(),
      AdminSection.features => const FeaturesAdmin(),
      AdminSection.cashRequests => CashRequestsAdmin(
          cubit: cubit,
          requests: state.cashRequests,
          customers: state.customers,
        ),
      AdminSection.productRedemptions => ProductRedemptionsAdmin(
          cubit: cubit,
          redemptions: state.productRedemptions,
        ),
      AdminSection.customers => CustomersAdmin(
          cubit: cubit,
          customers: state.customers,
          deletionRequests: state.deletionRequests,
          loading: state.status == LoadStatus.loading &&
              state.customers.isEmpty,
        ),
      AdminSection.stores => StoresAdmin(
          cubit: cubit,
          stores: state.stores,
          repository: repository,
        ),
      AdminSection.governorates => GovernoratesAdmin(repository: repository),
      AdminSection.banners => BannersAdmin(repository: repository),
      AdminSection.homeAds => _FramedSection(
          section: section,
          subtitle: 'الإعلانات الثانوية في الرئيسية وإعدادات خريطة المحلات',
          child: HomeAdsAdmin(repository: repository),
        ),
      AdminSection.proximityBanner => _FramedSection(
          section: section,
          subtitle: 'البانر الذي يدعو العملاء لتفعيل تنبيهات المتاجر القريبة',
          child: ProximityBannerAdmin(repository: repository),
        ),
      AdminSection.products => ProductsAdmin(
          cubit: cubit,
          products: state.products,
        ),
      AdminSection.merchantAccounts => MerchantAccountsAdmin(
          cubit: cubit,
          stores: state.stores,
          accounts: state.merchantAccounts,
        ),
      AdminSection.settlements => SettlementsAdmin(
          cubit: cubit,
          settlements: state.settlements,
        ),
      AdminSection.notifications => NotificationsAdmin(cubit: cubit),
      AdminSection.settings => SettingsAdmin(
          cubit: cubit,
          pointValueSyp: state.pointValueSyp,
          minCashWithdrawalSyp: state.minCashWithdrawalSyp,
          shareRewardPoints: state.shareRewardPoints,
        ),
    };
  }
}

/// Page header above a section that draws its own scrolling body.
class _FramedSection extends StatelessWidget {
  const _FramedSection(
      {required this.section, required this.subtitle, required this.child});

  final AdminSection section;
  final String subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final pad = context.isCompact ? AdminSpace.lg : AdminSpace.xxl;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(pad, pad, pad, 0),
          child: PageHeader(title: section.label, subtitle: subtitle),
        ),
        Expanded(child: child),
      ],
    );
  }
}

class _StoreOffersRoute extends StatelessWidget {
  const _StoreOffersRoute({required this.storeId});

  final String storeId;

  @override
  Widget build(BuildContext context) {
    final scope = AdminScope.of(context);
    final store = scope.state.stores.where((s) => s.id == storeId).firstOrNull;
    if (store == null) {
      return _MissingEntity(
        loading: scope.state.status == LoadStatus.loading ||
            scope.state.status == LoadStatus.initial,
        title: 'المحل غير موجود',
        backTo: AdminSection.stores.path,
        backLabel: AdminSection.stores.label,
      );
    }
    return StoreOffersAdminPage(
      cubit: scope.cubit,
      repository: scope.repository,
      store: store,
      embedded: true,
      backTo: '/stores/${store.id}',
    );
  }
}

class _CitiesRoute extends StatefulWidget {
  const _CitiesRoute({required this.governorateId, this.governorate});

  final String governorateId;
  final Governorate? governorate;

  @override
  State<_CitiesRoute> createState() => _CitiesRouteState();
}

class _CitiesRouteState extends State<_CitiesRoute> {
  late Future<Governorate?> _governorate = _load();

  Future<Governorate?> _load() async {
    if (widget.governorate != null) return widget.governorate;
    final all = await AdminScope.of(context).repository.listAdminGovernorates();
    return all.where((g) => g.id == widget.governorateId).firstOrNull;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Governorate?>(
        future: _governorate,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const AdminPage(children: [AdminSkeleton()]);
          }
          final governorate = snapshot.data;
          if (snapshot.hasError || governorate == null) {
            return AdminPage(children: [
              PageHeader(
                  title: 'المحافظة غير موجودة',
                  backTo: AdminSection.governorates.path,
                  backLabel: 'المحافظات'),
              SectionCard(
                child: AdminErrorState(
                  message: snapshot.hasError
                      ? 'تعذر تحميل المحافظة.'
                      : 'ربما حُذفت أو تغيّر الرابط.',
                  onRetry: () => setState(() => _governorate = _load()),
                ),
              ),
            ]);
          }
          return CitiesManagerDialog(
            repository: AdminScope.of(context).repository,
            governorate: governorate,
            embedded: true,
            backTo: AdminSection.governorates.path,
          );
        },
      );
}

/// Shown when a deep link names a customer or store that is not loaded.
class _MissingEntity extends StatelessWidget {
  const _MissingEntity({
    required this.loading,
    required this.title,
    required this.backTo,
    required this.backLabel,
  });

  final bool loading;
  final String title;
  final String backTo;
  final String backLabel;

  @override
  Widget build(BuildContext context) => AdminPage(children: [
        if (loading)
          const SectionCard(child: AdminSkeleton())
        else ...[
          PageHeader(title: title, backTo: backTo, backLabel: backLabel),
          SectionCard(
            child: AdminEmptyState(
              icon: Icons.link_off_rounded,
              title: title,
              message: 'ربما حُذف أو تغيّر الرابط.',
              action: FilledButton(
                onPressed: () => context.go(backTo),
                child: Text('الذهاب إلى $backLabel'),
              ),
            ),
          ),
        ],
      ]);
}

class _NotFoundPage extends StatelessWidget {
  const _NotFoundPage();

  @override
  Widget build(BuildContext context) => AdminPage(children: [
        SectionCard(
          child: AdminEmptyState(
            icon: Icons.travel_explore_rounded,
            title: 'الصفحة غير موجودة',
            message: 'تحقق من الرابط أو عد إلى نظرة عامة.',
            action: FilledButton(
              onPressed: () => context.go(AdminSection.overview.path),
              child: const Text('نظرة عامة'),
            ),
          ),
        ),
      ]);
}

// ---------------------------------------------------------------------------
// Frame: right-side sidebar (RTL start), top bar with breadcrumbs.
// ---------------------------------------------------------------------------

class _AdminFrame extends StatefulWidget {
  const _AdminFrame({required this.location, required this.child});

  final String location;
  final Widget child;

  @override
  State<_AdminFrame> createState() => _AdminFrameState();
}

class _AdminFrameState extends State<_AdminFrame> {
  /// Desktop: collapsed to icons. Tablet: expanded over the rail.
  var _collapsed = false;
  var _tabletExpanded = false;

  @override
  Widget build(BuildContext context) {
    final scope = AdminScope.maybeOf(context);
    final width = MediaQuery.sizeOf(context).width;
    final compact = width < AdminBreakpoints.compact;
    final desktop = width >= AdminBreakpoints.expanded;
    final expanded = desktop ? !_collapsed : _tabletExpanded;
    final state = scope?.state;

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TopBar(location: widget.location, showMenu: compact),
        if (state != null && state.status == LoadStatus.loading)
          const LinearProgressIndicator(minHeight: 2)
        else
          const SizedBox(height: 2),
        if (state != null &&
            state.status == LoadStatus.failure &&
            state.failure != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: AdminBanner(
              key: const Key('admin-load-error'),
              tone: AdminTone.danger,
              message: 'تعذر تحديث البيانات: ${state.failure!.message}',
              action: TextButton(
                onPressed: () => scope!.cubit.refresh(),
                child: const Text('إعادة المحاولة'),
              ),
            ),
          ),
        Expanded(child: widget.child),
      ],
    );

    return Scaffold(
      drawer: compact
          ? Drawer(
              child: _Sidebar(
                location: widget.location,
                expanded: true,
                onNavigate: () => Navigator.of(context).maybePop(),
              ),
            )
          : null,
      body: compact
          ? content
          : Row(
              children: [
                _Sidebar(
                  location: widget.location,
                  expanded: expanded,
                  onToggle: () => setState(() {
                    if (desktop) {
                      _collapsed = !_collapsed;
                    } else {
                      _tabletExpanded = !_tabletExpanded;
                    }
                  }),
                  onNavigate: desktop
                      ? null
                      : () => setState(() => _tabletExpanded = false),
                ),
                Expanded(child: content),
              ],
            ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.location,
    required this.expanded,
    this.onToggle,
    this.onNavigate,
  });

  final String location;
  final bool expanded;
  final VoidCallback? onToggle;
  final VoidCallback? onNavigate;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = AdminScope.maybeOf(context)?.state;
    final current = AdminSection.forLocation(location);
    final items = <Widget>[];
    AdminNavGroup? group;
    for (final section in AdminSection.values) {
      if (state != null && !section.allowedFor(state)) continue;
      if (section.group != group) {
        group = section.group;
        if (group.label != null) {
          items.add(expanded
              ? Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(14, 18, 14, 6),
                  child: Text(group.label!,
                      style: TextStyle(
                          color: p.sidebarMuted,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: .2)),
                )
              : Padding(
                  padding: const EdgeInsets.symmetric(
                      vertical: 10, horizontal: 18),
                  child: Divider(
                      height: 1, color: p.sidebarMuted.withValues(alpha: .25)),
                ));
        }
      }
      items.add(_NavItem(
        section: section,
        selected: section == current,
        expanded: expanded,
        badge: state == null ? 0 : section.badge(state),
        onTap: () {
          onNavigate?.call();
          context.go(section.path);
        },
      ));
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      width: expanded ? 264 : 76,
      color: p.sidebar,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 64,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: expanded ? 18 : 0),
                child: Row(
                  mainAxisAlignment: expanded
                      ? MainAxisAlignment.start
                      : MainAxisAlignment.center,
                  children: [
                    const YallaCashLogo(height: 34, markOnly: true),
                    if (expanded) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('يلا كاش',
                                maxLines: 1,
                                style: TextStyle(
                                    color: p.sidebarText,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    height: 1.2)),
                            Text('لوحة الإدارة',
                                maxLines: 1,
                                style: TextStyle(
                                    color: p.sidebarMuted,
                                    fontSize: 11.5,
                                    height: 1.3)),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: p.sidebarMuted.withValues(alpha: .18)),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                children: items,
              ),
            ),
            if (onToggle != null) ...[
              Divider(height: 1, color: p.sidebarMuted.withValues(alpha: .18)),
              Padding(
                padding: const EdgeInsets.all(10),
                child: Tooltip(
                  message: expanded ? 'طي القائمة' : 'توسيع القائمة',
                  child: InkWell(
                    key: const Key('sidebar-toggle'),
                    borderRadius: BorderRadius.circular(AdminRadius.md),
                    onTap: onToggle,
                    child: SizedBox(
                      height: 40,
                      child: Row(
                        mainAxisAlignment: expanded
                            ? MainAxisAlignment.start
                            : MainAxisAlignment.center,
                        children: [
                          if (expanded) const SizedBox(width: 12),
                          Icon(
                            // RTL: collapsing moves the edge to the right.
                            expanded
                                ? Icons.keyboard_double_arrow_right_rounded
                                : Icons.keyboard_double_arrow_left_rounded,
                            color: p.sidebarMuted,
                            size: 20,
                          ),
                          if (expanded) ...[
                            const SizedBox(width: 12),
                            Text('طي القائمة',
                                style: TextStyle(
                                    color: p.sidebarMuted, fontSize: 13)),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.section,
    required this.selected,
    required this.expanded,
    required this.badge,
    required this.onTap,
  });

  final AdminSection section;
  final bool selected;
  final bool expanded;
  final int badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = selected ? Colors.white : p.sidebarText.withValues(alpha: .82);
    final icon = Icon(section.icon,
        size: 20, color: selected ? YallaColors.primary : p.sidebarMuted);
    final tile = Material(
      color: selected ? p.sidebarActive : Colors.transparent,
      borderRadius: BorderRadius.circular(AdminRadius.md),
      child: InkWell(
        key: Key('nav-${section.name}'),
        borderRadius: BorderRadius.circular(AdminRadius.md),
        hoverColor: p.sidebarActive.withValues(alpha: .6),
        onTap: onTap,
        child: SizedBox(
          height: 40,
          child: Stack(
            children: [
              if (selected)
                PositionedDirectional(
                  start: 0,
                  top: 9,
                  bottom: 9,
                  child: Container(
                    width: 3,
                    decoration: BoxDecoration(
                      color: YallaColors.primary,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              if (expanded)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 14, end: 10),
                  child: Row(children: [
                    icon,
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(section.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: fg,
                              fontSize: 13.5,
                              fontWeight:
                                  selected ? FontWeight.w700 : FontWeight.w400)),
                    ),
                    if (badge > 0) CountBadge(badge),
                  ]),
                )
              else
                Center(
                  child: Badge(
                    isLabelVisible: badge > 0,
                    backgroundColor: YallaColors.gold,
                    textColor: const Color(0xFF2A1C02),
                    label: Text(badge > 99 ? '99+' : '$badge'),
                    child: icon,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: expanded
          ? tile
          : Tooltip(message: section.label, child: tile),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.location, required this.showMenu});

  final String location;
  final bool showMenu;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final scope = AdminScope.maybeOf(context);
    return Container(
      height: 60,
      padding: const EdgeInsetsDirectional.only(start: 12, end: 12),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(bottom: BorderSide(color: p.border)),
      ),
      child: Row(
        children: [
          if (showMenu)
            IconButton(
              key: const Key('open-menu'),
              tooltip: 'القائمة',
              onPressed: () => Scaffold.of(context).openDrawer(),
              icon: const Icon(Icons.menu_rounded),
            ),
          if (!showMenu) const SizedBox(width: 12),
          Expanded(child: _Breadcrumbs(location: location)),
          if (scope != null) ...[
            IconButton(
              key: const Key('admin-refresh'),
              tooltip: 'تحديث البيانات',
              onPressed: scope.state.status == LoadStatus.loading
                  ? null
                  : () => scope.cubit.refresh(),
              icon: const Icon(Icons.refresh_rounded),
            ),
            IconButton(
              key: const Key('admin-theme-toggle'),
              tooltip: scope.darkMode ? 'الوضع الفاتح' : 'الوضع الداكن',
              onPressed: () => scope.onDarkModeChanged(!scope.darkMode),
              icon: Icon(scope.darkMode
                  ? Icons.light_mode_outlined
                  : Icons.dark_mode_outlined),
            ),
            const SizedBox(width: 4),
            PopupMenuButton<String>(
              key: const Key('admin-account-menu'),
              tooltip: 'الحساب',
              position: PopupMenuPosition.under,
              onSelected: (value) {
                if (value == 'logout') scope.onLogout();
              },
              itemBuilder: (context) => [
                PopupMenuItem<String>(
                  enabled: false,
                  child: Text('مدير المنصة', style: context.text.labelMedium),
                ),
                const PopupMenuDivider(),
                const PopupMenuItem<String>(
                  value: 'logout',
                  child: Row(children: [
                    Icon(Icons.logout_rounded, size: 18),
                    SizedBox(width: 10),
                    Text('تسجيل الخروج'),
                  ]),
                ),
              ],
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircleAvatar(
                      radius: 16,
                      backgroundColor: p.infoSoft,
                      child: Icon(Icons.admin_panel_settings_outlined,
                          size: 18, color: p.info),
                    ),
                    if (!showMenu) ...[
                      const SizedBox(width: 8),
                      Text('المدير', style: context.text.labelLarge),
                      Icon(Icons.expand_more_rounded,
                          size: 18, color: p.textMuted),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Breadcrumbs derived from the URL. Entity names come from loaded data.
class _Breadcrumbs extends StatelessWidget {
  const _Breadcrumbs({required this.location});

  final String location;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final crumbs = adminBreadcrumbs(location, AdminScope.maybeOf(context)?.state);
    final children = <Widget>[];
    for (var i = 0; i < crumbs.length; i++) {
      final crumb = crumbs[i];
      final last = i == crumbs.length - 1;
      if (i > 0) {
        children.add(Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Icon(Icons.chevron_left_rounded, size: 16, color: p.textMuted),
        ));
      }
      final text = Text(
        crumb.label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: last
            ? context.text.labelLarge
            : context.text.bodyMedium?.copyWith(color: p.textSecondary),
      );
      children.add(Flexible(
        flex: last ? 3 : 2,
        child: last || crumb.location == null
            ? text
            : InkWell(
                borderRadius: BorderRadius.circular(4),
                onTap: () => context.go(crumb.location!),
                child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
                    child: text),
              ),
      ));
    }
    return Semantics(
      label: 'مسار التنقل',
      child: Row(key: const Key('breadcrumbs'), children: children),
    );
  }
}

typedef AdminCrumb = ({String label, String? location});

/// Breadcrumb trail for [location]: section › entity › sub-page.
List<AdminCrumb> adminBreadcrumbs(String location, AdminAppState? state) {
  final crumbs = <AdminCrumb>[];
  final section = AdminSection.forLocation(location);
  if (section == null) return [(label: 'لوحة التحكم', location: null)];
  if (section != AdminSection.overview) {
    if (section.group.label != null) {
      crumbs.add((label: section.group.label!, location: null));
    }
  }
  crumbs.add((label: section.label, location: section.path));
  final rest = location.substring(section.path.length);
  final segments = rest.split('/').where((s) => s.isNotEmpty).toList();
  if (segments.isEmpty) return crumbs;
  final id = Uri.decodeComponent(segments.first);
  switch (section) {
    case AdminSection.customers:
      final name =
          state?.customers.where((c) => c.id == id).firstOrNull?.name;
      crumbs.add((label: name ?? 'ملف الزبون', location: null));
    case AdminSection.stores:
      final name = state?.stores.where((s) => s.id == id).firstOrNull?.name;
      crumbs.add((
        label: name ?? 'المحل',
        location: segments.length > 1 ? '/stores/$id' : null
      ));
      if (segments.length > 1 && segments[1] == 'offers') {
        crumbs.add((label: 'العروض', location: null));
      }
    case AdminSection.governorates:
      crumbs.add((label: 'المدن', location: null));
    default:
      break;
  }
  return crumbs;
}
