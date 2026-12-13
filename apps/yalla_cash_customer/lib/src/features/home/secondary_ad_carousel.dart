import 'dart:async';

import 'package:flutter/material.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart' hide Banner;
import 'package:yalla_cash_customer/src/features/proximity/proximity_controller.dart';
import 'package:yalla_cash_customer/src/ui/premium.dart';
import 'package:yalla_cash_customer/src/ui/tokens.dart';

/// How long each secondary advertisement stays before the next one.
const Duration secondaryAdInterval = Duration(seconds: 120);

const Duration _slide = Duration(milliseconds: 700);
const double _radius = 20;
const double _minHeight = 90;
const double _maxHeight = 110;
const double _gap = 8;

/// On tablets the advertisement is centred at this width: stretched over the
/// whole page at 110dp high, most of the picture would be cut off.
const double _maxWidth = 440;

/// Laps the endless pager starts in, so it can be swiped back from the first
/// advertisement as well.
const int _laps = 500;

/// Height of the carousel for a [width]: the recommended 10:3 image shape,
/// kept between 90 and 110dp.
double secondaryAdHeight(double width) =>
    (width * .3).clamp(_minHeight, _maxHeight);

/// Slim promotional carousel under the main Home banner. It has its own data
/// ([HomeAdsCubit]) and its own timer and shares nothing with the main
/// carousel.
///
/// * Moves by itself every 120 seconds; a swipe, or returning to Home, starts
///   a full new 120 seconds.
/// * The timer does not exist while Home is hidden (another tab, or a page
///   above it), while the app is in the background, or with fewer than two
///   advertisements.
/// * Takes no space at all without advertisements.
///
/// While the customer has not answered it, the invitation to nearby-store
/// notifications ([ProximityController.invitation]) comes first, with or
/// without advertisements after it.
class SecondaryAdCarousel extends StatelessWidget {
  const SecondaryAdCarousel({
    required this.cubit,
    required this.onOpen,
    this.dotsAbove = 0,
    this.proximity,
    this.onActivate,
    super.key,
  });

  final HomeAdsCubit cubit;
  final ValueChanged<HomeAd> onOpen;

  /// Source of the invitation, and what tapping it opens (the settings).
  final ProximityController? proximity;
  final VoidCallback? onActivate;

  /// Height of the main carousel's page dots, when it shows them. Home counts
  /// that row as part of the space after it, so it is given back below.
  final double dotsAbove;

  @override
  Widget build(BuildContext context) {
    final proximity = this.proximity;
    if (proximity == null || onActivate == null) return _build(null);
    return ListenableBuilder(
      listenable: proximity,
      builder: (context, _) => _build(proximity.invitation),
    );
  }

  Widget _build(ProximityBanner? invitation) => StreamBuilder<List<HomeAd>>(
        stream: cubit.stream,
        initialData: cubit.state,
        builder: (context, snapshot) {
          final ads = snapshot.data ?? cubit.state;
          if (ads.isEmpty && invitation == null) {
            return const SizedBox.shrink();
          }
          return Padding(
            padding: EdgeInsets.only(
              top: dotsAbove > 0 ? YcSpace.xs : YcSpace.md,
              bottom: dotsAbove,
            ),
            // New advertisements start over on the first one.
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: _maxWidth),
                child: _AdPager(
                  key: ValueKey((
                    invitation != null,
                    ads.map((ad) => ad.id).join(','),
                  )),
                  invitation: invitation,
                  onActivate: onActivate,
                  ads: ads,
                  onOpen: onOpen,
                ),
              ),
            ),
          );
        },
      );
}

class _AdPager extends StatefulWidget {
  const _AdPager({
    required this.ads,
    required this.onOpen,
    this.invitation,
    this.onActivate,
    super.key,
  });

  final List<HomeAd> ads;
  final ValueChanged<HomeAd> onOpen;
  final ProximityBanner? invitation;
  final VoidCallback? onActivate;

  int get count => ads.length + (invitation == null ? 0 : 1);

  /// The advertisement at [index]; null is the invitation.
  HomeAd? adAt(int index) =>
      invitation == null ? ads[index] : (index == 0 ? null : ads[index - 1]);

  @override
  State<_AdPager> createState() => _AdPagerState();
}

class _AdPagerState extends State<_AdPager> with WidgetsBindingObserver {
  late final _controller = PageController(
    initialPage: widget.count * _laps,
    keepPage: false,
  );

  /// Only the dots listen, so a page change never rebuilds the pages.
  final _index = ValueNotifier<int>(0);
  Timer? _timer;
  var _visible = false;
  var _foreground = true;
  var _dragging = false;

  /// Decode width shared by the pages and the precache below.
  int? _cacheWidth;

  /// Bumped whenever a pending automatic change must be abandoned.
  var _epoch = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Visibility: another tab is showing. TickerMode: a page covers Home.
    final visible = Visibility.of(context) && TickerMode.valuesOf(context).enabled;
    if (visible != _visible) {
      _visible = visible;
      _restart();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (foreground != _foreground) {
      _foreground = foreground;
      _restart();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _epoch++;
    _controller.dispose();
    _index.dispose();
    super.dispose();
  }

  void _restart() {
    _timer?.cancel();
    _timer = null;
    _epoch++;
    if (widget.count < 2 || !_visible || !_foreground || _dragging) return;
    _timer = Timer(secondaryAdInterval, () => unawaited(_advance()));
  }

  /// Slides to the next advertisement whose picture is ready, so a blank one
  /// never slides in. When none can be loaded the current one stays.
  Future<void> _advance() async {
    final epoch = _epoch;
    final count = widget.count;
    if (!_controller.hasClients) return _restart();
    final from = _controller.page!.round();
    for (var step = 1; step < count; step++) {
      final ready = await _precache((from + step) % count);
      if (!mounted || epoch != _epoch) return;
      if (!ready) continue;
      if (YcMotion.reduced(context)) {
        _controller.jumpToPage(from + step);
      } else {
        unawaited(_controller.animateToPage(
          from + step,
          duration: _slide,
          curve: Curves.easeInOutCubic,
        ));
      }
      break;
    }
    _restart();
  }

  Future<bool> _precache(int index) async {
    final url = widget.adAt(index)?.imageUrl;
    if (url == null) return true; // the invitation is readable without one
    var loaded = true;
    await precacheImage(
      YcNetworkImage.provider(url, cacheWidth: _cacheWidth),
      context,
      onError: (_, __) => loaded = false,
    );
    return loaded;
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _dragging = true;
      _restart();
    } else if (notification is ScrollEndNotification && _dragging) {
      _dragging = false;
      _restart();
    }
    // Home's own scroll listeners are not concerned by sideways swipes.
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.count;
    return RepaintBoundary(
      child: LayoutBuilder(builder: (context, constraints) {
        final width = constraints.maxWidth;
        _cacheWidth = YcNetworkImage.decodeWidth(context, width);
        return SizedBox(
          // Its text needs a little more room than a picture.
          height: widget.invitation == null
              ? secondaryAdHeight(width)
              : ProximityBannerCard.heightOf(context),
          child: count == 1
              ? _page(0)
              : Stack(
                  fit: StackFit.expand,
                  clipBehavior: Clip.none,
                  children: [
                    // Half a gap wider on each side: the advertisement at rest
                    // is exactly as wide as the cards around it, and a gap
                    // shows between two of them while they slide.
                    Positioned(
                      top: 0,
                      bottom: 0,
                      left: -_gap / 2,
                      right: -_gap / 2,
                      child: NotificationListener<ScrollNotification>(
                        onNotification: _onScroll,
                        child: PageView.builder(
                          key: const Key('secondary-ads'),
                          controller: _controller,
                          onPageChanged: (page) => _index.value = page % count,
                          itemBuilder: (context, page) => Padding(
                            padding:
                                const EdgeInsets.symmetric(horizontal: _gap / 2),
                            child: _page(page % count),
                          ),
                        ),
                      ),
                    ),
                    PositionedDirectional(
                      start: 0,
                      end: 0,
                      bottom: 6,
                      child: IgnorePointer(
                        child: Center(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: .38),
                              borderRadius: BorderRadius.circular(YcRadius.pill),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 4),
                              child: ValueListenableBuilder<int>(
                                valueListenable: _index,
                                builder: (context, index, _) => YcPageDots(
                                  count: count,
                                  index: index,
                                  activeColor: Colors.white,
                                  inactiveColor:
                                      Colors.white.withValues(alpha: .55),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
        );
      }),
    );
  }

  Widget _page(int index) {
    final ad = widget.adAt(index);
    if (ad != null) return _card(ad);
    final invitation = widget.invitation!;
    return ProximityBannerCard(
      key: const Key('proximity-invitation'),
      banner: invitation,
      background: switch (invitation.imageUrl) {
        null => null,
        final url => YcNetworkImage(
            url,
            fit: BoxFit.cover,
            cacheWidth: _cacheWidth,
            fadeIn: false,
          ),
      },
      onTap: widget.onActivate,
    );
  }

  Widget _card(HomeAd ad) {
    final colors = YcColors.of(context);
    // If the picture cannot be shown, its title says what it was about.
    final fallback = ColoredBox(
      color: colors.brandTint,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: YcSpace.md),
          child: Text(
            ad.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: YcType.item(context)?.copyWith(color: colors.brand),
          ),
        ),
      ),
    );
    final radius = BorderRadius.circular(_radius);
    return Semantics(
      button: ad.isTappable,
      image: true,
      label: ad.title,
      excludeSemantics: true,
      onTap: ad.isTappable ? () => widget.onOpen(ad) : null,
      child: Material(
        color: colors.brandTint,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            YcNetworkImage(
              ad.imageUrl,
              fit: BoxFit.cover,
              cacheWidth: _cacheWidth,
              fadeIn: false,
              error: fallback,
            ),
            if (ad.isTappable)
              Material(
                type: MaterialType.transparency,
                child: InkWell(onTap: () => widget.onOpen(ad)),
              ),
          ],
        ),
      ),
    );
  }
}
