/// Account deletion: the customer's request and the administrator's action.
/// See docs/ACCOUNT_DELETION.md.
library;

/// The public page explaining how to request deletion (Google Play's
/// "delete account" web link).
const accountDeletionPageUrl =
    'https://yalla-cash-team.github.io/yalaa-cash/account-deletion/';

/// The customer's own request.
class AccountDeletionStatus {
  const AccountDeletionStatus({required this.requested, this.requestedAt});

  static const none = AccountDeletionStatus(requested: false);

  final bool requested;
  final DateTime? requestedAt;

  factory AccountDeletionStatus.fromJson(Map<String, Object?> json) {
    final at = json['requestedAt'];
    return AccountDeletionStatus(
      requested: json['status'] == 'REQUESTED',
      requestedAt: at is String ? DateTime.tryParse(at) : null,
    );
  }
}

/// An open request in the Admin queue.
class AdminAccountDeletionRequest {
  const AdminAccountDeletionRequest({
    required this.id,
    required this.customerId,
    required this.name,
    required this.pointsBalance,
    required this.pendingCashRequests,
    required this.pendingProductRedemptions,
    required this.requestedAt,
    this.phone,
    this.email,
  });

  final String id;
  final String customerId;
  final String name;
  final String? phone;
  final String? email;
  final int pointsBalance;
  final int pendingCashRequests;
  final int pendingProductRedemptions;
  final DateTime requestedAt;

  bool get hasPendingRequests =>
      pendingCashRequests > 0 || pendingProductRedemptions > 0;

  factory AdminAccountDeletionRequest.fromJson(Map<String, Object?> json) =>
      AdminAccountDeletionRequest(
        id: json['id']! as String,
        customerId: json['customerId']! as String,
        name: json['name'] as String? ?? '',
        phone: json['phone'] as String?,
        email: json['email'] as String?,
        pointsBalance: (json['pointsBalance'] as num?)?.toInt() ?? 0,
        pendingCashRequests:
            (json['pendingCashRequests'] as num?)?.toInt() ?? 0,
        pendingProductRedemptions:
            (json['pendingProductRedemptions'] as num?)?.toInt() ?? 0,
        requestedAt: DateTime.parse(json['requestedAt']! as String),
      );
}

/// What the administrator's deletion did.
class CustomerDeletionResult {
  const CustomerDeletionResult({
    required this.anonymised,
    required this.pointsBalanceAtDeletion,
    required this.firebaseAuth,
  });

  /// True when purchase records were kept and the account anonymised; false
  /// when everything was erased.
  final bool anonymised;
  final int pointsBalanceAtDeletion;

  /// DELETED | NOT_APPLICABLE | FAILED | NOT_CONFIGURED
  final String firebaseAuth;

  /// The Google sign-in record must then be removed in the Firebase console.
  bool get needsManualFirebaseRemoval =>
      firebaseAuth == 'FAILED' || firebaseAuth == 'NOT_CONFIGURED';

  factory CustomerDeletionResult.fromJson(Map<String, Object?> json) =>
      CustomerDeletionResult(
        anonymised: json['mode'] == 'ANONYMISED',
        pointsBalanceAtDeletion:
            (json['pointsBalanceAtDeletion'] as num?)?.toInt() ?? 0,
        firebaseAuth: json['firebaseAuth'] as String? ?? 'NOT_APPLICABLE',
      );
}
