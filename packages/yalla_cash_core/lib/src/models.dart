import 'dart:math' as math;

enum AuthMethod { facebook, gmail, phone }

enum CashRequestStatus { pending, settled, rejected }

enum RedemptionStatus { pending, fulfilled, rejected }

class Customer {
  const Customer({
    required this.id,
    required this.name,
    required this.governorate,
    required this.pointsBalance,
    required this.createdAt,
    this.phone,
    this.governorateId,
    this.cityId,
    this.authMethod = AuthMethod.phone,
    this.contactPhone,
    this.needsContactPhone = false,
  });

  final String id;
  final String name;
  final String? phone;

  /// WhatsApp number typed by the customer ("+963…"); not verified and not a
  /// sign-in identity.
  final String? contactPhone;

  /// The server keeps contact numbers and this customer has none yet. False
  /// with an older server, so nobody is asked for a number it cannot save.
  final bool needsContactPhone;
  final String? governorateId;

  /// The city chosen inside [governorateId]; null until the customer picks one.
  final String? cityId;
  final AuthMethod authMethod;
  final String governorate;
  final int pointsBalance;
  final DateTime createdAt;

  Customer copyWith({
    int? pointsBalance,
    String? governorateId,
    String? governorate,
    String? cityId,
    bool clearCity = false,
    String? contactPhone,
  }) =>
      Customer(
        id: id,
        name: name,
        phone: phone,
        authMethod: authMethod,
        governorate: governorate ?? this.governorate,
        governorateId: governorateId ?? this.governorateId,
        cityId: clearCity ? null : (cityId ?? this.cityId),
        pointsBalance: pointsBalance ?? this.pointsBalance,
        createdAt: createdAt,
        contactPhone: contactPhone ?? this.contactPhone,
        needsContactPhone: contactPhone == null && needsContactPhone,
      );
}

/// A city inside one governorate. Unique by (governorateId, nameAr).
class City {
  const City({
    required this.id,
    required this.governorateId,
    required this.nameAr,
    this.isActive = true,
    this.displayOrder = 0,
  });

  final String id;
  final String governorateId;
  final String nameAr;
  final bool isActive;
  final int displayOrder;

  City copyWith({String? nameAr, bool? isActive, int? displayOrder}) => City(
        id: id,
        governorateId: governorateId,
        nameAr: nameAr ?? this.nameAr,
        isActive: isActive ?? this.isActive,
        displayOrder: displayOrder ?? this.displayOrder,
      );
}

class Governorate {
  const Governorate({
    required this.id,
    required this.nameAr,
    required this.isActive,
    required this.displayOrder,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String nameAr;
  final bool isActive;
  final int displayOrder;
  final DateTime createdAt;
  final DateTime updatedAt;

  Governorate copyWith({String? nameAr, bool? isActive, int? displayOrder}) =>
      Governorate(
        id: id,
        nameAr: nameAr ?? this.nameAr,
        isActive: isActive ?? this.isActive,
        displayOrder: displayOrder ?? this.displayOrder,
        createdAt: createdAt,
        updatedAt: updatedAt,
      );
}

class Banner {
  const Banner({
    required this.id,
    required this.title,
    required this.imageUrl,
    this.subtitle,
    this.targetUrl,
    this.placement = 'home',
    this.style = 'promo',
    this.isActive = true,
    this.displayOrder = 0,
    this.governorateId,
    this.startsAt,
    this.endsAt,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String title;
  final String? subtitle;
  final String imageUrl;
  final String? targetUrl;
  final String placement;
  final String style;
  final bool isActive;
  final int displayOrder;
  final String? governorateId;
  final DateTime? startsAt;
  final DateTime? endsAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  Banner copyWith({
    String? title,
    String? subtitle,
    String? imageUrl,
    String? targetUrl,
    String? placement,
    String? style,
    bool? isActive,
    int? displayOrder,
    String? governorateId,
    DateTime? startsAt,
    DateTime? endsAt,
  }) =>
      Banner(
        id: id,
        title: title ?? this.title,
        subtitle: subtitle ?? this.subtitle,
        imageUrl: imageUrl ?? this.imageUrl,
        targetUrl: targetUrl ?? this.targetUrl,
        placement: placement ?? this.placement,
        style: style ?? this.style,
        isActive: isActive ?? this.isActive,
        displayOrder: displayOrder ?? this.displayOrder,
        governorateId: governorateId ?? this.governorateId,
        startsAt: startsAt ?? this.startsAt,
        endsAt: endsAt ?? this.endsAt,
        createdAt: createdAt,
        updatedAt: updatedAt,
      );
}

/// One admin push broadcast and its delivery result, as recorded by the server.
class NotificationBroadcast {
  const NotificationBroadcast({
    required this.id,
    required this.title,
    required this.body,
    required this.status,
    required this.recipientCount,
    required this.sentCount,
    required this.failedCount,
    this.createdAt,
  });

  final String id;
  final String title;
  final String body;

  /// One of PENDING, SENT, PARTIAL or FAILED.
  final String status;
  final int recipientCount;
  final int sentCount;
  final int failedCount;
  final DateTime? createdAt;
}

/// Outcome of a share-reward claim as decided by the server.
class ShareRewardResult {
  const ShareRewardResult({
    required this.status,
    required this.pointsAwarded,
    required this.pointsBalance,
  });

  /// One of 'granted', 'already_claimed' or 'disabled'.
  final String status;
  final int pointsAwarded;
  final int pointsBalance;

  bool get granted => status == 'granted';
}

/// One merchant's status for a calendar month: settled, open or none.
class MonthlyMerchantStatus {
  const MonthlyMerchantStatus({
    required this.storeId,
    required this.storeName,
    required this.status,
    required this.transactionCount,
    required this.totalSalesSyp,
    required this.commissionDueSyp,
  });

  final String storeId;
  final String storeName;
  final String status;
  final int transactionCount;
  final int totalSalesSyp;
  final int commissionDueSyp;
}

/// Preview of a monthly settlement; nothing is changed until it is confirmed.
class MonthlySettlementPreview {
  const MonthlySettlementPreview({
    required this.month,
    required this.merchants,
    required this.openMerchantCount,
    required this.totalSalesSyp,
    required this.totalCommissionSyp,
  });

  final String month;
  final List<MonthlyMerchantStatus> merchants;
  final int openMerchantCount;
  final int totalSalesSyp;
  final int totalCommissionSyp;
}

/// Result for one merchant after a monthly run.
class MonthlyMerchantOutcome {
  const MonthlyMerchantOutcome({
    required this.storeName,
    required this.status,
    required this.commissionDueSyp,
    this.error,
  });

  final String storeName;

  /// settled, skipped or failed.
  final String status;
  final int commissionDueSyp;
  final String? error;
}

class MonthlySettlementRunResult {
  const MonthlySettlementRunResult({
    required this.month,
    required this.settledCount,
    required this.skippedCount,
    required this.failedCount,
    required this.totalCommissionSyp,
    required this.merchants,
  });

  final String month;
  final int settledCount;
  final int skippedCount;
  final int failedCount;
  final int totalCommissionSyp;
  final List<MonthlyMerchantOutcome> merchants;
}

/// A stored monthly settlement, shown in the history.
class MonthlySettlementRecord {
  const MonthlySettlementRecord({
    required this.storeName,
    required this.month,
    required this.transactionCount,
    required this.totalSalesSyp,
    required this.commissionDueSyp,
    this.settledAt,
  });

  final String storeName;
  final String month;
  final int transactionCount;
  final int totalSalesSyp;
  final int commissionDueSyp;
  final DateTime? settledAt;
}

/// A logo image picked by an admin, validated server-side as well.
class StoreLogoUpload {
  const StoreLogoUpload({required this.bytes, required this.contentType});

  final List<int> bytes;

  /// One of image/png, image/jpeg or image/webp.
  final String contentType;
}

/// A store's real GPS position in degrees (WGS84). Always a complete pair.
class StoreCoordinates {
  const StoreCoordinates(this.latitude, this.longitude);

  final double latitude;
  final double longitude;

  /// Null unless both values are present and valid.
  static StoreCoordinates? fromPair(double? latitude, double? longitude) {
    if (latitude == null || longitude == null) return null;
    final value = StoreCoordinates(latitude, longitude);
    return value.isValid ? value : null;
  }

  /// Reads "35.930000, 36.630000" as copied from a maps app. Null when the
  /// text is anything else.
  static StoreCoordinates? tryParse(String text) {
    final match = _pair.firstMatch(text.trim());
    if (match == null) return null;
    return fromPair(
        double.tryParse(match.group(1)!), double.tryParse(match.group(2)!));
  }

  static final _pair =
      RegExp(r'^\(?\s*(-?\d+(?:\.\d+)?)\s*[,،\s]\s*(-?\d+(?:\.\d+)?)\s*\)?$');

  /// Inside the real ranges, and not the (0, 0) of an empty location.
  bool get isValid =>
      latitude.abs() <= 90 &&
      longitude.abs() <= 180 &&
      !(latitude == 0 && longitude == 0);

  /// Straight-line distance in kilometres.
  double distanceKmTo(StoreCoordinates other) {
    double radians(double degrees) => degrees * math.pi / 180;
    final dLat = radians(other.latitude - latitude);
    final dLng = radians(other.longitude - longitude);
    final a = math.pow(math.sin(dLat / 2), 2) +
        math.cos(radians(latitude)) *
            math.cos(radians(other.latitude)) *
            math.pow(math.sin(dLng / 2), 2);
    return 6371 * 2 * math.asin(math.min(1, math.sqrt(a)));
  }

  @override
  bool operator ==(Object other) =>
      other is StoreCoordinates &&
      other.latitude == latitude &&
      other.longitude == longitude;

  @override
  int get hashCode => Object.hash(latitude, longitude);

  @override
  String toString() => '$latitude, $longitude';
}

class PartnerStore {
  const PartnerStore({
    required this.id,
    required this.name,
    required this.category,
    required this.commissionRate,
    required this.description,
    required this.location,
    required this.iconSeed,
    required this.governorateId,
    this.cityId,
    this.displayOrder = 0,
    this.isActive = true,
    this.logoUrl,
    this.coordinates,
  });

  final String id;
  final String name;
  final String category;
  final double commissionRate;
  final String description;
  final String location;
  final int iconSeed;
  final String governorateId;

  /// The store's city (inside [governorateId]); null only for legacy stores
  /// whose free-text city could not be matched.
  final String? cityId;

  /// 1-based position among the city's active stores; 0 when inactive.
  /// When sent to the server, a value <= 0 means "put it last".
  final int displayOrder;
  final bool isActive;

  /// Absolute URL of the uploaded logo, or null when the store has none.
  final String? logoUrl;

  /// Verified GPS position, or null when none was entered. Changed only with
  /// `setStoreCoordinates`; saving the store's other fields never touches it.
  final StoreCoordinates? coordinates;

  /// The same store at [coordinates]; null removes the position.
  PartnerStore withCoordinates(StoreCoordinates? coordinates) => PartnerStore(
        id: id,
        name: name,
        category: category,
        commissionRate: commissionRate,
        description: description,
        location: location,
        iconSeed: iconSeed,
        governorateId: governorateId,
        cityId: cityId,
        displayOrder: displayOrder,
        isActive: isActive,
        logoUrl: logoUrl,
        coordinates: coordinates,
      );

  PartnerStore copyWith({
    String? name,
    String? category,
    double? commissionRate,
    String? description,
    String? location,
    int? iconSeed,
    String? governorateId,
    String? cityId,
    int? displayOrder,
    bool? isActive,
  }) =>
      PartnerStore(
        id: id,
        logoUrl: logoUrl,
        coordinates: coordinates,
        cityId: cityId ?? this.cityId,
        displayOrder: displayOrder ?? this.displayOrder,
        name: name ?? this.name,
        category: category ?? this.category,
        commissionRate: commissionRate ?? this.commissionRate,
        description: description ?? this.description,
        location: location ?? this.location,
        iconSeed: iconSeed ?? this.iconSeed,
        governorateId: governorateId ?? this.governorateId,
        isActive: isActive ?? this.isActive,
      );
}

class LoyaltyTransaction {
  const LoyaltyTransaction({
    required this.id,
    required this.storeId,
    required this.storeName,
    required this.customerId,
    required this.amountSyp,
    required this.commissionRateSnapshot,
    required this.commissionAmountSyp,
    required this.platformRevenueSyp,
    required this.customerShareSyp,
    required this.customerPointsEarned,
    required this.createdAt,
    this.customerName,
  });

  final String id;
  final String storeId;
  final String storeName;
  final String customerId;
  final String? customerName;
  final int amountSyp;
  final double commissionRateSnapshot;
  final int commissionAmountSyp;
  final int platformRevenueSyp;
  final int customerShareSyp;
  final int customerPointsEarned;
  final DateTime createdAt;
}

class DigitalProduct {
  const DigitalProduct({
    required this.id,
    required this.name,
    required this.costInPoints,
    required this.iconSeed,
    this.requiresPhoneNumber = false,
    this.isActive = true,
    this.imageUrl,
  });

  final String id;
  final String name;
  final int costInPoints;
  final int iconSeed;
  final bool requiresPhoneNumber;
  final bool isActive;

  /// Absolute image URL, or null when the product has no image.
  final String? imageUrl;

  DigitalProduct copyWith({
    String? name,
    int? costInPoints,
    int? iconSeed,
    bool? requiresPhoneNumber,
    bool? isActive,
  }) =>
      DigitalProduct(
        id: id,
        imageUrl: imageUrl,
        name: name ?? this.name,
        costInPoints: costInPoints ?? this.costInPoints,
        iconSeed: iconSeed ?? this.iconSeed,
        requiresPhoneNumber: requiresPhoneNumber ?? this.requiresPhoneNumber,
        isActive: isActive ?? this.isActive,
      );
}

class CashRedemptionRequest {
  const CashRedemptionRequest({
    required this.id,
    required this.customerId,
    required this.pointsRequested,
    required this.cashValueSyp,
    required this.status,
    required this.createdAt,
    this.settledAt,
  });

  final String id;
  final String customerId;
  final int pointsRequested;
  final int cashValueSyp;
  final CashRequestStatus status;
  final DateTime createdAt;
  final DateTime? settledAt;
}

class ProductRedemption {
  const ProductRedemption({
    required this.id,
    required this.customerId,
    required this.productId,
    required this.pointsCostSnapshot,
    required this.status,
    required this.createdAt,
    this.customerName,
    this.customerPhone,
    this.productName,
    this.phoneNumber,
    this.fulfilledAt,
  });

  final String id;
  final String customerId;
  final String? customerName;
  final String? customerPhone;
  final String productId;
  final String? productName;
  final int pointsCostSnapshot;
  final String? phoneNumber;
  final RedemptionStatus status;
  final DateTime createdAt;
  final DateTime? fulfilledAt;
}

class MerchantAccount {
  const MerchantAccount({
    required this.id,
    required this.storeId,
    required this.email,
    required this.demoPassword,
    this.deviceCount = 0,
    this.role = 'owner',
    this.displayLabel,
    this.isActive = true,
  });

  final String id;
  final String storeId;
  final String email;

  /// Demo-only. Production credentials must never be stored in the client.
  final String demoPassword;
  final int deviceCount;

  /// owner, cashier or employee. Older servers send nothing: owner.
  final String role;
  final String? displayLabel;
  final bool isActive;
}
