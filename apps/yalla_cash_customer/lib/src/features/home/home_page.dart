part of '../../customer_app.dart';

/// Home page renders everything from [CustomerAppState] — including banners,
/// which are owned by [CustomerAppCubit] so every refresh() reflects the
/// latest admin-managed content (previously banners were fetched once into
/// local widget state and never refreshed).
class CustomerHomePage extends StatelessWidget {
  const CustomerHomePage({
    required this.cubit,
    required this.state,
    required this.customer,
    super.key,
    this.onNavigate,
    this.homeAds,
    this.onOpenAd,
    this.proximity,
    this.onOpenProximity,
  });

  final CustomerAppCubit cubit;
  final CustomerAppState state;
  final Customer customer;

  /// Switches the shell to an existing tab (1 كودي, 2 المحفظة, 3 المتجر).
  /// The quick actions show only when the page is hosted by a shell that
  /// provides it.
  final ValueChanged<int>? onNavigate;

  /// The slim secondary carousel under the main one; only with both set.
  final HomeAdsCubit? homeAds;
  final ValueChanged<HomeAd>? onOpenAd;

  /// The invitation to nearby-store notifications, first in that carousel,
  /// and the settings it opens.
  final ProximityController? proximity;
  final VoidCallback? onOpenProximity;

  @override
  Widget build(BuildContext context) {
    final points = state.points;
    final stores =
        state.stores.where((store) => store.isActive).toList(growable: false);
    final banners = state.banners;
    final navigate = onNavigate;
    // Everything above the store list is a handful of fixed widgets; the
    // store cards themselves are built lazily as they scroll into view.
    final head = <Widget>[
      _BalanceCard(points: points),
      if (navigate != null) ...[
        const SizedBox(height: YcSpace.md),
        _HomeQuickActions(onNavigate: navigate),
      ],
      if (banners.isNotEmpty) ...[
        const SizedBox(height: YcSpace.md),
        _HomeBannerCarousel(banners: banners),
      ],
      if ((homeAds, onOpenAd) case (final ads?, final open?))
        SecondaryAdCarousel(
          cubit: ads,
          onOpen: open,
          proximity: proximity,
          onActivate: onOpenProximity,
          dotsAbove: banners.length > 1 ? _bannerDotsSlot : 0,
        ),
      ForYouOffersSection(
        onOpenStore: (storeId) {
          final store = stores.where((s) => s.id == storeId).firstOrNull;
          if (store == null) return;
          unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => StoreDetailsPage(store: store, cubit: cubit),
          )));
        },
      ),
      // With page dots under the carousel, the space after it is shortened by
      // the dots row so the banner-to-section distance is the same either way.
      SizedBox(
        height: banners.length > 1 ? YcSpace.xl - _bannerDotsSlot : YcSpace.xl,
      ),
      const YcSectionHeader('المحلات الحصرية في مدينتك'),
      const SizedBox(height: YcSpace.sm),
      if (stores.isEmpty)
        customer.cityId != null
            ? const YcEmptyState(
                icon: Icons.storefront_outlined,
                title: 'لا توجد محلات في مدينتك حالياً',
                description:
                    'نعمل على إضافة شركاء جدد قريباً. يمكنك تغيير المدينة من القائمة الجانبية.',
              )
            : const YcEmptyState(
                icon: Icons.storefront_outlined,
                title: 'لا توجد محلات متاحة حالياً',
              ),
    ];
    // One gentle entrance for the page, played when Home is first built. It
    // wraps the list itself (not its lazily built children) and the page stays
    // mounted across tab switches and rebuilds, so it does not replay on tab
    // return, refresh, or scrolling. Skipped under reduced motion.
    return YcFadeSlideIn(
      offset: 10,
      child: ListView.builder(
        key: const PageStorageKey('customer-home'),
        padding: const EdgeInsets.fromLTRB(
          YcSpace.gutter,
          YcSpace.sm,
          YcSpace.gutter,
          YcSpace.xl,
        ),
        itemCount: head.length + stores.length,
        itemBuilder: (context, index) {
          if (index < head.length) return head[index];
          final partner = stores[index - head.length];
          return Padding(
            key: ValueKey('store-${partner.id}'),
            padding: const EdgeInsets.only(bottom: YcSpace.sm),
            child: _StoreCard(store: partner, cubit: cubit),
          );
        },
      ),
    );
  }
}

/// Three shortcuts under the balance card. Each one only switches the shell
/// to an existing tab, exactly like tapping that tab: كودي → my QR code,
/// استبدال → the rewards store, السجل → the wallet history.
class _HomeQuickActions extends StatelessWidget {
  const _HomeQuickActions({required this.onNavigate});

  final ValueChanged<int> onNavigate;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(
            child: _QuickAction(
              key: const Key('quick-action-qr'),
              icon: Icons.qr_code_scanner_rounded,
              label: 'كودي',
              emphasised: true,
              onTap: () => onNavigate(1),
            ),
          ),
          const SizedBox(width: YcSpace.sm),
          Expanded(
            child: _QuickAction(
              key: const Key('quick-action-redeem'),
              icon: Icons.card_giftcard_rounded,
              label: 'استبدال',
              onTap: () => onNavigate(3),
            ),
          ),
          const SizedBox(width: YcSpace.sm),
          Expanded(
            child: _QuickAction(
              key: const Key('quick-action-history'),
              icon: Icons.receipt_long_rounded,
              label: 'السجل',
              onTap: () => onNavigate(2),
            ),
          ),
        ],
      );
}

/// One quick-action tile: an icon disc over its label, announced as a
/// single button. The QR action's disc carries the hero gradient.
class _QuickAction extends StatelessWidget {
  const _QuickAction({
    required this.icon,
    required this.label,
    required this.onTap,
    super.key,
    this.emphasised = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool emphasised;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = YcColors.of(context);
    final disc = emphasised
        ? DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: colors.heroGradient,
            ),
            child: SizedBox.square(
              dimension: 40,
              child: Icon(icon, size: 21, color: colors.onHero),
            ),
          )
        : YcIconBadge(icon, size: 40, circle: true);
    return YcCard(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(
        horizontal: YcSpace.xs,
        vertical: YcSpace.sm,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(child: disc),
          const SizedBox(height: YcSpace.xs),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              maxLines: 1,
              style: theme.textTheme.labelLarge?.copyWith(color: colors.ink),
            ),
          ),
        ],
      ),
    );
  }
}

/// Banner artwork is designed at 1200 x 500 px (2.4 : 1). The active banner
/// keeps that ratio at every screen width, so its height scales with its width.
const double _bannerAspectRatio = 1200 / 500;

/// How long each ad stays on screen before the carousel advances.
const Duration _bannerInterval = Duration(seconds: 3);

/// How long a banner whose image failed to load is left out of the automatic
/// rotation before it is tried again.
const Duration _bannerRetryAfter = Duration(seconds: 60);

/// How long the automatic slide to the next banner takes.
const Duration _bannerSlide = Duration(milliseconds: 550);

/// Space between neighbouring banners. With the page gutter this leaves
/// `gutter - gap` of each neighbour showing beside the active banner.
const double _bannerGap = 8;

/// Corner radius of every banner card.
const double _bannerRadius = 22;

/// Neighbouring banners are drawn slightly smaller than the active one.
const double _bannerNeighbourScale = .96;

/// Page indicator row below the banner: gap above it and its own height. The
/// space after the carousel in [CustomerHomePage] is shortened by their sum so
/// the distance from the banner to the next section never changes.
const double _bannerDotsGap = 8;
const double _bannerDotsHeight = 6;
const double _bannerDotsSlot = _bannerDotsGap + _bannerDotsHeight;

/// The carousel loops forever; it starts this many laps into the virtual page
/// range so it can also be swiped backwards from the first banner.
const int _bannerLoopLaps = 500;

/// Premium promotional carousel: the active banner sits in the page grid
/// (exactly as wide as the cards around it), with a sliver of the previous and
/// next banners showing in the gutter on either side. Rotates automatically
/// every 3 seconds with a smooth slide, supports manual swiping (also in RTL),
/// and shows its page indicator below the banners.
///
/// Every banner is shown whole: `BoxFit.contain` on a neutral background, so a
/// 1200 x 500 ad fills its card exactly and any other ratio is letterboxed,
/// never cropped or stretched.
///
/// Automatic rotation never shows an unready banner:
///
/// * The next banner's image is **precached** (decoded into the image cache,
///   with the exact provider the page uses) before anything moves. Until it is
///   ready the current banner simply stays, however slow the connection is.
/// * A banner whose image **fails** to load is skipped (and retried after
///   [_bannerRetryAfter]); if none of the others can be shown, the current one
///   stays. A failed banner is still reachable by swiping, where it shows its
///   quiet error icon.
/// * With reduced motion the ad changes at once, at the same cadence.
///
/// Rotation pauses while the Home tab is hidden (another tab is showing) and
/// while the app is in the background. A manual swipe pauses it too; it
/// resumes one full interval (3 seconds) after the swipe has settled.
class _HomeBannerCarousel extends StatefulWidget {
  const _HomeBannerCarousel({required this.banners});

  final List<Banner> banners;

  @override
  State<_HomeBannerCarousel> createState() => _HomeBannerCarouselState();
}

class _HomeBannerCarouselState extends State<_HomeBannerCarousel>
    with WidgetsBindingObserver {
  PageController? _controller;
  double? _fraction;

  /// Bumped when the banner list is replaced, so the pager starts over (new
  /// controller on the first page) instead of jumping within the old one.
  int _generation = 0;
  Timer? _timer;
  bool _visible = true;
  bool _foreground = true;
  bool _dragging = false;

  /// The page the carousel is on, counted in the looping virtual range; the
  /// banner it shows is `_virtualPage % banners.length`.
  late int _virtualPage = _basePage(widget.banners.length);

  /// The banner index the page indicator shows. Only the indicator listens, so
  /// a page change never rebuilds the pages.
  late final ValueNotifier<int> _index = ValueNotifier<int>(0);

  /// Decode width (physical px) the pages use, measured from the layout.
  /// Precaching uses the same value so the cache key matches the page's.
  int? _cacheWidth;

  /// Bumped whenever a pending advance must be abandoned (rotation paused,
  /// banner list replaced, user took over, disposed).
  int _epoch = 0;
  bool _advancing = false;

  /// When each banner's image last failed to load (by banner id). Filled by
  /// the precache below and by the pages themselves: a neighbour that peeks in
  /// already tries its image, so a failure there must not be requested again
  /// on the next tick.
  final Map<String, DateTime> _failedAt = {};

  /// Bumped for a banner whose image failed earlier but loads now, so its page
  /// (still showing the error icon) loads the image again, from the cache.
  final Map<String, int> _recovered = {};

  static int _basePage(int count) => count * _bannerLoopLaps;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // False while the IndexedStack shows another tab.
    final visible = Visibility.of(context);
    if (visible != _visible || _timer == null) {
      _visible = visible;
      _restartTimer();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (foreground != _foreground) {
      _foreground = foreground;
      _restartTimer();
    }
  }

  @override
  void didUpdateWidget(covariant _HomeBannerCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The banner list can change (e.g. after a governorate switch) to a
    // different length or different banners at the same length. Either way,
    // go back to the first banner so we never show an index that no longer
    // exists in the new list, then restart the rotation timer to match.
    final changed = oldWidget.banners.length != widget.banners.length ||
        !_sameBannerIds(oldWidget.banners, widget.banners);
    if (changed) {
      _dragging = false;
      _virtualPage = _basePage(widget.banners.length);
      _index.value = 0;
      _generation++;
      // The pager starts over on the first banner with a fresh controller (a
      // single banner is a static card and needs none).
      final controller = _controller;
      _controller = null;
      _fraction = null;
      if (controller != null) {
        WidgetsBinding.instance
            .addPostFrameCallback((_) => controller.dispose());
      }
      _restartTimer();
    }
  }

  bool _sameBannerIds(List<Banner> a, List<Banner> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id) return false;
    }
    return true;
  }

  /// The controller for pages that are [fraction] of the viewport wide. A
  /// controller's fraction is fixed, so a new one (starting on the current
  /// page) replaces it only if the layout width changes (rotation, split
  /// screen).
  PageController _controllerFor(double fraction) {
    final existing = _controller;
    if (existing != null && (_fraction! - fraction).abs() < 1e-4) {
      return existing;
    }
    _fraction = fraction;
    final next = _controller = PageController(
      viewportFraction: fraction,
      initialPage: _virtualPage,
      // The page is a position in this list's loop, never worth restoring
      // from PageStorage (it would be stale after the list changes).
      keepPage: false,
    );
    if (existing != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => existing.dispose());
    }
    return next;
  }

  void _restartTimer() {
    _timer?.cancel();
    _timer = null;
    // Abandon any advance still waiting for an image: it belongs to the old
    // timer / banner list / visibility.
    _epoch++;
    _advancing = false;
    if (widget.banners.length < 2 || !_visible || !_foreground || _dragging) {
      return;
    }
    _timer = Timer.periodic(_bannerInterval, (_) {
      final controller = _controller;
      if (!mounted ||
          controller == null ||
          !controller.hasClients ||
          _advancing) {
        return;
      }
      unawaited(_advance());
    });
  }

  /// The user took hold of the carousel: nothing moves on its own until the
  /// swipe (and its settling) is over.
  void _onUserScrollStart() {
    if (_dragging) return;
    _dragging = true;
    _timer?.cancel();
    _timer = null;
    _epoch++;
    _advancing = false;
  }

  /// The swipe has settled: automatic rotation starts a fresh interval from
  /// here, so it never fires right after (or during) a manual swipe.
  void _onUserScrollEnd() {
    if (!_dragging) return;
    _dragging = false;
    _restartTimer();
  }

  /// Moves to the next banner that is ready to show, or stays on the current
  /// one. Starts at the tick and runs until an image is ready; the next tick
  /// does nothing while it is still waiting (a slow image is awaited once,
  /// never requested again).
  Future<void> _advance() async {
    final count = widget.banners.length;
    if (count < 2) return;
    final epoch = _epoch;
    final from = _virtualPage;
    _advancing = true;
    try {
      for (var step = 1; step < count; step++) {
        final target = from + step;
        final ready = await _ready(widget.banners[target % count]);
        // The rotation was paused or replaced, or the user swiped elsewhere
        // while waiting: do not move anything.
        if (!mounted || epoch != _epoch || _virtualPage != from) return;
        if (!ready) continue;
        _slideTo(target);
        // Every banner gets a full interval from the moment it appears. Without
        // this a slow image that arrives just before the next tick would be
        // followed by another change almost at once.
        _restartTimer();
        return;
      }
    } finally {
      if (epoch == _epoch) _advancing = false;
    }
  }

  /// Whether [banner] can be shown without a blank frame: its image is
  /// decoded in the image cache (waiting for it if the connection is slow),
  /// or it has no image at all. False when the image fails to load.
  Future<bool> _ready(Banner banner) async {
    final url = banner.imageUrl;
    if (url.isEmpty) return true; // nothing to load: shows its quiet icon
    final failedAt = _failedAt[banner.id];
    if (failedAt != null &&
        DateTime.now().difference(failedAt) < _bannerRetryAfter) {
      return false;
    }
    var failed = false;
    await precacheImage(
      YcNetworkImage.provider(url, cacheWidth: _cacheWidth),
      context,
      onError: (_, __) => failed = true,
    );
    if (failed) {
      _failedAt[banner.id] = DateTime.now();
      return false;
    }
    if (_failedAt.remove(banner.id) != null && mounted) {
      setState(() => _recovered[banner.id] = (_recovered[banner.id] ?? 0) + 1);
    }
    return true;
  }

  /// Slides to [target] (a banner whose image is ready), always forwards.
  void _slideTo(int target) {
    final controller = _controller;
    if (controller == null || !controller.hasClients) return;
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduced) {
      // Reduced motion: change ad at the same cadence, without sliding.
      controller.jumpToPage(target);
      return;
    }
    unawaited(controller.animateToPage(
      target,
      duration: _bannerSlide,
      curve: Curves.easeInOutCubic,
    ));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _epoch++;
    _timer?.cancel();
    _controller?.dispose();
    _index.dispose();
    super.dispose();
  }

  /// Returns the trimmed URL when [targetUrl] is a valid external http(s)
  /// link, or null otherwise (missing, blank, malformed, or any non-http/
  /// https scheme — e.g. an internal route like `/stores?category=...`).
  /// Banners are never routed internally; a null result just means the
  /// banner isn't tappable.
  String? _validExternalBannerUrl(String? targetUrl) {
    if (targetUrl == null) return null;
    final trimmed = targetUrl.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    if (uri.host.isEmpty) return null;
    return trimmed;
  }

  Future<void> _openBannerUrl(String url) async {
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } on Object {
      // Opening the link is best-effort only — never crash or surface an
      // error just because no app could handle it.
    }
  }

  /// One banner's picture on the neutral background: BoxFit.contain shows the
  /// whole ad, and the background fills any leftover space when the image
  /// ratio differs from 2.4 : 1. A failed image (404, network hiccup, stale
  /// URL) shows a quiet icon on just that banner; for [_bannerRetryAfter]
  /// after a failure the page shows that icon straight away instead of asking
  /// the network again every time the page is rebuilt.
  Widget _bannerPicture(Banner banner, Color fill) {
    const failedIcon = Center(child: Icon(Icons.image_not_supported_outlined));
    if (banner.imageUrl.isEmpty) {
      return ColoredBox(
        color: fill,
        child: const Center(child: Icon(Icons.image_outlined)),
      );
    }
    final failedAt = _failedAt[banner.id];
    if (failedAt != null) {
      if (DateTime.now().difference(failedAt) < _bannerRetryAfter) {
        return ColoredBox(color: fill, child: failedIcon);
      }
      _failedAt.remove(banner.id); // time to try again
    }
    return ColoredBox(
      color: fill,
      child: YcNetworkImage(
        banner.imageUrl,
        key: ValueKey<int>(_recovered[banner.id] ?? 0),
        // A neighbour can finish loading while it slides into view: it must
        // never be half-faded then.
        fadeIn: false,
        semanticLabel: banner.title,
        cacheWidth: _cacheWidth,
        error: Builder(builder: (context) {
          _failedAt.putIfAbsent(banner.id, DateTime.now);
          return failedIcon;
        }),
      ),
    );
  }

  /// One banner as a rounded card with a soft shadow. A null tap handler makes
  /// it a no-op tap target without affecting the pager's horizontal swipe:
  /// swipe and tap coexist normally in Flutter's gesture arena.
  Widget _bannerCard(Banner banner, Color fill) {
    final externalUrl = _validExternalBannerUrl(banner.targetUrl);
    final radius = BorderRadius.circular(_bannerRadius);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: dark
                ? Colors.black.withValues(alpha: .35)
                : YallaColors.navy.withValues(alpha: .14),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: GestureDetector(
          onTap: externalUrl == null ? null : () => _openBannerUrl(externalUrl),
          child: _bannerPicture(banner, fill),
        ),
      ),
    );
  }

  /// Page [virtual] of the pager: its card with the page gap around it, drawn
  /// a little smaller the further it is from the centre. The scaling is
  /// anchored at the edge facing the active banner, so the sliver that shows
  /// beside it keeps its width.
  Widget _pagerPage(
    PageController controller,
    int virtual,
    Banner banner,
    Color fill,
  ) {
    final card = Padding(
      padding: const EdgeInsets.symmetric(horizontal: _bannerGap / 2),
      child: _bannerCard(banner, fill),
    );
    return AnimatedBuilder(
      animation: controller,
      child: card,
      builder: (context, child) {
        final page = controller.hasClients && controller.position.haveDimensions
            ? controller.page!
            : _virtualPage.toDouble();
        final offset = virtual - page;
        final scale =
            1 - (1 - _bannerNeighbourScale) * offset.abs().clamp(0.0, 1.0);
        return Transform.scale(
          scale: scale,
          // Later pages sit further along the scroll direction (right in LTR,
          // left in RTL), so their near edge is their start side.
          alignment: offset > 0
              ? AlignmentDirectional.centerStart
              : AlignmentDirectional.centerEnd,
          child: child,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fill = scheme.surfaceContainerHighest;
    final count = widget.banners.length;
    // Its own repaint boundary: rotating ads never repaint the page around.
    return RepaintBoundary(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: _bannerAspectRatio,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final slot = constraints.maxWidth;
                // Each banner is exactly this wide: its decode width, shared
                // with precaching so the precached image is the one painted.
                _cacheWidth = YcNetworkImage.decodeWidth(context, slot);
                if (count < 2) {
                  return _bannerCard(widget.banners.first, fill);
                }
                // The pager spans the whole screen (the page gutter on both
                // sides of this slot), so the neighbours show beside the
                // active banner, which is exactly the slot wide.
                final viewport = slot + 2 * YcSpace.gutter;
                final controller =
                    _controllerFor((slot + _bannerGap) / viewport);
                return OverflowBox(
                  minWidth: viewport,
                  maxWidth: viewport,
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (notification) {
                      if (notification.depth != 0) return false;
                      if (notification is ScrollStartNotification &&
                          notification.dragDetails != null) {
                        _onUserScrollStart();
                      } else if (notification is ScrollEndNotification) {
                        _onUserScrollEnd();
                      }
                      return false;
                    },
                    child: PageView.builder(
                      key: ValueKey<(double, int)>(
                          (controller.viewportFraction, _generation)),
                      controller: controller,
                      // Cards cast their own shadow below the viewport.
                      clipBehavior: Clip.none,
                      onPageChanged: (virtual) {
                        _virtualPage = virtual;
                        final length = widget.banners.length;
                        if (length > 0) _index.value = virtual % length;
                      },
                      itemBuilder: (context, virtual) => _pagerPage(
                        controller,
                        virtual,
                        widget.banners[virtual % count],
                        fill,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (count > 1) ...[
            const SizedBox(height: _bannerDotsGap),
            ValueListenableBuilder<int>(
              valueListenable: _index,
              builder: (context, index, _) => Center(
                child: YcPageDots(
                  count: count,
                  index: index.clamp(0, count - 1),
                  activeColor: scheme.primary,
                  inactiveColor: scheme.onSurface.withValues(alpha: .2),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Points balance card: the premium [YcBalanceHero] in its full size.
///
/// The hero figure is the customer's real total balance. Beneath it, a
/// compact breakdown always shows the real available points and the real
/// pending (processing) points — including a pending figure of 0. All numbers
/// come straight from [PointsSummary]; this widget does no arithmetic,
/// rounding or loading logic of its own.
class _BalanceCard extends StatelessWidget {
  const _BalanceCard({required this.points});

  final PointsSummary? points;

  @override
  Widget build(BuildContext context) {
    final summary = points;
    return YcBalanceHero(
      label: 'رصيد النقاط',
      value: summary?.pointsBalance,
      unit: 'نقطة',
      trailing: const _BalanceLogo(),
      stats: summary == null
          ? const []
          : [
              YcHeroStat(
                icon: Icons.check_circle_outline_rounded,
                label: 'المتاح',
                value: summary.availablePoints,
              ),
              YcHeroStat(
                icon: Icons.schedule_rounded,
                label: 'قيد المعالجة',
                value: summary.heldPoints,
              ),
            ],
    );
  }
}

/// Official mark on the brand gold disc, at the card's end corner.
class _BalanceLogo extends StatelessWidget {
  const _BalanceLogo();

  @override
  Widget build(BuildContext context) => Container(
        width: 32,
        height: 32,
        padding: const EdgeInsets.all(6),
        decoration: const BoxDecoration(
          color: YallaColors.gold,
          shape: BoxShape.circle,
        ),
        child: const YallaCashLogo(
          height: 20,
          markOnly: true,
          color: YallaColors.navy,
        ),
      );
}

/// Store card on the home list. Tapping it opens [StoreDetailsPage].
class _StoreCard extends StatefulWidget {
  const _StoreCard({required this.store, required this.cubit});

  final PartnerStore store;
  final CustomerAppCubit cubit;

  @override
  State<_StoreCard> createState() => _StoreCardState();
}

class _StoreCardState extends State<_StoreCard> {
  bool _pressed = false;

  /// Below this text width (in unscaled units) the card stacks its layout.
  static const double _minTextWidth = 130;

  void _setPressed(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // Logo plate: 76 (68 on narrow phones). The card shows only the store's
    // identity — logo, name and partner badge; category and location live on
    // the store details page. Height follows content (no fixed height).
    final logoSize = MediaQuery.sizeOf(context).width < 360 ? 68.0 : 76.0;
    final radius = BorderRadius.circular(20);
    // Reduced motion: no press scale at all, not just an instant jump.
    final reduced = YcMotion.reduced(context);
    return AnimatedScale(
      scale: !reduced && _pressed ? .98 : 1,
      duration: YcMotion.resolve(context, YcMotion.fast),
      curve: Curves.easeOut,
      // Soft sky-blue-to-white surface with a hairline border and one gentle
      // shadow — the same tokens as the store details page. No large shapes.
      child: DecoratedBox(
        decoration: YcSurface.of(context).decoration(radius: 20),
        child: Material(
          type: MaterialType.transparency,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(borderRadius: radius),
          // MergeSemantics must wrap the whole interactive subtree (not sit
          // inside it) for its button flag and the descendant text to be
          // combined into one node.
          child: MergeSemantics(
            child: Semantics(
              button: true,
              child: InkWell(
                splashColor: scheme.primary.withValues(alpha: .08),
                highlightColor: scheme.primary.withValues(alpha: .04),
                onTapDown: (_) => _setPressed(true),
                onTapCancel: () => _setPressed(false),
                onTap: () {
                  _setPressed(false);
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          StoreDetailsPage(store: store, cubit: widget.cubit),
                    ),
                  );
                },
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 12, 12),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final scale = MediaQuery.textScalerOf(context).scale(1);
                      // Width the text column would get beside the logo, in
                      // unscaled units. Too little (narrow phone + large text)
                      // and the card stacks instead of truncating words.
                      final besideWidth =
                          constraints.maxWidth - logoSize - 12 - 10 - 28;
                      final stacked = besideWidth / scale < _minTextWidth;
                      final logo = YcLogoPlate(
                        url: store.logoUrl,
                        size: stacked ? 60 : logoSize,
                        heroTag: 'store-logo-${store.id}',
                        raised: false,
                      );
                      // Name and badge as one group, vertically centred
                      // against the logo.
                      final details = Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            store.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              height: 1.3,
                            ),
                          ),
                          const SizedBox(height: 3),
                          // The exact wording is always shown in full: on
                          // narrow screens or large text the line scales
                          // down slightly instead of being cut.
                          const FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: AlignmentDirectional.centerStart,
                            child: _StoreCardPartnerBadge(),
                          ),
                        ],
                      );
                      if (stacked) {
                        // Logo and arrow on top; the text gets the full width.
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                logo,
                                const Spacer(),
                                const _StoreCardArrow(),
                              ],
                            ),
                            const SizedBox(height: 10),
                            details,
                          ],
                        );
                      }
                      // RTL: logo on the right, the arrow on the far left.
                      return Row(
                        children: [
                          logo,
                          const SizedBox(width: 12),
                          Expanded(child: details),
                          const SizedBox(width: 10),
                          const _StoreCardArrow(),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Plain secondary "exclusive partner" line under the store name: muted
/// blue-grey text only, no pill, border or icon.
class _StoreCardPartnerBadge extends StatelessWidget {
  const _StoreCardPartnerBadge();

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Text(
      'شريك حصري لدى يلا كاش',
      maxLines: 1,
      softWrap: false,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        height: 1.2,
        color: dark ? const Color(0xFF9DB2C0) : const Color(0xFF5F7A8A),
      ),
    );
  }
}

/// Small circular "forward" arrow at the card's far (left) end.
class _StoreCardArrow extends StatelessWidget {
  const _StoreCardArrow();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ExcludeSemantics(
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: scheme.primary.withValues(alpha: dark ? .16 : .10),
        ),
        // Left-pointing chevron = "forward" in RTL.
        child:
            Icon(Icons.chevron_left_rounded, size: 18, color: scheme.primary),
      ),
    );
  }
}
