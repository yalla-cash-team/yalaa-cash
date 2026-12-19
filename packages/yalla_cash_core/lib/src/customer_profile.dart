/// The Admin customer profile: read-only views of one customer's stored
/// records (GET /admin/customers/:id, /transactions, /points-ledger).
library;

import 'package:yalla_cash_core/src/models.dart';

DateTime? _date(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toLocal() : null;

int _int(Object? value) => value is num ? value.toInt() : 0;

int? _intOrNull(Object? value) => value is num ? value.toInt() : null;

double? _doubleOrNull(Object? value) => value is num ? value.toDouble() : null;

String? _str(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

Map<String, Object?> _map(Object? value) =>
    value is Map ? value.cast<String, Object?>() : const {};

AuthMethod _authMethod(Object? value) => switch (value) {
      'facebook' => AuthMethod.facebook,
      'google' || 'gmail' => AuthMethod.gmail,
      _ => AuthMethod.phone,
    };

/// Where the newest recorded action came from.
enum CustomerActivitySource {
  purchase,
  points,
  cashRequest,
  productRequest,
  session,
  unknown;

  static CustomerActivitySource parse(Object? value) => switch (value) {
        'purchase' => purchase,
        'points' => points,
        'cash_request' => cashRequest,
        'product_request' => productRequest,
        'session' => session,
        _ => unknown,
      };
}

class CustomerStoreSummary {
  const CustomerStoreSummary({
    required this.storeId,
    required this.storeName,
    required this.transactionCount,
    required this.totalAmountSyp,
    required this.pointsEarned,
    this.lastPurchaseAt,
  });

  factory CustomerStoreSummary.fromJson(Map<String, Object?> json) =>
      CustomerStoreSummary(
        storeId: json['storeId'] as String? ?? '',
        storeName: json['storeName'] as String? ?? '',
        transactionCount: _int(json['transactionCount']),
        totalAmountSyp: _int(json['totalAmountSyp']),
        pointsEarned: _int(json['pointsEarned']),
        lastPurchaseAt: _date(json['lastPurchaseAt']),
      );

  final String storeId;
  final String storeName;
  final int transactionCount;
  final int totalAmountSyp;
  final int pointsEarned;
  final DateTime? lastPurchaseAt;
}

class CustomerDeletionRecord {
  const CustomerDeletionRecord({
    required this.id,
    required this.status,
    required this.source,
    required this.requestedAt,
    this.completedAt,
  });

  factory CustomerDeletionRecord.fromJson(Map<String, Object?> json) =>
      CustomerDeletionRecord(
        id: json['id'] as String? ?? '',
        status: json['status'] as String? ?? '',
        source: json['source'] as String? ?? '',
        requestedAt: _date(json['requestedAt']) ?? DateTime(1970),
        completedAt: _date(json['completedAt']),
      );

  final String id;

  /// `REQUESTED` or `COMPLETED`.
  final String status;

  /// `IN_APP` or `ADMIN`.
  final String source;
  final DateTime requestedAt;
  final DateTime? completedAt;

  bool get isOpen => status == 'REQUESTED';
}

/// Everything GET /admin/customers/:id returns.
class AdminCustomerProfile {
  const AdminCustomerProfile({
    required this.id,
    required this.name,
    required this.authMethod,
    required this.isActive,
    required this.governorate,
    required this.createdAt,
    required this.pointsBalance,
    required this.purchaseCount,
    required this.totalPurchasesSyp,
    required this.totalPurchasePoints,
    required this.pointsEarnedFromPurchases,
    required this.shareRewardPoints,
    required this.adminGrantedPoints,
    required this.adminGrantCount,
    required this.adminDeductedPoints,
    required this.adminDeductCount,
    required this.redeemedCashPoints,
    required this.redeemedProductPoints,
    required this.pointValueChangePoints,
    required this.ledgerEntryCount,
    required this.ledgerNet,
    required this.ledgerMatchesBalance,
    required this.stores,
    required this.pendingCashRequests,
    required this.settledCashRequests,
    required this.rejectedCashRequests,
    required this.settledCashSyp,
    required this.pendingProductRedemptions,
    required this.fulfilledProductRedemptions,
    required this.rejectedProductRedemptions,
    required this.deletionRequests,
    this.phone,
    this.contactPhone,
    this.email,
    this.deletedAt,
    this.governorateName,
    this.cityId,
    this.cityName,
    this.balanceCashValueSyp,
    this.pointValueSyp,
    this.pointRemainderSyp,
    this.lastActivityAt,
    this.lastActivitySource,
    this.firstPurchaseAt,
    this.lastPurchaseAt,
  });

  factory AdminCustomerProfile.fromJson(Map<String, Object?> json) {
    final customer = _map(json['customer']);
    final balance = _map(json['balance']);
    final activity = _map(json['lastActivity']);
    final purchases = _map(json['purchases']);
    final points = _map(json['points']);
    final cash = _map(json['cashRequests']);
    final products = _map(json['productRedemptions']);
    final stores = json['stores'];
    final deletions = json['deletionRequests'];
    return AdminCustomerProfile(
      id: customer['id'] as String? ?? '',
      name: customer['name'] as String? ?? '',
      phone: _str(customer['phone']),
      contactPhone: _str(customer['contactPhone']),
      email: _str(customer['email']),
      authMethod: _authMethod(customer['authMethod']),
      isActive: customer['isActive'] != false,
      deletedAt: _date(customer['deletedAt']),
      governorate: customer['governorate'] as String? ?? '',
      governorateName: _str(customer['governorateName']),
      cityId: _str(customer['cityId']),
      cityName: _str(customer['cityName']),
      createdAt: _date(customer['createdAt']) ?? DateTime(1970),
      pointsBalance: _int(balance['points']),
      balanceCashValueSyp: _intOrNull(balance['cashValueSyp']),
      pointValueSyp: _doubleOrNull(balance['pointValueSyp']),
      pointRemainderSyp: _doubleOrNull(balance['pointRemainderSyp']),
      lastActivityAt: _date(activity['at']),
      lastActivitySource: activity.isEmpty
          ? null
          : CustomerActivitySource.parse(activity['source']),
      purchaseCount: _int(purchases['count']),
      totalPurchasesSyp: _int(purchases['totalAmountSyp']),
      totalPurchasePoints: _int(purchases['totalPointsEarned']),
      firstPurchaseAt: _date(purchases['firstAt']),
      lastPurchaseAt: _date(purchases['lastAt']),
      pointsEarnedFromPurchases: _int(points['earnedFromPurchases']),
      shareRewardPoints: _int(points['shareReward']),
      adminGrantedPoints: _int(points['adminGranted']),
      adminGrantCount: _int(points['adminGrantCount']),
      adminDeductedPoints: _int(points['adminDeducted']),
      adminDeductCount: _int(points['adminDeductCount']),
      redeemedCashPoints: _int(points['redeemedCash']),
      redeemedProductPoints: _int(points['redeemedProducts']),
      pointValueChangePoints: _int(points['pointValueChanges']),
      ledgerEntryCount: _int(points['ledgerEntries']),
      ledgerNet: _int(points['ledgerNet']),
      ledgerMatchesBalance: points['ledgerMatchesBalance'] != false,
      stores: stores is List
          ? stores
              .map((s) => CustomerStoreSummary.fromJson(_map(s)))
              .toList(growable: false)
          : const [],
      pendingCashRequests: _int(cash['pending']),
      settledCashRequests: _int(cash['settled']),
      rejectedCashRequests: _int(cash['rejected']),
      settledCashSyp: _int(cash['settledCashSyp']),
      pendingProductRedemptions: _int(products['pending']),
      fulfilledProductRedemptions: _int(products['fulfilled']),
      rejectedProductRedemptions: _int(products['rejected']),
      deletionRequests: deletions is List
          ? deletions
              .map((d) => CustomerDeletionRecord.fromJson(_map(d)))
              .toList(growable: false)
          : const [],
    );
  }

  final String id;
  final String name;
  final String? phone;

  /// Unverified WhatsApp contact number.
  final String? contactPhone;
  final String? email;
  final AuthMethod authMethod;
  final bool isActive;
  final DateTime? deletedAt;
  final String governorate;
  final String? governorateName;
  final String? cityId;
  final String? cityName;
  final DateTime createdAt;

  final int pointsBalance;

  /// The balance at today's point value (what a cash request would pay).
  final int? balanceCashValueSyp;
  final double? pointValueSyp;

  /// Earned SYP not yet converted into a whole point.
  final double? pointRemainderSyp;

  final DateTime? lastActivityAt;
  final CustomerActivitySource? lastActivitySource;

  final int purchaseCount;
  final int totalPurchasesSyp;
  final int totalPurchasePoints;
  final DateTime? firstPurchaseAt;
  final DateTime? lastPurchaseAt;

  final int pointsEarnedFromPurchases;
  final int shareRewardPoints;
  final int adminGrantedPoints;
  final int adminGrantCount;
  final int adminDeductedPoints;
  final int adminDeductCount;
  final int redeemedCashPoints;
  final int redeemedProductPoints;

  /// Net change from point-value conversions (can be negative).
  final int pointValueChangePoints;
  final int ledgerEntryCount;
  final int ledgerNet;

  /// False when the ledger does not add up to the balance (older balances).
  final bool ledgerMatchesBalance;

  final List<CustomerStoreSummary> stores;
  final int pendingCashRequests;
  final int settledCashRequests;
  final int rejectedCashRequests;
  final int settledCashSyp;
  final int pendingProductRedemptions;
  final int fulfilledProductRedemptions;
  final int rejectedProductRedemptions;
  final List<CustomerDeletionRecord> deletionRequests;

  /// Points earned by the customer's own activity (purchases, sharing).
  int get totalEarnedPoints => pointsEarnedFromPurchases + shareRewardPoints;

  /// Points spent on delivered cash and products.
  int get totalRedeemedPoints => redeemedCashPoints + redeemedProductPoints;

  CustomerDeletionRecord? get openDeletionRequest =>
      deletionRequests.where((d) => d.isOpen).firstOrNull;
}

/// One purchase registered by a store.
class CustomerPurchase {
  const CustomerPurchase({
    required this.id,
    required this.storeId,
    required this.storeName,
    required this.amountSyp,
    required this.pointsEarned,
    required this.customerShareSyp,
    required this.createdAt,
  });

  factory CustomerPurchase.fromJson(Map<String, Object?> json) =>
      CustomerPurchase(
        id: json['id'] as String? ?? '',
        storeId: json['storeId'] as String? ?? '',
        storeName: json['storeName'] as String? ?? '',
        amountSyp: _int(json['amountSyp']),
        pointsEarned: _int(json['customerPointsEarned']),
        customerShareSyp: _int(json['customerShareSyp']),
        createdAt: _date(json['createdAt']) ?? DateTime(1970),
      );

  final String id;
  final String storeId;
  final String storeName;
  final int amountSyp;
  final int pointsEarned;
  final int customerShareSyp;
  final DateTime createdAt;
}

/// The server's points ledger entry types.
enum PointsEntryKind {
  invoiceEarn('INVOICE_EARN'),
  cashReserve('CASH_RESERVE'),
  cashRelease('CASH_RELEASE'),
  cashSettle('CASH_SETTLE'),
  productReserve('PRODUCT_RESERVE'),
  productRelease('PRODUCT_RELEASE'),
  productRedeem('PRODUCT_REDEEM'),
  adminGrant('ADMIN_GRANT'),
  adminDeduct('ADMIN_DEDUCT'),
  shareReward('SHARE_REWARD'),
  pointConversion('POINT_CONVERSION'),
  unknown('');

  const PointsEntryKind(this.apiValue);

  final String apiValue;

  static PointsEntryKind parse(Object? value) => values
      .firstWhere((k) => k.apiValue == value, orElse: () => unknown);

  bool get isAdminAdjustment => this == adminGrant || this == adminDeduct;
}

/// One points movement.
class PointsLedgerItem {
  const PointsLedgerItem({
    required this.id,
    required this.kind,
    required this.pointsDelta,
    required this.balanceAfter,
    required this.createdAt,
    this.note,
    this.storeName,
    this.referenceId,
  });

  factory PointsLedgerItem.fromJson(Map<String, Object?> json) =>
      PointsLedgerItem(
        id: json['id'] as String? ?? '',
        kind: PointsEntryKind.parse(json['type']),
        pointsDelta: _int(json['pointsDelta']),
        balanceAfter: _int(json['balanceAfter']),
        note: _str(json['note']),
        storeName: _str(json['storeName']),
        referenceId: _str(json['referenceId']),
        createdAt: _date(json['createdAt']) ?? DateTime(1970),
      );

  final String id;
  final PointsEntryKind kind;
  final int pointsDelta;
  final int balanceAfter;

  /// The administrator's note (adjustments only).
  final String? note;
  final String? storeName;

  /// The cash or product request this entry belongs to, if any.
  final String? referenceId;
  final DateTime createdAt;
}

/// One page of a history list; [nextCursor] is null on the last page.
class HistoryPage<T> {
  const HistoryPage({required this.items, this.nextCursor});

  final List<T> items;
  final String? nextCursor;

  bool get hasMore => nextCursor != null;
}

/// Date filter for the history lists: [from] inclusive, [to] exclusive.
class HistoryRange {
  const HistoryRange({this.from, this.to});

  static const all = HistoryRange();

  final DateTime? from;
  final DateTime? to;

  bool get isAll => from == null && to == null;

  Map<String, Object?> toQuery() => {
        'from': from?.toUtc().toIso8601String(),
        'to': to?.toUtc().toIso8601String(),
      };
}
