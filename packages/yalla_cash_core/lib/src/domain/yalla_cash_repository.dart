import 'package:yalla_cash_core/src/account_deletion.dart';
import 'package:yalla_cash_core/src/assistant.dart';
import 'package:yalla_cash_core/src/customer_notifications.dart';
import 'package:yalla_cash_core/src/customer_profile.dart';
import 'package:yalla_cash_core/src/membership.dart';
import 'package:yalla_cash_core/src/data/auth_token_store.dart';
import 'package:yalla_cash_core/src/discovery.dart';
import 'package:yalla_cash_core/src/models.dart';
import 'package:yalla_cash_core/src/platform_api.dart';
import 'package:yalla_cash_core/src/proximity.dart';
import 'package:yalla_cash_core/src/store_offers.dart';

enum YallaUserRole { customer, merchant, admin }

enum LoadStatus { initial, loading, success, empty, failure }

class PhoneOtpChallenge {
  const PhoneOtpChallenge({
    required this.challengeId,
    required this.expiresInSeconds,
    this.devCode,
  });

  final String challengeId;
  final int expiresInSeconds;
  final String? devCode;
}

class AuthSession {
  const AuthSession({
    required this.userId,
    required this.role,
    required this.tokens,
    this.customer,
  });

  final String userId;
  final YallaUserRole role;
  final AuthTokens tokens;
  final Customer? customer;
}

class PointsSummary {
  const PointsSummary({
    required this.pointsBalance,
    required this.heldPoints,
    required this.availablePoints,
  });

  final int pointsBalance;
  final int heldPoints;
  final int availablePoints;
}

class CustomerQrToken {
  const CustomerQrToken({
    required this.token,
    required this.payload,
    required this.expiresAt,
  });

  final String token;
  final String payload;
  final DateTime expiresAt;
}

class MerchantSummary {
  const MerchantSummary({
    required this.storeId,
    required this.from,
    required this.to,
    required this.transactionCount,
    required this.totalSalesSyp,
    required this.commissionDueSyp,
    this.unsettledSince,
  });

  final String storeId;
  final DateTime from;
  final DateTime to;
  final int transactionCount;
  final int totalSalesSyp;
  final int commissionDueSyp;

  /// The default (current) summary counts the sales no completed settlement
  /// covers yet; this is when they start (the last settlement), or null when
  /// the store was never settled.
  final DateTime? unsettledSince;
}

class MerchantWorkspaceSnapshot {
  const MerchantWorkspaceSnapshot({
    required this.account,
    required this.store,
    required this.summary,
    required this.recentTransactions,
  });

  final MerchantAccount account;
  final PartnerStore store;
  final MerchantSummary summary;
  final List<LoyaltyTransaction> recentTransactions;
}

class AdminOverviewSnapshot {
  const AdminOverviewSnapshot({
    required this.customers,
    required this.activeStores,
    required this.transactions,
    required this.totalSalesSyp,
    required this.platformRevenueSyp,
    required this.commissionDueSyp,
    required this.pendingCashRequests,
  });

  final int customers;
  final int activeStores;
  final int transactions;
  final int totalSalesSyp;
  final int platformRevenueSyp;
  final int commissionDueSyp;
  final int pendingCashRequests;
}

class MerchantSettlementSummary {
  const MerchantSettlementSummary({
    required this.storeId,
    required this.storeName,
    required this.periodStart,
    required this.periodEnd,
    required this.transactionCount,
    required this.totalSalesSyp,
    required this.commissionDueSyp,
    required this.status,
    this.id,
    this.settledAt,
  });

  final String? id;
  final String storeId;
  final String storeName;
  final DateTime periodStart;
  final DateTime periodEnd;
  final int transactionCount;
  final int totalSalesSyp;
  final int commissionDueSyp;
  final String status;
  final DateTime? settledAt;
}

class IssuedMerchantAccount {
  const IssuedMerchantAccount({
    required this.account,
    required this.temporaryPassword,
  });

  final MerchantAccount account;
  final String temporaryPassword;
}

/// Failure codes of signing in without creating an account.
const accountNotFoundCode = 'account_not_found';
const signInNotSupportedCode = 'sign_in_not_supported';

abstract class YallaCashRepository {
  Future<bool> hasSavedSession();

  Future<PhoneOtpChallenge> startCustomerPhoneOtp(String phone);

  Future<AuthSession> verifyCustomerPhoneOtp({
    required String challengeId,
    required String phone,
    required String code,

    /// Null signs in an existing customer only; without an account it fails
    /// with [accountNotFoundCode] and the same code can be sent again with a
    /// name. An older server answers [signInNotSupportedCode].
    String? name,
    String? contactPhone,

    /// Legacy free-text label; new sign-ups omit it and pick an active
    /// governorate after sign-in.
    String? governorate,
  });

  Future<AuthSession> signInCustomerWithOAuth({
    required AuthMethod provider,
    required String firebaseIdToken,
    required String name,
    String? contactPhone,
    String? governorate,
  });

  /// Signs in an EXISTING customer with the chosen Google account; nothing is
  /// created or changed. Fails with [accountNotFoundCode] or, on an older
  /// server, [signInNotSupportedCode].
  Future<AuthSession> loginCustomerWithOAuth({
    required AuthMethod provider,
    required String firebaseIdToken,
  });

  /// Saves the customer's unverified WhatsApp contact number.
  Future<Customer> updateCustomerContactPhone(String contactPhone);

  Future<AuthSession> signInMerchant({
    required String email,
    required String password,
  });

  Future<AuthSession> signInAdmin({
    required String email,
    required String password,
  });

  Future<void> logout();

  Future<void> registerDeviceToken(String token);
  Future<void> unregisterDeviceToken(String token);

  /// The signed-in customer's own account deletion request.
  Future<AccountDeletionStatus> getAccountDeletionStatus();
  Future<AccountDeletionStatus> requestAccountDeletion();

  Future<Customer> getCustomerProfile();
  Future<Customer> updateCustomerProfile({
    required String name,
    required String governorate,
    String? phone,
  });
  Future<List<Governorate>> listActiveGovernorates();
  Future<Customer> updateCustomerGovernorate(String governorateId);

  /// Active cities of [governorateId], in display order.
  Future<List<City>> listActiveCities({String? governorateId});

  /// Saves the customer's city; it must belong to the customer's governorate.
  Future<Customer> updateCustomerCity(String cityId);
  Future<List<Banner>> listActiveBanners(
      {String? placement, String? governorateId});
  Future<PointsSummary> getCustomerPoints();
  Future<CustomerQrToken> issueCustomerQrToken();
  Future<List<PartnerStore>> listActiveStores(
      {String? city,
      String? category,
      String? governorateId,
      String? cityId});
  Future<List<LoyaltyTransaction>> listCustomerTransactions({String? cursor});
  Future<List<DigitalProduct>> listDigitalProducts();
  Future<List<CashRedemptionRequest>> listCustomerCashRequests();
  Future<CashRedemptionRequest> requestCashRedemption(int points);
  Future<void> redeemDigitalProduct({
    required DigitalProduct product,
    String? phoneNumber,
  });
  Future<List<ProductRedemption>> listCustomerProductRedemptions();

  Future<MerchantWorkspaceSnapshot> getMerchantWorkspace();
  Future<void> registerMerchantDevice({
    required String fingerprint,
    required String label,
  });
  Future<Customer> resolveCustomerQr(String payload);
  Future<LoyaltyTransaction> registerInvoice({
    required String customerQrPayload,
    required int amountSyp,
    required String idempotencyKey,
  });
  Future<MerchantSummary> getMerchantSummary({DateTime? from, DateTime? to});
  Future<List<LoyaltyTransaction>> listMerchantTransactions({String? cursor});

  Future<AdminOverviewSnapshot> getAdminOverview();
  Future<List<Customer>> listAdminCustomers();

  /// Latest loyalty transactions for the admin overview "recent activity"
  /// table.
  Future<List<LoyaltyTransaction>> listAdminRecentTransactions({int limit});
  Future<Customer> grantCustomerPoints({
    required String customerId,
    required int points,
    required String note,
  });
  Future<Customer> deductCustomerPoints({
    required String customerId,
    required int points,
    required String note,
  });
  /// Deletes (or, when purchase records must be kept, anonymises) a
  /// customer. [confirmBalance]: the customer was told remaining points can
  /// no longer be used; required when the balance is above zero.
  Future<CustomerDeletionResult> deleteCustomer(String customerId,
      {bool confirmBalance = false});
  Future<List<AdminAccountDeletionRequest>> listAccountDeletionRequests();

  /// Read-only customer profile and history (Admin only).
  Future<AdminCustomerProfile> getAdminCustomerProfile(String customerId);
  Future<HistoryPage<CustomerPurchase>> listCustomerPurchases(
    String customerId, {
    String? cursor,
    int limit = 25,
    HistoryRange range = HistoryRange.all,
    String? storeId,
  });
  Future<HistoryPage<PointsLedgerItem>> listCustomerPointsLedger(
    String customerId, {
    String? cursor,
    int limit = 25,
    HistoryRange range = HistoryRange.all,
    List<PointsEntryKind> kinds = const [],
  });
  Future<List<Governorate>> listAdminGovernorates();
  Future<List<Banner>> listAdminBanners({String? placement});
  Future<Banner> createBanner(Banner banner);
  Future<Banner> updateBanner(Banner banner);
  Future<Banner> setBannerImage(String bannerId, StoreLogoUpload image);
  Future<Banner> removeBannerImage(String bannerId);
  Future<void> deleteBanner(String bannerId);
  Future<Governorate> createGovernorate(Governorate governorate);
  Future<Governorate> updateGovernorate(Governorate governorate);
  Future<List<City>> listAdminCities({String? governorateId});
  Future<City> createCity(City city);
  Future<City> updateCity(City city);
  Future<List<CashRedemptionRequest>> listAdminCashRequests({String? status});
  Future<CashRedemptionRequest> resolveCashRequest({
    required String requestId,
    required bool approve,
  });
  Future<List<ProductRedemption>> listAdminProductRedemptions(
      {String? status});
  Future<ProductRedemption> resolveProductRedemption({
    required String redemptionId,
    required bool approve,
  });
  Future<NotificationBroadcast> sendGeneralNotification({
    required String title,
    required String body,
    required String idempotencyKey,
  });
  Future<List<NotificationBroadcast>> listNotificationBroadcasts();
  Future<List<PartnerStore>> listAdminStores();
  Future<PartnerStore> createStore(PartnerStore store);
  Future<PartnerStore> updateStore(PartnerStore store);
  /// Soft delete: deactivates the store (and its merchant account(s)) so it
  /// disappears from Customer listings, without touching any historical
  /// transaction/settlement data.
  Future<void> deleteStore(String storeId);
  Future<PartnerStore> setStoreLogo(String storeId, StoreLogoUpload logo);
  Future<PartnerStore> removeStoreLogo(String storeId);
  Future<List<DigitalProduct>> listAdminProducts();
  Future<DigitalProduct> createProduct(DigitalProduct product);
  Future<DigitalProduct> updateProduct(DigitalProduct product);
  Future<DigitalProduct> setProductImage(String productId, StoreLogoUpload image);
  Future<DigitalProduct> removeProductImage(String productId);
  Future<List<MerchantAccount>> listMerchantAccounts();
  Future<IssuedMerchantAccount> createMerchantAccount({
    required String storeId,
    required String email,
    String? password,
    String? displayLabel,
  });
  Future<double> getPointValue();
  Future<double> updatePointValue(double pointValueSyp);
  Future<int> getMinCashWithdrawal();
  Future<int> updateMinCashWithdrawal(int amountSyp);
  Future<ShareRewardResult> claimShareReward();
  Future<int> getShareRewardPoints();
  Future<int> updateShareRewardPoints(int points);
  Future<List<MerchantSettlementSummary>> listSettlements({
    DateTime? periodStart,
    DateTime? periodEnd,
  });
  Future<MerchantSettlementSummary> settleStore({
    required String storeId,
    required DateTime periodStart,
    required DateTime periodEnd,
  });
  Future<MonthlySettlementPreview> previewMonthlySettlement(String month);
  Future<MonthlySettlementRunResult> runMonthlySettlement(String month);
  Future<List<MonthlySettlementRecord>> listMonthlySettlementHistory();

  // ---- Customer notification inbox (signed-in customer's own only) ----

  /// Newest first. [unreadOnly] (default) lists only unread entries; the
  /// unread count always covers the whole inbox. Listing never marks read.
  Future<CustomerNotificationInbox> listCustomerNotifications({
    bool unreadOnly = true,
  });

  /// Marks exactly this one notification as read.
  Future<CustomerNotificationReadResult> markCustomerNotificationRead(
    String notificationId,
  );

  // ---- Membership levels (signed-in customer's own only, read-only) ----

  /// [MembershipStatus.disabled] while the program is not active.
  Future<MembershipStatus> getMembershipStatus();
  Future<MembershipRulesInfo> getMembershipRules();
  Future<List<MembershipHistoryEntry>> getMembershipHistory();

  // ---- Help assistant ("مساعد يلا كاش") ----

  /// Asks the assistant one question: free text ([message]) or a listed topic
  /// ([intentKey]). Exactly one of them is given.
  Future<AssistantReply> askAssistant({String? message, String? intentKey});

  /// Approved topics grouped by category; empty while none is approved.
  Future<List<AssistantTopicGroup>> getAssistantTopics();

  /// Helpful / not helpful for one of the customer's own answers.
  Future<void> sendAssistantFeedback(String queryId, {required bool helpful});

  // ---- Nearby stores map and secondary Home advertisements ----

  /// Advertisements of the secondary carousel (public), in display order.
  Future<List<HomeAd>> listHomeAds({String? governorateId});
  Future<StoreMapSettings> getStoreMapSettings();

  /// Eligible stores with their visible offer counts (public), with and
  /// without coordinates.
  Future<List<MapStore>> listMapStores({
    String? governorateId,
    String? cityId,
    String? category,
  });

  Future<List<AdminHomeAd>> listAdminHomeAds();

  /// A new advertisement starts inactive: upload its image, then activate it.
  Future<AdminHomeAd> createHomeAd(HomeAdDraft draft);
  Future<AdminHomeAd> updateHomeAd(String adId, HomeAdDraft draft);
  Future<AdminHomeAd> setHomeAdActive(String adId, {required bool active});
  Future<AdminHomeAd> setHomeAdImage(String adId, StoreLogoUpload image);
  Future<void> deleteHomeAd(String adId);
  Future<DiscoverySettings> getDiscoverySettings();
  Future<DiscoverySettings> updateDiscoverySettings(DiscoverySettings settings);

  /// Sets (or, with null, clears) only the store's GPS position.
  Future<PartnerStore> setStoreCoordinates(
    String storeId,
    StoreCoordinates? coordinates,
  );

  // ---- Notifications near stores ----

  /// Whether the feature is on, and its activation banner (public).
  Future<ProximityConfig> getProximityConfig();

  Future<AdminProximityBanner> getProximityBanner();

  /// Saves the texts and the switch; the picture is a separate call.
  Future<AdminProximityBanner> updateProximityBanner(
      AdminProximityBanner banner);
  Future<AdminProximityBanner> setProximityBannerImage(StoreLogoUpload image);
  Future<AdminProximityBanner> removeProximityBannerImage();
  Future<StoreProximityAlert> getStoreProximityAlert(String storeId);

  /// The notification naming several stores (admin only).
  Future<AdminProximityCombined> getProximityCombined();
  Future<AdminProximityCombined> updateProximityCombined(
      AdminProximityCombined text);

  /// Back to the built-in text.
  Future<AdminProximityCombined> resetProximityCombined();
  Future<StoreProximityAlert> updateStoreProximityAlert(
      StoreProximityAlert alert);

  // ---- Store offers (view-only; see docs/STORE_OFFERS_API.md) ----

  /// Offers customers can see now for [storeId], in display order (public,
  /// no sign-in needed). Fails with a 404 [YallaCashFailure] when the store
  /// is missing or inactive; an active store without offers gives `[]`.
  Future<List<StoreOffer>> listStoreOffers(String storeId);

  /// Admin: every offer of [storeId], including inactive, scheduled and
  /// expired ones, in display order.
  Future<List<StoreOffer>> listAdminStoreOffers(String storeId);
  Future<StoreOffer> createOffer(String storeId, StoreOfferDraft draft);

  /// Partial update: only the fields set in [update] change.
  Future<StoreOffer> updateOffer(String offerId, StoreOfferUpdate update);

  /// Deletes exactly this one offer (and its image).
  Future<void> deleteOffer(String offerId);

  /// PNG, JPEG or WebP, at most 300 KB. Bumps the offer's imageVersion.
  Future<StoreOffer> setOfferImage(String offerId, StoreLogoUpload image);

  /// Bumps the offer's imageVersion.
  Future<StoreOffer> removeOfferImage(String offerId);

  /// Admin preview bytes of an offer's image, for an offer in any status.
  /// It needs the admin token, so never load that URL as a plain network
  /// image. Pass the offer's [imageVersion] so a re-uploaded image is never
  /// served from a stale HTTP cache.
  Future<OfferImageData> fetchAdminOfferImage(
    String offerId, {
    int? imageVersion,
  });

  /// Generic JSON call for the platform-expansion endpoints (CRM, finance,
  /// campaigns, staff, merchant teams, engagement). Typed access goes
  /// through [PlatformApi]; [method] is GET, POST, PATCH, PUT or DELETE.
  /// The in-memory repository has no platform data and fails with
  /// `not_available` (501).
  Future<Object?> platformRequest(
    String method,
    String path, {
    Map<String, Object?>? query,
    Map<String, Object?>? body,
  });

  /// Absolute URL for a server-relative media path (offer images).
  String platformMediaUrl(String path);

  /// Authenticated file download (XLSX reports). Bytes stay in memory.
  Future<DownloadedFile> platformDownload(
    String path, {
    Map<String, Object?>? query,
  });
}
