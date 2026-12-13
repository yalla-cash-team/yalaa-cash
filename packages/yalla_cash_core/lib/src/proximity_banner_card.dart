import 'package:flutter/material.dart';
import 'package:yalla_cash_core/src/proximity.dart';
import 'package:yalla_cash_core/src/theme.dart';

/// The activation banner of nearby-store notifications. The customer app and
/// the Admin preview draw this same widget, so the preview is what customers
/// get.
class ProximityBannerCard extends StatelessWidget {
  const ProximityBannerCard({
    required this.banner,
    this.background,
    this.onTap,
    super.key,
  });

  final ProximityBanner banner;

  /// The admin's picture. Without one the plain brand banner is drawn.
  final Widget? background;
  final VoidCallback? onTap;

  /// Larger system text makes the banner taller, up to this factor.
  static const double _maxTextScale = 1.3;

  static double heightOf(BuildContext context) =>
      120 * MediaQuery.textScalerOf(context).scale(1).clamp(1, _maxTextScale);

  @override
  Widget build(BuildContext context) {
    final picture = background;
    return Semantics(
      button: onTap != null,
      label: '${banner.title}. ${banner.description} ${banner.buttonLabel}',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: YallaColors.navy,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (picture != null) picture,
            // White text stays readable on any picture.
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: AlignmentDirectional.centerStart,
                  end: AlignmentDirectional.centerEnd,
                  colors: picture == null
                      ? const [YallaColors.navy, YallaColors.primaryStrong]
                      : const [Color(0xD9061B2B), Color(0x99061B2B)],
                ),
              ),
            ),
            Padding(
              // The lower edge is kept free for the carousel's page dots.
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: _maxTextScale,
                child: _content(),
              ),
            ),
            if (onTap != null)
              Material(
                type: MaterialType.transparency,
                child: InkWell(onTap: onTap),
              ),
          ],
        ),
      ),
    );
  }

  Widget _content() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  banner.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14.5,
                    height: 1.3,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 90),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        banner.buttonLabel,
                        maxLines: 1,
                        style: const TextStyle(
                          color: YallaColors.navy,
                          fontSize: 12.5,
                          height: 1.3,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            banner.description,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                color: Colors.white, fontSize: 12, height: 1.35),
          ),
        ],
      );
}
