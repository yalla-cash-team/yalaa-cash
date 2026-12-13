import 'package:equatable/equatable.dart';
import 'package:yalla_cash_core/src/core/failure.dart';
import 'package:yalla_cash_core/src/discovery.dart' show DiscoveryUrlResolver;

/// Notifications near participating stores ("تنبيهات المتاجر القريبة").
///
/// The phone itself decides when to notify; the server only publishes what it
/// may show and never receives the customer's position.

String _str(Object? value, String field) => value is String
    ? value
    : throw YallaCashFailure(
        code: 'invalid_response',
        message: 'استجابة الخادم غير متوقعة.',
        details: 'proximity: $field',
      );

/// The invitation shown first in the secondary Home carousel.
class ProximityBanner extends Equatable {
  const ProximityBanner({
    required this.title,
    required this.description,
    required this.buttonLabel,
    this.imageUrl,
  });

  factory ProximityBanner.fromJson(
    Map<String, Object?> json,
    DiscoveryUrlResolver resolveUrl,
  ) =>
      ProximityBanner(
        title: _str(json['title'], 'banner.title'),
        description: _str(json['description'], 'banner.description'),
        buttonLabel: _str(json['buttonLabel'], 'banner.buttonLabel'),
        imageUrl: resolveUrl(json['imageUrl']),
      );

  final String title;
  final String description;
  final String buttonLabel;

  /// Background picture; null draws the plain brand banner.
  final String? imageUrl;

  @override
  List<Object?> get props => [title, description, buttonLabel, imageUrl];
}

/// What the app's screens need. The stores and their texts are read by the
/// Android part itself, which also runs without the app's interface.
class ProximityConfig extends Equatable {
  const ProximityConfig({required this.enabled, this.banner});

  static const disabled = ProximityConfig(enabled: false);

  factory ProximityConfig.fromJson(
    Map<String, Object?> json,
    DiscoveryUrlResolver resolveUrl,
  ) {
    if (json['enabled'] != true) return disabled;
    final banner = json['banner'];
    return ProximityConfig(
      enabled: true,
      banner: banner is Map
          ? ProximityBanner.fromJson(banner.cast<String, Object?>(), resolveUrl)
          : null,
    );
  }

  /// False while the administrator switched nearby stores off.
  final bool enabled;
  final ProximityBanner? banner;

  @override
  List<Object?> get props => [enabled, banner];
}

/// The activation banner as the admin manages it. Its action is fixed (the
/// notification settings in the app), so there is no destination here.
class AdminProximityBanner extends Equatable {
  const AdminProximityBanner({
    required this.title,
    required this.description,
    required this.buttonLabel,
    this.isActive = false,
    this.imageUrl,
    this.hiddenReason,
  });

  factory AdminProximityBanner.fromJson(
    Map<String, Object?> json,
    DiscoveryUrlResolver resolveUrl,
  ) =>
      AdminProximityBanner(
        isActive: json['isActive'] == true,
        title: _str(json['title'], 'banner.title'),
        description: _str(json['description'], 'banner.description'),
        buttonLabel: _str(json['buttonLabel'], 'banner.buttonLabel'),
        imageUrl: resolveUrl(json['imageUrl']),
        hiddenReason: json['hiddenReason'] as String?,
      );

  final bool isActive;
  final String title;
  final String description;
  final String buttonLabel;
  final String? imageUrl;

  /// `inactive`, `feature_disabled`, `carousel_disabled`, or null when
  /// customers can see it.
  final String? hiddenReason;

  Map<String, Object?> toJson() => {
        'isActive': isActive,
        'title': title,
        'description': description,
        'buttonLabel': buttonLabel,
      };

  @override
  List<Object?> get props =>
      [isActive, title, description, buttonLabel, imageUrl, hiddenReason];
}

/// The notification of one store as the admin manages it.
class StoreProximityAlert extends Equatable {
  const StoreProximityAlert({
    required this.storeId,
    this.isEnabled = false,
    this.title = '',
    this.body = '',
    this.offerId,
    this.offerTitle,
    this.hiddenReason,
  });

  factory StoreProximityAlert.fromJson(Map<String, Object?> json) =>
      StoreProximityAlert(
        storeId: _str(json['storeId'], 'alert.storeId'),
        isEnabled: json['isEnabled'] == true,
        title: json['title'] as String? ?? '',
        body: json['body'] as String? ?? '',
        offerId: json['offerId'] as String?,
        offerTitle: json['offerTitle'] as String?,
        hiddenReason: json['hiddenReason'] as String?,
      );

  final String storeId;
  final bool isEnabled;
  final String title;
  final String body;

  /// The offer the text is about: the notification stops when it ends.
  final String? offerId;
  final String? offerTitle;

  /// `inactive`, `store_unavailable`, `no_coordinates`, `offer_unavailable`,
  /// `feature_disabled`, or null when customers are notified.
  final String? hiddenReason;

  Map<String, Object?> toJson() => {
        'isEnabled': isEnabled,
        'title': title,
        'body': body,
        'offerId': offerId,
      };

  @override
  List<Object?> get props =>
      [storeId, isEnabled, title, body, offerId, offerTitle, hiddenReason];
}

/// The notification naming several stores at once, as the admin manages it.
/// The phone fills in [proximityStoresPlaceholder] and
/// [proximityCountPlaceholder]; the server (combined-template.ts) and the
/// phone (ProximityRules.kt) follow the same rules as this file.
class AdminProximityCombined extends Equatable {
  const AdminProximityCombined({
    required this.title,
    required this.body,
    this.isDefault = false,
  });

  factory AdminProximityCombined.fromJson(Map<String, Object?> json) =>
      AdminProximityCombined(
        title: _str(json['title'], 'combined.title'),
        body: _str(json['body'], 'combined.body'),
        isDefault: json['isDefault'] == true,
      );

  /// The built-in text, used until an admin saves another one.
  static const defaults = AdminProximityCombined(
    title: '$proximityCountPlaceholder بالقرب منك',
    body: '$proximityStoresPlaceholder. اضغط لتشوف المتاجر والعروض القريبة.',
    isDefault: true,
  );

  final String title;
  final String body;

  /// True while no admin text was saved.
  final bool isDefault;

  Map<String, Object?> toJson() => {'title': title, 'body': body};

  @override
  List<Object?> get props => [title, body, isDefault];
}

/// Up to four store names joined with "، ", then " وغيرها".
const proximityStoresPlaceholder = '{stores}';

/// "متجران", "3 متاجر" or "11 متجراً".
const proximityCountPlaceholder = '{count}';

/// The counted noun for [count] stores, as [proximityCountPlaceholder] shows.
String proximityCountLabel(int count) => switch (count) {
      2 => 'متجران',
      >= 3 && <= 10 => '$count متاجر',
      _ => '$count متجراً',
    };

/// Why the admin cannot save this text, in Arabic, or null. Same rules as
/// the server; it also refuses lengths the server refuses.
String? proximityCombinedProblem(String title, String body) {
  String clean(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final t = clean(title);
  final b = clean(body);
  if (t.length < 2) return 'اكتب عنوان الإشعار.';
  if (b.length < 2) return 'اكتب نص الإشعار.';
  if (t.length > 80) return 'العنوان أطول من 80 حرفاً.';
  if (b.length > 240) return 'النص أطول من 240 حرفاً.';
  for (final text in [t, b]) {
    final rest = text
        .replaceAll(proximityStoresPlaceholder, '')
        .replaceAll(proximityCountPlaceholder, '');
    if (rest.contains('{') || rest.contains('}')) {
      return 'المتغيرات المسموحة فقط: {stores} و {count}، بدون مسافات '
          'داخل الأقواس.';
    }
  }
  if (!t.contains(proximityStoresPlaceholder) &&
      !b.contains(proximityStoresPlaceholder)) {
    return 'أضف {stores} إلى العنوان أو النص ليعرف العميل أي المتاجر قريبة.';
  }
  return null;
}

/// The title and text a phone shows for [storeNames], exactly as
/// ProximityRules.kt renders them. One pass: a name is never read as a
/// placeholder.
({String title, String body}) renderProximityCombined(
  AdminProximityCombined text,
  List<String> storeNames,
) {
  final names =
      storeNames.take(4).join('، ') + (storeNames.length > 4 ? ' وغيرها' : '');
  final values = {
    proximityStoresPlaceholder: names,
    proximityCountPlaceholder: proximityCountLabel(storeNames.length),
  };
  String fill(String template) {
    final out = StringBuffer();
    var i = 0;
    while (i < template.length) {
      final key =
          values.keys.where((key) => template.startsWith(key, i)).firstOrNull;
      if (key == null) {
        out.write(template[i]);
        i++;
      } else {
        out.write(values[key]);
        i += key.length;
      }
    }
    return out.toString().trim();
  }

  return (title: fill(text.title), body: fill(text.body));
}
