part of '../../customer_app.dart';

class CustomerShell extends StatefulWidget {
  const CustomerShell({
    required this.cubit,
    required this.state,
    required this.repository,
    required this.darkMode,
    required this.onDarkModeChanged,
    this.cityName,
    this.assistantHintStore = const SecureAssistantHintStore(),
    this.proximity,
    super.key,
  });

  final CustomerAppCubit cubit;
  final CustomerAppState state;
  final YallaCashRepository repository;
  final bool darkMode;
  final ValueChanged<bool> onDarkModeChanged;

  /// The saved city's name, shown next to the governorate in the drawer.
  final String? cityName;

  /// Remembers that the assistant button's first-use label was seen.
  final AssistantHintStore assistantHintStore;

  /// Nearby-store notifications; owned by the app, which also follows the
  /// account with it.
  final ProximityController? proximity;

  @override
  State<CustomerShell> createState() => _CustomerShellState();
}

class _CustomerShellState extends State<CustomerShell> {
  var selectedIndex = 0;

  /// The tabs a system back returns to, latest last. Home is the root: it
  /// empties the list, and no tab is in it twice.
  final _tabHistory = <int>[];

  /// One memo per tab: a tab's page widget is rebuilt only when the state
  /// it actually reads changes. An unrelated update (e.g. the notification
  /// count, a QR token, another tab's data) reuses the same widget instance,
  /// so Flutter skips that whole subtree.
  final _homeMemo = _PageMemo();
  final _qrMemo = _PageMemo();
  final _walletMemo = _PageMemo();
  final _rewardsMemo = _PageMemo();

  late final _assistantButton =
      AssistantButtonController(widget.assistantHintStore);

  /// One assistant conversation per signed-in customer, shared by the drawer
  /// and the floating button. In memory only; dropped on logout (the shell
  /// goes away) and when the account changes.
  late AssistantCubit _assistant = AssistantCubit(widget.repository);

  /// Secondary Home advertisements; independent of the main banners.
  late HomeAdsCubit _homeAds = HomeAdsCubit(widget.repository);

  void _loadHomeAds() =>
      unawaited(_homeAds.load(widget.state.customer?.governorateId));

  @override
  void initState() {
    super.initState();
    _loadHomeAds();
    unawaited(_assistantButton.loadHint());
    // Pages can be opened only after the first frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.proximity?.handleTaps(_openNearby);
    });
  }

  @override
  void didUpdateWidget(CustomerShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state.customer?.id != widget.state.customer?.id ||
        oldWidget.repository != widget.repository) {
      unawaited(_assistant.close());
      _assistant = AssistantCubit(widget.repository);
      unawaited(_homeAds.close());
      _homeAds = HomeAdsCubit(widget.repository);
      _loadHomeAds();
    } else if (!identical(oldWidget.state.banners, widget.state.banners) ||
        oldWidget.state.customer?.governorateId !=
            widget.state.customer?.governorateId) {
      // Every successful refresh brings a new banner list, so the
      // advertisements are refreshed with the rest of Home.
      _loadHomeAds();
    }
  }

  @override
  void dispose() {
    widget.proximity?.handleTaps(null);
    unawaited(_assistant.close());
    unawaited(_homeAds.close());
    _assistantButton.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final customer = state.customer!;
    final pages = [
      _homeMemo.of(
        [
          widget.cubit,
          customer,
          state.points,
          state.stores,
          state.banners,
          _homeAds,
        ],
        () => CustomerHomePage(
          cubit: widget.cubit,
          state: state,
          customer: customer,
          // Quick actions switch tabs exactly like the bottom navigation.
          onNavigate: _selectTab,
          homeAds: _homeAds,
          onOpenAd: _openAd,
          proximity: widget.proximity,
          onOpenProximity: _openProximitySettings,
        ),
      ),
      _qrMemo.of(
        [widget.cubit, customer, state.qrToken, state.failure],
        () => CustomerQrPage(
            cubit: widget.cubit, state: state, customer: customer),
      ),
      // Wallet and store fade in on their first visit only (never on return).
      _walletMemo.of(
        [
          widget.cubit,
          selectedIndex == 2,
          customer,
          state.transactions,
          state.productRedemptions,
          state.cashRequests,
          state.points,
          state.status,
        ],
        () => YcRevealOnFirstShow(
          active: selectedIndex == 2,
          child: CustomerWalletPage(
            transactions: state.transactions,
            customer: customer,
            productRedemptions: state.productRedemptions,
            cashRequests: state.cashRequests,
            // Wallet data arrives in one batch with the points summary.
            loading: state.points == null && state.status != LoadStatus.failure,
            failed: state.points == null && state.status == LoadStatus.failure,
            onRetry: widget.cubit.refresh,
            points: state.points,
          ),
        ),
      ),
      _rewardsMemo.of(
        [
          widget.cubit,
          selectedIndex == 3,
          customer,
          state.points,
          state.status,
          state.products,
          state.productRedemptions,
          state.cashRequests,
        ],
        () => YcRevealOnFirstShow(
          active: selectedIndex == 3,
          child: CustomerRewardsPage(cubit: widget.cubit, state: state),
        ),
      ),
    ];

    return BackStep(
        enabled: _tabHistory.isNotEmpty,
        onBack: () => _showTab(_tabHistory.removeLast()),
        child: Scaffold(
          appBar: CustomerAppBar(
            firstName: customer.name.split(' ').first,
            // The greeting row belongs to the Home tab only.
            showGreeting: selectedIndex == 0,
            unreadNotifications: widget.state.unreadNotificationCount,
            onOpenNotifications: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => CustomerNotificationsPage(cubit: widget.cubit),
              ),
            ),
          ),
          drawer: ListenableBuilder(
            listenable: Listenable.merge([widget.proximity]),
            builder: (context, _) => CustomerDrawer(
              governorateName: widget.cityName == null
                  ? customer.governorate
                  : '${customer.governorate} · ${widget.cityName}',
              darkMode: widget.darkMode,
              onDarkModeChanged: widget.onDarkModeChanged,
              onChangeGovernorate: _changeGovernorate,
              onContact: _contactUsOnWhatsApp,
              onPrivacyPolicy: _openPrivacyPolicy,
              onMembership: () {
                Navigator.pop(context);
                _openMembership();
              },
              onAssistant: () {
                Navigator.pop(context);
                _openAssistant();
              },
              onProximity: widget.proximity?.hasSettings == true
                  ? () {
                      Navigator.pop(context);
                      _openProximitySettings();
                    }
                  : null,
              proximitySummary: widget.proximity?.summary,
              onRate: _rateAppOnGooglePlay,
              onInvite: () {
                Navigator.pop(context);
                _showShareSheet(context);
              },
              // Hidden with an older server, which keeps no contact number.
              onContactPhone:
                  customer.contactPhone != null || customer.needsContactPhone
                      ? () {
                          Navigator.pop(context);
                          _openContactPhone();
                        }
                      : null,
              onDeleteAccount: () {
                Navigator.pop(context);
                _openAccountDeletion();
              },
              onLogout: widget.cubit.logout,
            ),
          ),
          body: SafeArea(
            // Pull-to-refresh re-syncs every section (profile, points, stores,
            // transactions, products, cash requests AND banners) from the server.
            child: RefreshIndicator(
              onRefresh: () => widget.cubit.refresh(),
              child: NotificationListener<UserScrollNotification>(
                onNotification: _assistantButton.onScroll,
                child: IndexedStack(index: selectedIndex, children: pages),
              ),
            ),
          ),
          // Home only. The end slot is the left side in RTL, above the bottom
          // navigation and the safe area.
          floatingActionButton: selectedIndex == 0
              ? AssistantFloatingButton(
                  controller: _assistantButton,
                  onPressed: _openAssistant,
                )
              : null,
          bottomNavigationBar: CustomerNavBar(
            selectedIndex: selectedIndex,
            onSelected: _selectTab,
          ),
        ));
  }

  /// Shows tab [index]; shared by the bottom navigation and Home's quick
  /// actions, so both behave identically. The pages themselves rebuild only
  /// when their own memo dependencies change.
  void _selectTab(int index) {
    if (index == 0) {
      _tabHistory.clear();
    } else if (index != selectedIndex) {
      _tabHistory
        ..remove(index)
        ..add(selectedIndex);
    }
    _showTab(index);
  }

  void _showTab(int index) {
    final changed = index != selectedIndex;
    setState(() => selectedIndex = index);
    if (changed) {
      CustomerEngagementScope.read(context)?.screenViewed(
          const ['home', 'qr', 'wallet', 'rewards'].elementAtOrNull(index) ??
              'tab_$index');
    }
    _assistantButton.show();
    // Re-sync authoritative data when switching sections so Home /
    // Wallet / Rewards never remain stale after admin-side changes.
    if (changed) unawaited(widget.cubit.refresh());
  }

  void _openMembership() {
    if (!mounted) return; // opened from the chat after the session ended
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => CustomerMembershipPage(repository: widget.repository),
    )));
  }

  void _openContactPhone() {
    final messenger = ScaffoldMessenger.of(context);
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (pageContext) => ContactPhonePage(
        cubit: widget.cubit,
        onSaved: () {
          Navigator.of(pageContext).pop();
          messenger.showSnackBar(
            const SnackBar(content: Text('تم حفظ رقم الواتساب.')),
          );
        },
      ),
    )));
  }

  void _openAccountDeletion() {
    final customer = widget.state.customer;
    if (customer == null) return;
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => AccountDeletionPage(
        repository: widget.repository,
        pointsBalance: customer.pointsBalance,
      ),
    )));
  }

  void _openAssistant() {
    _assistantButton.dismissHint();
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => CustomerAssistantPage(
        cubit: _assistant,
        onContactSupport: _contactUsOnWhatsApp,
        onOpenMembership: _openMembership,
        storeAction: _storeAction,
      ),
    )));
  }

  /// Opens a store the app has loaded; null when it is not in the list (e.g.
  /// a store in another city of the governorate).
  VoidCallback? _storeAction(String storeId) {
    if (!mounted) return null;
    final store = widget.state.stores
        .where((s) => s.id == storeId && s.isActive)
        .firstOrNull;
    if (store == null) return null;
    return () {
      if (!mounted) return;
      unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => StoreDetailsPage(store: store, cubit: widget.cubit),
      )));
    };
  }

  /// Opens exactly what the admin chose for the advertisement.
  void _openAd(HomeAd ad) {
    switch (ad.destination) {
      case HomeAdDestination.storesMap:
        _openStoresMap();
      case HomeAdDestination.store || HomeAdDestination.offer:
        // An offer is shown on its store's page, with the store's offers.
        if (ad.store case final store?) _openMapStore(context, store);
      case HomeAdDestination.none:
        break;
    }
  }

  /// [announced]: the stores of a tapped notification. They come first, in
  /// the list of their own city, which may not be the customer's.
  void _openStoresMap([List<MapStore> announced = const []]) {
    final customer = widget.state.customer;
    final place = announced.firstOrNull;
    final oneCity = announced.every((s) => s.cityId == place?.cityId);
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => StoresMapPage(
        repository: widget.repository,
        initialGovernorateId: place?.governorateId ?? customer?.governorateId,
        initialCityId: place == null
            ? customer?.cityId
            : oneCity
                ? place.cityId
                : null,
        firstStoreIds: [for (final store in announced) store.id],
        onOpenStore: _openMapStore,
      ),
    )));
  }

  void _openProximitySettings() {
    final proximity = widget.proximity;
    if (!mounted || proximity == null) return;
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ProximitySettingsPage(controller: proximity),
    )));
  }

  /// A tapped nearby-store notification: its store, which may be outside the
  /// customer's own city, or the nearby stores when it named several.
  Future<void> _openNearby(List<String> storeIds) async {
    var stores = const <MapStore>[];
    try {
      final all = await widget.repository.listMapStores();
      stores = [...all.where((s) => storeIds.contains(s.id))];
    } on Object catch (error) {
      debugPrint('PROXIMITY: stores not loaded ($error)');
    }
    if (!mounted) return;
    if (stores.length == 1) return _openMapStore(context, stores.single);
    if (stores.isEmpty && storeIds.length == 1) {
      final open = _storeAction(storeIds.single);
      if (open != null) return open();
    }
    _openStoresMap(stores);
  }

  /// The existing store page, with the store already loaded when it is one of
  /// the customer's city, or the one the map or advertisement carries.
  void _openMapStore(BuildContext context, MapStore store) {
    if (!mounted) return; // the session ended while the map was open
    final known = widget.state.stores
        .where((s) => s.id == store.id && s.isActive)
        .firstOrNull;
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => StoreDetailsPage(
        store: known ?? store.toPartnerStore(),
        cubit: widget.cubit,
      ),
    )));
  }

  /// Two-step location change: governorate, then (when it has cities) city.
  Future<void> _changeGovernorate() async {
    final governorates = await widget.repository.listActiveGovernorates();
    if (!mounted) return;
    final navigator = Navigator.of(context);
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (context) => GovernorateSelectionScreen(
          governorates: governorates,
          step: 1,
          onSelected: (governorate) async {
            final messenger = ScaffoldMessenger.of(context);
            try {
              final current = widget.cubit.state.customer?.governorateId;
              if (governorate.id != current) {
                await widget.cubit.updateGovernorate(governorate.id);
                if (widget.cubit.state.failure != null) {
                  messenger.showSnackBar(SnackBar(
                      content: Text(_customerFailureMessage(
                          widget.cubit.state.failure))));
                  return;
                }
              }
              final cities = await widget.repository
                  .listActiveCities(governorateId: governorate.id);
              if (!context.mounted) return;
              if (cities.isEmpty) {
                Navigator.of(context).pop();
                return;
              }
              final chosen = await Navigator.of(context).push<bool>(
                MaterialPageRoute<bool>(
                  builder: (cityContext) => CitySelectionScreen(
                    governorateName: governorate.nameAr,
                    cities: cities,
                    onBack: () => Navigator.of(cityContext).pop(false),
                    onSelected: (city) async {
                      final cityMessenger = ScaffoldMessenger.of(cityContext);
                      try {
                        await widget.cubit.updateCity(city.id);
                        if (!cityContext.mounted) return;
                        if (widget.cubit.state.failure == null) {
                          Navigator.of(cityContext).pop(true);
                          return;
                        }
                        cityMessenger.showSnackBar(SnackBar(
                            content: Text(_customerFailureMessage(
                                widget.cubit.state.failure))));
                      } catch (_) {
                        if (cityContext.mounted) {
                          cityMessenger.showSnackBar(const SnackBar(
                              content: Text('تعذر حفظ المدينة المختارة.')));
                        }
                      }
                    },
                  ),
                ),
              );
              if (chosen == true && context.mounted) {
                Navigator.of(context).pop();
              }
            } catch (_) {
              if (context.mounted) {
                messenger.showSnackBar(const SnackBar(
                    content: Text('تعذر حفظ المحافظة المختارة.')));
              }
            }
          },
        ),
      ),
    );
  }

  Future<void> _contactUsOnWhatsApp() async {
    final uri = Uri.parse('https://wa.me/963998111295');
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _openPrivacyPolicy() async {
    await launchUrl(Uri.parse(privacyPolicyUrl),
        mode: LaunchMode.externalApplication);
  }

  Future<void> _showShareSheet(BuildContext context) =>
      showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (_) => _ShareAppSheet(cubit: widget.cubit),
      );

  Future<void> _rateAppOnGooglePlay() async {
    const marketUri = 'market://details?id=com.yallacash.app';
    const webUri =
        'https://play.google.com/store/apps/details?id=com.yallacash.app';
    if (await canLaunchUrl(Uri.parse(marketUri))) {
      await launchUrl(Uri.parse(marketUri),
          mode: LaunchMode.externalApplication);
      return;
    }
    await launchUrl(Uri.parse(webUri), mode: LaunchMode.externalApplication);
  }
}

/// The published privacy policy (the same address as in Google Play).
const privacyPolicyUrl =
    'https://yalla-cash-team.github.io/yalaa-cash/privacy-policy/';

/// Invitation text and official Play Store link (same app id as "rate us").
const _shareAppMessage = 'حمّل تطبيق يلا كاش واستبدل نقاطك بكاش! '
    'https://play.google.com/store/apps/details?id=com.yallacash.app';

/// Share sheet opened from the drawer. It shares the app and asks the server
/// for the one-time share reward.
class _ShareAppSheet extends StatefulWidget {
  const _ShareAppSheet({required this.cubit});

  final CustomerAppCubit cubit;

  @override
  State<_ShareAppSheet> createState() => _ShareAppSheetState();
}

class _ShareAppSheetState extends State<_ShareAppSheet> {
  // Blocks a second tap while the share sheet or claim request is running.
  bool _sharing = false;

  Future<void> _share() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final shared = await Share.share(
        _shareAppMessage,
        subject: 'تطبيق يلا كاش',
      );
      // Delivery cannot be verified (Android and web usually report
      // "unavailable"), so any action other than a dismissed sheet counts.
      // The server still grants the reward only once per account.
      if (shared.status == ShareResultStatus.dismissed) {
        messenger.showSnackBar(
            const SnackBar(content: Text('لم تكتمل عملية المشاركة.')));
        return;
      }
      final reward = await widget.cubit.claimShareReward();
      messenger.showSnackBar(SnackBar(content: Text(_rewardMessage(reward))));
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  String _rewardMessage(ShareRewardResult? reward) => switch (reward?.status) {
        'granted' =>
          'شكراً لمشاركتك! أضفنا ${reward!.pointsAwarded} نقطة إلى رصيدك.',
        'already_claimed' => 'حصلت على مكافأة المشاركة من قبل.',
        'disabled' => 'مكافأة المشاركة غير متاحة حالياً.',
        _ => 'تعذر تسجيل المكافأة الآن. حاول لاحقاً.',
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 76,
              height: 76,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.card_giftcard_rounded,
                  size: 38, color: scheme.primary),
            ),
            const SizedBox(height: 16),
            Text(
              'ادعُ أصدقاءك واربح نقاط',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(
              'شارك تطبيق يلا كاش مع أصدقائك. تحصل على نقاط مكافأة عند مشاركتك الأولى، وتُمنح المكافأة مرة واحدة لكل حساب.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.6),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _sharing ? null : _share,
              icon: _sharing
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.share_rounded),
              label: Text(_sharing ? 'جارٍ المشاركة...' : 'شارك الآن'),
              style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Caches one tab page widget against the state it reads. [of] returns the
/// same widget instance while every dependency is unchanged (identical or
/// equal), so Flutter skips rebuilding that tab's subtree; any change builds
/// a fresh widget. Purely a rebuild optimisation: no state is held here.
class _PageMemo {
  List<Object?>? _dependencies;
  Widget? _widget;

  Widget of(List<Object?> dependencies, Widget Function() builder) {
    final previous = _dependencies;
    final cached = _widget;
    if (cached != null &&
        previous != null &&
        previous.length == dependencies.length) {
      var same = true;
      for (var i = 0; i < dependencies.length; i++) {
        final a = previous[i];
        final b = dependencies[i];
        if (!identical(a, b) && a != b) {
          same = false;
          break;
        }
      }
      if (same) return cached;
    }
    _dependencies = List<Object?>.of(dependencies, growable: false);
    return _widget = builder();
  }
}
