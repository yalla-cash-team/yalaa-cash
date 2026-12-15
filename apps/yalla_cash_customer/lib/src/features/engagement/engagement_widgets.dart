import 'dart:async';

import 'package:flutter/material.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_customer/src/features/engagement/customer_engagement.dart';
import 'package:yalla_cash_customer/src/ui/components.dart';
import 'package:yalla_cash_customer/src/ui/premium.dart';
import 'package:yalla_cash_customer/src/ui/tokens.dart';

// ---------------------------------------------------------------------------
// Store ratings and "offers for you". Both appear only when the server's
// feature flag is on; older servers and the offline demo show nothing new.
// ---------------------------------------------------------------------------

/// The store's rating, and the customer's own stars once they have bought
/// from the store (the server decides; one rating per customer per store,
/// changing it replaces the old one).
class StoreRatingCard extends StatefulWidget {
  const StoreRatingCard({required this.storeId, super.key});

  final String storeId;

  @override
  State<StoreRatingCard> createState() => _StoreRatingCardState();
}

class _StoreRatingCardState extends State<StoreRatingCard> {
  StoreRatingInfo? _info;
  bool _loading = false;
  bool _saving = false;
  CustomerEngagement? _engagement;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final engagement = CustomerEngagementScope.maybeOf(context);
    final enabled = engagement?.flags.storeRatings ?? false;
    if (engagement != _engagement) _engagement = engagement;
    if (enabled && _info == null && !_loading) unawaited(_load());
  }

  Future<void> _load() async {
    final engagement = _engagement;
    if (engagement == null) return;
    _loading = true;
    try {
      final info = await engagement.api.storeRating(widget.storeId);
      if (mounted) setState(() => _info = info);
    } on Object {
      // Ratings are optional: the store page works without them.
    } finally {
      _loading = false;
    }
  }

  Future<void> _rate(int stars) async {
    final engagement = _engagement;
    if (engagement == null || _saving) return;
    setState(() => _saving = true);
    try {
      final info = await engagement.api.rateStore(widget.storeId, stars);
      if (!mounted) return;
      setState(() => _info = info);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('شكراً! تم حفظ تقييمك.')),
      );
    } on Object catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(isForbidden(e)
            ? 'يمكنك تقييم المحل فقط بعد الشراء منه.'
            : 'تعذر حفظ التقييم. حاول مرة أخرى.'),
      ));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled =
        CustomerEngagementScope.maybeOf(context)?.flags.storeRatings ?? false;
    final info = _info;
    if (!enabled || info == null || !info.enabled) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    final average = info.average;
    return Container(
      key: const Key('store-rating-card'),
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: YcSurface.of(context).decoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(Icons.star_rounded, color: Colors.amber.shade700),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                info.count == 0 || average == null
                    ? 'لا توجد تقييمات لهذا المحل بعد'
                    : '${average.toStringAsFixed(1)} من 5 · ${formatNumber(info.count)} تقييم',
                key: const Key('store-rating-summary'),
                style: YcType.item(context),
              ),
            ),
          ]),
          const SizedBox(height: 10),
          if (info.canRate) ...[
            Text(
              info.myRating == null ? 'ما رأيك في هذا المحل؟' : 'تقييمك (يمكنك تغييره)',
              style: YcType.body(context),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                for (var i = 1; i <= 5; i++)
                  IconButton(
                    key: Key('rate-star-$i'),
                    tooltip: '$i من 5',
                    onPressed: _saving ? null : () => _rate(i),
                    icon: Icon(
                      i <= (info.myRating ?? 0)
                          ? Icons.star_rounded
                          : Icons.star_outline_rounded,
                      color: i <= (info.myRating ?? 0)
                          ? Colors.amber.shade700
                          : scheme.outline,
                      size: 30,
                    ),
                  ),
              ],
            ),
          ] else
            Text(
              'يمكنك تقييم المحل بعد الشراء منه.',
              key: const Key('store-rating-locked'),
              style: YcType.meta(context),
            ),
        ],
      ),
    );
  }
}

/// A short horizontal list of existing offers the server picked for this
/// customer (stores they bought from, their city or governorate).
class ForYouOffersSection extends StatefulWidget {
  const ForYouOffersSection({required this.onOpenStore, super.key});

  /// Opens the store page for an offer's store.
  final ValueChanged<String> onOpenStore;

  @override
  State<ForYouOffersSection> createState() => _ForYouOffersSectionState();
}

class _ForYouOffersSectionState extends State<ForYouOffersSection> {
  ForYouOffers? _offers;
  bool _loading = false;
  CustomerEngagement? _engagement;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final engagement = CustomerEngagementScope.maybeOf(context);
    if (engagement != _engagement) {
      _engagement = engagement;
      _offers = null;
    }
    final enabled = engagement?.flags.personalizedOffers ?? false;
    if (enabled && _offers == null && !_loading) unawaited(_load());
  }

  Future<void> _load() async {
    final engagement = _engagement;
    if (engagement == null) return;
    _loading = true;
    try {
      final offers = await engagement.api.forYou();
      if (mounted) setState(() => _offers = offers);
    } on Object {
      // Optional section: hidden when it cannot load.
    } finally {
      _loading = false;
    }
  }

  static String _reason(String reason) => switch (reason) {
        'purchased_store' => 'من محل اشتريت منه',
        'your_city' => 'في مدينتك',
        'your_governorate' => 'في محافظتك',
        _ => 'عرض مميز',
      };

  void _open(ForYouOffer item) {
    _engagement?.track('offer_view', offerId: item.offer.id);
    widget.onOpenStore(item.offer.storeId);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = CustomerEngagementScope.maybeOf(context)
            ?.flags
            .personalizedOffers ??
        false;
    final offers = _offers;
    if (!enabled || offers == null || !offers.enabled || offers.items.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      key: const Key('for-you-section'),
      padding: const EdgeInsets.only(top: YcSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const YcSectionHeader('عروض لك'),
          const SizedBox(height: YcSpace.sm),
          SizedBox(
            height: 150,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: offers.items.length,
              separatorBuilder: (_, __) => const SizedBox(width: YcSpace.sm),
              itemBuilder: (context, i) {
                final item = offers.items[i];
                return _ForYouCard(
                  key: Key('for-you-${item.offer.id}'),
                  item: item,
                  reason: _reason(item.reason),
                  onTap: () => _open(item),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ForYouCard extends StatelessWidget {
  const _ForYouCard({
    required this.item,
    required this.reason,
    required this.onTap,
    super.key,
  });

  final ForYouOffer item;
  final String reason;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = item.offer.discountLabel?.trim() ?? '';
    return SizedBox(
      width: 230,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(YcRadius.lg),
          onTap: onTap,
          child: Ink(
            decoration: YcSurface.of(context).decoration(),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Icon(Icons.storefront_rounded,
                      size: 20, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      item.storeName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: YcType.meta(context),
                    ),
                  ),
                ]),
                const SizedBox(height: 8),
                Text(
                  item.offer.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: YcType.item(context),
                ),
                const Spacer(),
                Row(children: [
                  if (label.isNotEmpty)
                    Flexible(child: YcChip(label: label, tone: YcTone.warning)),
                  if (label.isNotEmpty) const SizedBox(width: 6),
                  Flexible(child: YcChip(label: reason)),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
