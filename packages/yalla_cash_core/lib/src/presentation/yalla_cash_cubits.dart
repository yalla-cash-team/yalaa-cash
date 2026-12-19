import 'package:flutter/foundation.dart';
import 'dart:async';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:yalla_cash_core/src/account_deletion.dart';
import 'package:yalla_cash_core/src/core/failure.dart';
import 'package:yalla_cash_core/src/customer_notifications.dart';
import 'package:yalla_cash_core/src/domain/yalla_cash_repository.dart';
import 'package:yalla_cash_core/src/models.dart';
import 'package:yalla_cash_core/src/platform_api.dart';
import 'package:yalla_cash_core/src/store_offers.dart';

const _unset = Object();

/// Builds a user-visible failure for exceptions that are not
/// [YallaCashFailure] (mapping bugs, unexpected runtime errors, ...).
///
/// These are logged and surfaced instead of being swallowed or crashing the
/// whole app.
YallaCashFailure _unexpectedFailure(Object error, StackTrace stackTrace) {
  debugPrint('YALLA CASH UNEXPECTED ERROR: $error');
  debugPrint('$stackTrace');
  return YallaCashFailure(
    code: 'unexpected_error',
    message: 'حدث خطأ غير متوقع. حاول مرة أخرى.',
    details: error,
  );
}

YallaCashFailure _asFailure(Object error, StackTrace stackTrace) =>
    error is YallaCashFailure ? error : _unexpectedFailure(error, stackTrace);

/// One store's offers inside a Cubit state. States are keyed by store id, so
/// one store's offers can never appear on another store's page.
///
/// The statuses here are independent of the Cubit's global status: loading
/// or changing offers never clears, blocks or fails any other data.
class StoreOffersState extends Equatable {
  const StoreOffersState({
    this.status = LoadStatus.initial,
    this.offers = const [],
    this.failure,
    this.operationStatus = LoadStatus.initial,
    this.operationFailure,
  });

  /// Loading of the offer list.
  final LoadStatus status;

  /// The last successfully loaded offers, in display order. They are kept
  /// while a reload runs and after a reload fails.
  final List<StoreOffer> offers;
  final YallaCashFailure? failure;

  /// The latest admin create/update/delete/image operation on this store's
  /// offers.
  final LoadStatus operationStatus;
  final YallaCashFailure? operationFailure;

  bool get isLoading => status == LoadStatus.loading;
  bool get isSaving => operationStatus == LoadStatus.loading;

  StoreOffersState copyWith({
    LoadStatus? status,
    List<StoreOffer>? offers,
    Object? failure = _unset,
    LoadStatus? operationStatus,
    Object? operationFailure = _unset,
  }) =>
      StoreOffersState(
        status: status ?? this.status,
        offers: offers ?? this.offers,
        failure: identical(failure, _unset)
            ? this.failure
            : failure as YallaCashFailure?,
        operationStatus: operationStatus ?? this.operationStatus,
        operationFailure: identical(operationFailure, _unset)
            ? this.operationFailure
            : operationFailure as YallaCashFailure?,
      );

  @override
  List<Object?> get props =>
      [status, offers, failure, operationStatus, operationFailure];
}

/// Returns a new map in which only [storeId]'s entry is changed.
Map<String, StoreOffersState> _withStoreOffers(
  Map<String, StoreOffersState> all,
  String storeId,
  StoreOffersState Function(StoreOffersState current) change,
) =>
    Map.unmodifiable({
      ...all,
      storeId: change(all[storeId] ?? const StoreOffersState()),
    });

/// Loads one store's offers for a Cubit. Each request takes a unique,
/// increasing number. Only the latest request per store may write its
/// result, so a slow older response never replaces a newer one, and a
/// response for store A can only ever land under store A.
class _StoreOffersLoader {
  var _sequence = 0;
  final Map<String, int> _latest = {};

  Future<void> load({
    required String storeId,
    required Future<List<StoreOffer>> Function() fetch,
    required bool Function() isClosed,
    required void Function(
      StoreOffersState Function(StoreOffersState current) change,
    ) update,
  }) async {
    final request = ++_sequence;
    _latest[storeId] = request;
    bool isCurrent() => !isClosed() && _latest[storeId] == request;

    update((current) => current.copyWith(
          status: LoadStatus.loading,
          failure: null,
        ));
    try {
      final offers = await fetch();
      if (!isCurrent()) return;
      final own = List<StoreOffer>.unmodifiable(
        offers.where((offer) => offer.storeId == storeId),
      );
      update((current) => current.copyWith(
            status: own.isEmpty ? LoadStatus.empty : LoadStatus.success,
            offers: own,
            failure: null,
          ));
    } on Object catch (error, stackTrace) {
      if (!isCurrent()) return;
      update((current) => current.copyWith(
            status: LoadStatus.failure,
            failure: _asFailure(error, stackTrace),
          ));
    }
  }

  /// Makes every in-flight request stale (used on logout).
  void reset() => _latest.clear();
}

class CustomerAppState extends Equatable {
  const CustomerAppState({
    this.status = LoadStatus.initial,
    this.session,
    this.customer,
    this.points,
    this.qrToken,
    this.stores = const [],
    this.transactions = const [],
    this.products = const [],
    this.cashRequests = const [],
    this.productRedemptions = const [],
    this.banners = const [],
    this.failure,
    this.storeOffers = const {},
    this.notifications = const [],
    this.unreadNotificationCount = 0,
    this.notificationsStatus = LoadStatus.initial,
    this.notificationsFailure,
  });

  final LoadStatus status;
  final AuthSession? session;
  final Customer? customer;
  final PointsSummary? points;
  final CustomerQrToken? qrToken;
  final List<PartnerStore> stores;
  final List<LoyaltyTransaction> transactions;
  final List<DigitalProduct> products;
  final List<CashRedemptionRequest> cashRequests;

  /// The customer's own digital-product redemption requests (PENDING,
  /// FULFILLED, REJECTED), newest first — persistent history, loaded as
  /// secondary/background startup data alongside the other lists below.
  final List<ProductRedemption> productRedemptions;

  /// Home-page banners. Owned by the Cubit (not local widget state) so that
  /// every refresh() reflects the latest admin-managed banners.
  final List<Banner> banners;
  final YallaCashFailure? failure;

  /// View-only offers per store id, loaded on demand by
  /// [CustomerAppCubit.loadStoreOffers]. Read them with [offersFor].
  final Map<String, StoreOffersState> storeOffers;

  /// The customer's UNREAD notifications, newest first. An opened
  /// notification leaves this list immediately.
  final List<CustomerNotification> notifications;

  /// Unread notifications in the whole inbox (drives the bell indicator).
  final int unreadNotificationCount;

  /// Inbox loading, independent of [status].
  final LoadStatus notificationsStatus;
  final YallaCashFailure? notificationsFailure;

  bool get isAuthenticated => session?.role == YallaUserRole.customer;

  StoreOffersState offersFor(String storeId) =>
      storeOffers[storeId] ?? const StoreOffersState();

  CustomerAppState copyWith({
    LoadStatus? status,
    Object? session = _unset,
    Object? customer = _unset,
    Object? points = _unset,
    Object? qrToken = _unset,
    List<PartnerStore>? stores,
    List<LoyaltyTransaction>? transactions,
    List<DigitalProduct>? products,
    List<CashRedemptionRequest>? cashRequests,
    List<ProductRedemption>? productRedemptions,
    List<Banner>? banners,
    Object? failure = _unset,
    Map<String, StoreOffersState>? storeOffers,
    List<CustomerNotification>? notifications,
    int? unreadNotificationCount,
    LoadStatus? notificationsStatus,
    Object? notificationsFailure = _unset,
  }) =>
      CustomerAppState(
        status: status ?? this.status,
        session:
            identical(session, _unset) ? this.session : session as AuthSession?,
        customer:
            identical(customer, _unset) ? this.customer : customer as Customer?,
        points:
            identical(points, _unset) ? this.points : points as PointsSummary?,
        qrToken: identical(qrToken, _unset)
            ? this.qrToken
            : qrToken as CustomerQrToken?,
        stores: stores ?? this.stores,
        transactions: transactions ?? this.transactions,
        products: products ?? this.products,
        cashRequests: cashRequests ?? this.cashRequests,
        productRedemptions: productRedemptions ?? this.productRedemptions,
        banners: banners ?? this.banners,
        failure: identical(failure, _unset)
            ? this.failure
            : failure as YallaCashFailure?,
        storeOffers: storeOffers ?? this.storeOffers,
        notifications: notifications ?? this.notifications,
        unreadNotificationCount:
            unreadNotificationCount ?? this.unreadNotificationCount,
        notificationsStatus: notificationsStatus ?? this.notificationsStatus,
        notificationsFailure: identical(notificationsFailure, _unset)
            ? this.notificationsFailure
            : notificationsFailure as YallaCashFailure?,
      );

  @override
  List<Object?> get props => [
        status,
        session,
        customer,
        points,
        qrToken,
        stores,
        transactions,
        products,
        cashRequests,
        productRedemptions,
        banners,
        failure,
        storeOffers,
        notifications,
        unreadNotificationCount,
        notificationsStatus,
        notificationsFailure,
      ];
}

/// What happened when an existing customer tried to sign in.
enum CustomerSignInOutcome {
  signedIn,

  /// The identity is right but has no account: offer to create one.
  noAccount,

  /// An older server: only the create-or-sign-in request exists there, and it
  /// cannot save a contact number.
  notSupported,

  /// See [CustomerAppState.failure].
  failed,
}

class CustomerAppCubit extends Cubit<CustomerAppState> {
  CustomerAppCubit(this._repository, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now,
        super(const CustomerAppState());

  final DateTime Function() _clock;

  /// Fires when the soonest visible notification expires, so the badge and
  /// the inbox drop it while the app stays open.
  Timer? _expiryTimer;
  static const _expiryTimerHorizon = Duration(hours: 1);

  @override
  Future<void> close() {
    _expiryTimer?.cancel();
    return super.close();
  }

  /// Returns null when the claim could not be completed, so the UI never
  /// reports a reward the server did not grant.
  Future<ShareRewardResult?> claimShareReward() async {
    try {
      final result = await _repository.claimShareReward();
      await refresh();
      return result;
    } on Object {
      return null;
    }
  }

  final YallaCashRepository _repository;

  final _offersLoader = _StoreOffersLoader();

  /// Loads the offers shown on [storeId]'s page into
  /// [CustomerAppState.offersFor]. Only that store's entry changes: the
  /// global status and all other customer data stay as they are. A response
  /// that arrives after a newer request for the same store is dropped.
  Future<void> loadStoreOffers(String storeId) => _offersLoader.load(
        storeId: storeId,
        fetch: () => _repository.listStoreOffers(storeId),
        isClosed: () => isClosed,
        update: (change) => emit(state.copyWith(
          storeOffers: _withStoreOffers(state.storeOffers, storeId, change),
        )),
      );

  /// In-flight guard for [updateGovernorate]: prevents overlapping
  /// governorate-change operations (e.g. a rapid double-tap on two
  /// governorates) from racing each other and leaving stale/mixed
  /// stores or banners in state. Always released via try/finally.
  bool _changingGovernorate = false;

  /// Restores the session using ONLY the minimum request needed to confirm
  /// the saved token is still valid and load the customer's identity
  /// (`getCustomerProfile`). This is what unblocks the startup spinner.
  ///
  /// The remaining startup data (points, stores, transactions, products,
  /// cash requests, banners) is then loaded in the background via
  /// [_loadSecondaryStartupData] — a startup-only loader that deliberately
  /// excludes getCustomerProfile() (already fetched above) so startup never
  /// performs a redundant second profile request — so a slow/failing
  /// non-critical request can never delay or block the app from becoming
  /// interactive.
  Future<void> restoreSession() async {
    final localLookupStopwatch = Stopwatch()..start();
    try {
      emit(state.copyWith(status: LoadStatus.loading, failure: null));
      final hasSavedSession = await _repository.hasSavedSession();
      if (kDebugMode) {
        debugPrint(
          'CUSTOMER_STARTUP local_session_lookup_ms=${localLookupStopwatch.elapsedMilliseconds} has_session=$hasSavedSession',
        );
      }
      if (!hasSavedSession) {
        emit(const CustomerAppState());
        return;
      }

      final profileStopwatch = Stopwatch()..start();
      final customer = await _repository.getCustomerProfile();
      if (kDebugMode) {
        debugPrint(
          'CUSTOMER_STARTUP profile_request_ms=${profileStopwatch.elapsedMilliseconds}',
        );
      }
      emit(state.copyWith(
        status: LoadStatus.success,
        customer: customer,
        failure: null,
      ));
      if (kDebugMode) {
        debugPrint('CUSTOMER_STARTUP secondary_data_kicked_off');
      }
      unawaited(_loadSecondaryStartupData());
      unawaited(loadNotifications());
    } on YallaCashFailure catch (failure) {
      if (failure.statusCode == 401 || failure.code == 'unauthorized') {
        // Invalid/expired session -> clean logout state (intentional).
        _forgetNotifications();
        emit(const CustomerAppState());
        return;
      }
      emit(state.copyWith(status: LoadStatus.failure, failure: failure));
    } on Object catch (error, stackTrace) {
      emit(state.copyWith(
        status: LoadStatus.failure,
        failure: _unexpectedFailure(error, stackTrace),
      ));
    }
  }

  Future<PhoneOtpChallenge?> startPhoneOtp(String phone) async {
    try {
      emit(state.copyWith(status: LoadStatus.loading, failure: null));
      final challenge = await _repository.startCustomerPhoneOtp(phone);
      emit(state.copyWith(status: LoadStatus.success, failure: null));
      return challenge;
    } on YallaCashFailure catch (failure) {
      emit(state.copyWith(status: LoadStatus.failure, failure: failure));
      return null;
    } on Object catch (error, stackTrace) {
      emit(state.copyWith(
        status: LoadStatus.failure,
        failure: _unexpectedFailure(error, stackTrace),
      ));
      return null;
    }
  }

  /// Signs in an existing customer with the code from their phone. Nothing is
  /// created; see [CustomerSignInOutcome].
  Future<CustomerSignInOutcome> loginWithPhoneOtp({
    required String challengeId,
    required String phone,
    required String code,
  }) =>
      _loginExisting(() => _repository.verifyCustomerPhoneOtp(
          challengeId: challengeId, phone: phone, code: code));

  /// Signs in an existing customer with the chosen Google account.
  Future<CustomerSignInOutcome> loginWithOAuth({
    required AuthMethod provider,
    required String firebaseIdToken,
  }) =>
      _loginExisting(() => _repository.loginCustomerWithOAuth(
          provider: provider, firebaseIdToken: firebaseIdToken));

  Future<CustomerSignInOutcome> _loginExisting(
      Future<AuthSession> Function() login) async {
    emit(state.copyWith(status: LoadStatus.loading, failure: null));
    final AuthSession session;
    try {
      session = await login();
    } on YallaCashFailure catch (failure) {
      final outcome = switch (failure.code) {
        accountNotFoundCode => CustomerSignInOutcome.noAccount,
        signInNotSupportedCode => CustomerSignInOutcome.notSupported,
        _ => CustomerSignInOutcome.failed,
      };
      emit(outcome == CustomerSignInOutcome.failed
          ? state.copyWith(status: LoadStatus.failure, failure: failure)
          : state.copyWith(status: LoadStatus.success, failure: null));
      return outcome;
    } on Object catch (error, stackTrace) {
      emit(state.copyWith(
        status: LoadStatus.failure,
        failure: _unexpectedFailure(error, stackTrace),
      ));
      return CustomerSignInOutcome.failed;
    }
    _forgetNotifications();
    emit(state.copyWith(session: session, customer: session.customer));
    await refresh();
    return CustomerSignInOutcome.signedIn;
  }

  /// Saves the WhatsApp contact number. Returns null on success; a failure is
  /// returned (not put in the global state), so only its form shows it.
  Future<YallaCashFailure?> updateContactPhone(String contactPhone) async {
    try {
      final customer =
          await _repository.updateCustomerContactPhone(contactPhone);
      if (!isClosed) emit(state.copyWith(customer: customer));
      return null;
    } on YallaCashFailure catch (failure) {
      return failure;
    } on Object catch (error, stackTrace) {
      return _unexpectedFailure(error, stackTrace);
    }
  }

  Future<void> verifyPhoneOtp({
    required String challengeId,
    required String phone,
    required String code,
    required String name,
    String? contactPhone,
    String? governorate,
  }) async {
    await _run(() async {
      final session = await _repository.verifyCustomerPhoneOtp(
        challengeId: challengeId,
        phone: phone,
        code: code,
        name: name,
        contactPhone: contactPhone,
        governorate: governorate,
      );
      _forgetNotifications();
      emit(state.copyWith(session: session, customer: session.customer));
      await refresh();
    });
  }

  Future<void> signInWithOAuth({
    required AuthMethod provider,
    required String firebaseIdToken,
    required String name,
    String? contactPhone,
    String? governorate,
  }) async {
    await _run(() async {
      final session = await _repository.signInCustomerWithOAuth(
        provider: provider,
        firebaseIdToken: firebaseIdToken,
        name: name,
        contactPhone: contactPhone,
        governorate: governorate,
      );
      _forgetNotifications();
      emit(state.copyWith(session: session, customer: session.customer));
      await refresh();
    });
  }

  Future<void> refresh() async {
    await _run(() async {
      final results = await _loadCustomerData();
      emit(
        state.copyWith(
          status: LoadStatus.success,
          customer: results[0] as Customer,
          points: results[1] as PointsSummary,
          stores: results[2] as List<PartnerStore>,
          transactions: results[3] as List<LoyaltyTransaction>,
          products: results[4] as List<DigitalProduct>,
          cashRequests: results[5] as List<CashRedemptionRequest>,
          productRedemptions: results[6] as List<ProductRedemption>,
          banners: results[7] as List<Banner>,
          failure: null,
        ),
      );
    });
    // The inbox has its own status, so it never fails or delays a refresh.
    if (state.customer != null) unawaited(loadNotifications());
  }

  // ---- Notification inbox ----

  /// Latest inbox request; older responses are dropped.
  var _notificationsRequest = 0;

  /// Bumped on logout so late results from the old session are dropped.
  var _notificationsEpoch = 0;

  /// Notifications being marked read: a reload in the meantime must not
  /// bring them back into the unread list.
  final Set<String> _readingNotifications = {};

  /// Loads the unread notifications and the unread count. Independent of the
  /// global status, and it NEVER marks anything as read.
  Future<void> loadNotifications() async {
    final request = ++_notificationsRequest;
    emit(state.copyWith(
      notificationsStatus: LoadStatus.loading,
      notificationsFailure: null,
    ));
    try {
      final inbox = await _repository.listCustomerNotifications();
      if (isClosed || request != _notificationsRequest) return;
      final now = _clock().toUtc();
      // Hidden here too: an item can expire between the server's answer
      // and now, and an older server does not filter at all.
      final hidden = inbox.items
          .where((n) =>
              !n.isRead &&
              (_readingNotifications.contains(n.id) || n.isExpiredAt(now)))
          .length;
      final unread = List<CustomerNotification>.unmodifiable([
        for (final n in inbox.items)
          if (!n.isRead &&
              !_readingNotifications.contains(n.id) &&
              !n.isExpiredAt(now))
            n,
      ]);
      final count = inbox.unreadCount - hidden;
      emit(state.copyWith(
        notifications: unread,
        unreadNotificationCount: count < 0 ? 0 : count,
        notificationsStatus:
            unread.isEmpty ? LoadStatus.empty : LoadStatus.success,
        notificationsFailure: null,
      ));
      _scheduleExpiry();
    } on Object catch (error, stackTrace) {
      if (isClosed || request != _notificationsRequest) return;
      emit(state.copyWith(
        notificationsStatus: LoadStatus.failure,
        notificationsFailure: _asFailure(error, stackTrace),
      ));
    }
  }

  /// Drops everything of the previous account's inbox (logout, expired
  /// session, signing in to another account) and makes in-flight inbox
  /// requests of that account stale, so its items and count never show for
  /// the next one.
  void _forgetNotifications() {
    _notificationsEpoch += 1;
    _notificationsRequest += 1;
    _readingNotifications.clear();
    _expiryTimer?.cancel();
    _expiryTimer = null;
    if (state.notifications.isNotEmpty || state.unreadNotificationCount != 0) {
      emit(state.copyWith(
        notifications: const [],
        unreadNotificationCount: 0,
        notificationsStatus: LoadStatus.initial,
      ));
    }
  }

  void _scheduleExpiry() {
    _expiryTimer?.cancel();
    _expiryTimer = null;
    final soonest = state.notifications
        .map((n) => n.expiresAt)
        .whereType<DateTime>()
        .fold<DateTime?>(
            null, (min, at) => min == null || at.isBefore(min) ? at : min);
    if (soonest == null) return;
    final wait = soonest.difference(_clock().toUtc());
    // Far-off expiries are applied by the reloads that already happen (app
    // resume, a foreground push, refresh); a timer is only armed for an
    // item that expires within the hour while the app is in use.
    if (wait > _expiryTimerHorizon) return;
    _expiryTimer = Timer(
      wait.isNegative ? Duration.zero : wait + const Duration(seconds: 1),
      expireNotifications,
    );
  }

  /// Removes expired items from the inbox and the badge immediately, then
  /// asks the server for the authoritative list.
  Future<void> expireNotifications() async {
    if (isClosed) return;
    final now = _clock().toUtc();
    final expired = state.notifications.where((n) => n.isExpiredAt(now)).length;
    if (expired > 0) {
      final remaining = List<CustomerNotification>.unmodifiable(
        state.notifications.where((n) => !n.isExpiredAt(now)),
      );
      final count = state.unreadNotificationCount - expired;
      emit(state.copyWith(
        notifications: remaining,
        unreadNotificationCount: count < 0 ? 0 : count,
        notificationsStatus: remaining.isEmpty ? LoadStatus.empty : null,
      ));
    }
    if (state.customer != null) await loadNotifications();
  }

  /// Opens one notification: it leaves the unread list and the indicator
  /// count immediately, then exactly that one is marked read on the backend.
  /// If the backend refuses, it is put back so the state never claims a read
  /// the server did not record. Returns true once the backend confirmed.
  Future<bool> openNotification(CustomerNotification notification) async {
    if (notification.isRead) return true;
    if (!_readingNotifications.add(notification.id)) return true;
    final epoch = _notificationsEpoch;
    final remaining = List<CustomerNotification>.unmodifiable(
      state.notifications.where((n) => n.id != notification.id),
    );
    final before = state.unreadNotificationCount;
    emit(state.copyWith(
      notifications: remaining,
      unreadNotificationCount: before > 0 ? before - 1 : 0,
      notificationsStatus:
          remaining.isEmpty && state.notificationsStatus == LoadStatus.success
              ? LoadStatus.empty
              : null,
    ));
    try {
      final result =
          await _repository.markCustomerNotificationRead(notification.id);
      if (!isClosed && epoch == _notificationsEpoch) {
        emit(state.copyWith(unreadNotificationCount: result.unreadCount));
      }
      return true;
    } on Object {
      if (!isClosed && epoch == _notificationsEpoch) {
        final restored = [
          ...state.notifications.where((n) => n.id != notification.id),
          notification,
        ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        emit(state.copyWith(
          notifications: List.unmodifiable(restored),
          unreadNotificationCount: state.unreadNotificationCount + 1,
          notificationsStatus: LoadStatus.success,
        ));
      }
      return false;
    } finally {
      _readingNotifications.remove(notification.id);
    }
  }

  /// A push notification the customer tapped on the phone: finds its inbox
  /// entry by [broadcastId] (loading the inbox if needed), marks it read and
  /// returns it for display. An entry that is already read is returned as
  /// is. Null when it cannot be found (for example, offline).
  Future<CustomerNotification?> openNotificationFromPush(
    String broadcastId,
  ) async {
    CustomerNotification? find() => state.notifications
        .where((n) => n.broadcastId == broadcastId)
        .firstOrNull;
    var match = find();
    if (match == null) {
      await loadNotifications();
      match = find();
    }
    if (match != null) {
      await openNotification(match);
      return match;
    }
    try {
      final all = await _repository.listCustomerNotifications(
        unreadOnly: false,
      );
      return all.items.where((n) => n.broadcastId == broadcastId).firstOrNull;
    } on Object {
      return null;
    }
  }

  /// Best-effort: a failed device-token registration must never disrupt the
  /// rest of the app, so failures are swallowed rather than surfaced.
  Future<void> registerDeviceToken(String token) async {
    _deviceToken = token;
    try {
      await _repository.registerDeviceToken(token);
    } on Object {
      // Push notifications are a non-critical enhancement.
    }
  }

  /// The push token registered for the signed-in account on this device.
  String? _deviceToken;

  /// Only one governorate change can run at a time — a second call while one
  /// is already in flight is ignored (not queued), so a rapid double-tap
  /// can never race two overlapping updateGovernorate()+refresh() cycles
  /// against each other. The guard is always released, including on
  /// failure, since it's cleared in `finally`.
  Future<void> updateGovernorate(String governorateId) async {
    if (_changingGovernorate) return;
    _changingGovernorate = true;
    try {
      await _run(() async {
        final customer =
            await _repository.updateCustomerGovernorate(governorateId);
        emit(state.copyWith(customer: customer, qrToken: null));
        await refresh();
      });
    } finally {
      _changingGovernorate = false;
    }
  }

  /// Saves the customer's city and reloads the store list for it. Shares the
  /// governorate in-flight guard so the two pickers can't race each other.
  Future<void> updateCity(String cityId) async {
    if (_changingGovernorate) return;
    _changingGovernorate = true;
    try {
      await _run(() async {
        final customer = await _repository.updateCustomerCity(cityId);
        emit(state.copyWith(customer: customer, qrToken: null));
        await refresh();
      });
    } finally {
      _changingGovernorate = false;
    }
  }

  Future<void> issueQrToken() async {
    await _run(() async {
      final qr = await _repository.issueCustomerQrToken();
      emit(state.copyWith(qrToken: qr));
    });
  }

  Future<void> requestCashRedemption(int points) async {
    await _run(() async {
      await _repository.requestCashRedemption(points);
      await refresh();
    });
  }

  Future<void> redeemDigitalProduct(DigitalProduct product,
      {String? phoneNumber}) async {
    await _run(() async {
      await _repository.redeemDigitalProduct(
          product: product, phoneNumber: phoneNumber);
      await refresh();
    });
  }

  /// Removes this device's push token from the account before the session is
  /// cleared. Logout never waits on the network for long and never fails
  /// because of it: if the call fails or times out, the backend still drops
  /// tokens that FCM rejects, and the app deletes its local token on sign-out.
  Future<void> logout() async {
    final token = _deviceToken;
    _deviceToken = null;
    if (token != null) {
      try {
        await _repository
            .unregisterDeviceToken(token)
            .timeout(const Duration(seconds: 5));
      } on Object {
        // Offline or slow network: logout continues without the removal.
      }
    }
    await _repository.logout();
    _offersLoader.reset();
    _forgetNotifications();
    emit(const CustomerAppState());
  }

  /// Loads every piece of customer data in parallel. Banners are included so
  /// a single refresh() always reflects the latest server state.
  ///
  /// Stores are scoped to the customer's currently selected governorate
  /// (mirrors how listActiveBanners() is already scoped server-side), so a
  /// governorate switch always shows only that governorate's stores — never
  /// a stale/other governorate's as a fallback.
  Future<List<Object>> _loadCustomerData() => Future.wait<Object>([
        _repository.getCustomerProfile(),
        _repository.getCustomerPoints(),
        _repository.listActiveStores(
            governorateId: state.customer?.governorateId,
            cityId: state.customer?.cityId),
        _repository.listCustomerTransactions(),
        _repository.listDigitalProducts(),
        _repository.listCustomerCashRequests(),
        _repository.listCustomerProductRedemptions(),
        _repository.listActiveBanners(placement: 'HOME'),
      ]);

  /// Startup-only background loader used by [restoreSession] after it has
  /// already fetched the profile. Loads everything [_loadCustomerData]
  /// would, EXCEPT getCustomerProfile() — avoiding the redundant second
  /// profile request a plain [refresh] would otherwise perform on startup.
  /// A failure here is non-fatal: it updates [CustomerAppState.failure] but
  /// never resets the already-restored session/customer.
  Future<void> _loadSecondaryStartupData() async {
    try {
      final results = await Future.wait<Object>([
        _repository.getCustomerPoints(),
        _repository.listActiveStores(
            governorateId: state.customer?.governorateId,
            cityId: state.customer?.cityId),
        _repository.listCustomerTransactions(),
        _repository.listDigitalProducts(),
        _repository.listCustomerCashRequests(),
        _repository.listCustomerProductRedemptions(),
        _repository.listActiveBanners(placement: 'HOME'),
      ]);
      emit(state.copyWith(
        status: LoadStatus.success,
        points: results[0] as PointsSummary,
        stores: results[1] as List<PartnerStore>,
        transactions: results[2] as List<LoyaltyTransaction>,
        products: results[3] as List<DigitalProduct>,
        cashRequests: results[4] as List<CashRedemptionRequest>,
        productRedemptions: results[5] as List<ProductRedemption>,
        banners: results[6] as List<Banner>,
        failure: null,
      ));
    } on YallaCashFailure catch (failure) {
      emit(state.copyWith(status: LoadStatus.failure, failure: failure));
    } on Object catch (error, stackTrace) {
      emit(state.copyWith(
        status: LoadStatus.failure,
        failure: _unexpectedFailure(error, stackTrace),
      ));
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      emit(state.copyWith(status: LoadStatus.loading, failure: null));
      await action();
      if (state.status == LoadStatus.loading) {
        emit(state.copyWith(status: LoadStatus.success, failure: null));
      }
    } on YallaCashFailure catch (failure) {
      emit(state.copyWith(status: LoadStatus.failure, failure: failure));
    } on Object catch (error, stackTrace) {
      // Surface unexpected errors visibly instead of crashing or hiding them.
      emit(state.copyWith(
        status: LoadStatus.failure,
        failure: _unexpectedFailure(error, stackTrace),
      ));
    }
  }
}

class MerchantAppState extends Equatable {
  const MerchantAppState({
    this.status = LoadStatus.initial,
    this.session,
    this.workspace,
    this.scannedCustomer,
    this.lastTransaction,
    this.failure,
  });

  final LoadStatus status;
  final AuthSession? session;
  final MerchantWorkspaceSnapshot? workspace;
  final Customer? scannedCustomer;
  final LoyaltyTransaction? lastTransaction;
  final YallaCashFailure? failure;

  bool get isAuthenticated => session?.role == YallaUserRole.merchant;

  MerchantAppState copyWith({
    LoadStatus? status,
    Object? session = _unset,
    Object? workspace = _unset,
    Object? scannedCustomer = _unset,
    Object? lastTransaction = _unset,
    Object? failure = _unset,
  }) =>
      MerchantAppState(
        status: status ?? this.status,
        session:
            identical(session, _unset) ? this.session : session as AuthSession?,
        workspace: identical(workspace, _unset)
            ? this.workspace
            : workspace as MerchantWorkspaceSnapshot?,
        scannedCustomer: identical(scannedCustomer, _unset)
            ? this.scannedCustomer
            : scannedCustomer as Customer?,
        lastTransaction: identical(lastTransaction, _unset)
            ? this.lastTransaction
            : lastTransaction as LoyaltyTransaction?,
        failure: identical(failure, _unset)
            ? this.failure
            : failure as YallaCashFailure?,
      );

  @override
  List<Object?> get props => [
        status,
        session,
        workspace,
        scannedCustomer,
        lastTransaction,
        failure,
      ];
}

class MerchantAppCubit extends Cubit<MerchantAppState> {
  MerchantAppCubit(this._repository) : super(const MerchantAppState());

  final YallaCashRepository _repository;

  Future<void> restoreSession() async {
    try {
      emit(state.copyWith(status: LoadStatus.loading, failure: null));
      // Without a saved session there is nothing to ask the server: go
      // straight to the sign-in page, even while the server is starting.
      if (!await _repository.hasSavedSession()) {
        emit(const MerchantAppState());
        return;
      }
      final workspace = await _repository.getMerchantWorkspace();
      emit(
        state.copyWith(
          status: LoadStatus.success,
          workspace: workspace,
          failure: null,
        ),
      );
    } on YallaCashFailure catch (failure) {
      if (failure.statusCode == 401 || failure.code == 'unauthorized') {
        emit(const MerchantAppState());
        return;
      }
      emit(state.copyWith(status: LoadStatus.failure, failure: failure));
    } on Object catch (error, stackTrace) {
      emit(state.copyWith(
        status: LoadStatus.failure,
        failure: _unexpectedFailure(error, stackTrace),
      ));
    }
  }

  Future<void> signIn({
    required String email,
    required String password,
  }) async {
    try {
      emit(state.copyWith(
        status: LoadStatus.loading,
        failure: null,
      ));

      // FIX: merchant accounts must authenticate through the MERCHANT login
      // endpoint (/auth/merchant/login). Calling signInAdmin here made the
      // backend filter by role=ADMIN, so valid merchant credentials were
      // always rejected with "Email or password is incorrect."
      final session = await _repository.signInMerchant(
        email: email,
        password: password,
      );

      emit(state.copyWith(
        session: session,
        status: LoadStatus.success,
        failure: null,
      ));

      unawaited(refresh());
    } on YallaCashFailure catch (failure) {
      emit(state.copyWith(
        status: LoadStatus.failure,
        failure: failure,
      ));
    } on Object catch (error, stackTrace) {
      emit(state.copyWith(
        status: LoadStatus.failure,
        failure: _unexpectedFailure(error, stackTrace),
      ));
    }
  }

  Future<void> refresh() async {
    await _run(() async {
      final workspace = await _repository.getMerchantWorkspace();
      emit(state.copyWith(workspace: workspace, failure: null));
    });
  }

  Future<void> registerDevice(
      {required String fingerprint, required String label}) async {
    await _run(() => _repository.registerMerchantDevice(
        fingerprint: fingerprint, label: label));
  }

  Future<void> resolveQr(String payload) async {
    await _run(() async {
      final customer = await _repository.resolveCustomerQr(payload);
      emit(state.copyWith(scannedCustomer: customer, lastTransaction: null));
    });
  }

  Future<void> registerInvoice({
    required String customerQrPayload,
    required int amountSyp,
    required String idempotencyKey,
  }) async {
    await _run(() async {
      final transaction = await _repository.registerInvoice(
        customerQrPayload: customerQrPayload,
        amountSyp: amountSyp,
        idempotencyKey: idempotencyKey,
      );
      emit(state.copyWith(lastTransaction: transaction));
      await refresh();
    });
  }

  Future<void> logout() async {
    await _repository.logout();
    emit(const MerchantAppState());
  }

  void resetSaleFlow() {
    emit(
      state.copyWith(
        status:
            state.workspace == null ? LoadStatus.initial : LoadStatus.success,
        scannedCustomer: null,
        lastTransaction: null,
        failure: null,
      ),
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      emit(state.copyWith(status: LoadStatus.loading, failure: null));
      await action();
      if (state.status == LoadStatus.loading) {
        emit(state.copyWith(status: LoadStatus.success, failure: null));
      }
    } on YallaCashFailure catch (failure) {
      emit(state.copyWith(status: LoadStatus.failure, failure: failure));
    } on Object catch (error, stackTrace) {
      emit(state.copyWith(
        status: LoadStatus.failure,
        failure: _unexpectedFailure(error, stackTrace),
      ));
    }
  }
}

class AdminAppState extends Equatable {
  const AdminAppState({
    this.status = LoadStatus.initial,
    this.session,
    this.overview,
    this.customers = const [],
    this.stores = const [],
    this.products = const [],
    this.cashRequests = const [],
    this.productRedemptions = const [],
    this.merchantAccounts = const [],
    this.settlements = const [],
    this.recentTransactions = const [],
    this.pointValueSyp,
    this.minCashWithdrawalSyp,
    this.shareRewardPoints,
    this.failure,
    this.storeOffers = const {},
    this.deletionRequests = const [],
    this.access,
  });

  final LoadStatus status;
  final AuthSession? session;

  /// What the signed-in staff member may do (from `/admin/me`). Null until
  /// the first refresh; [AdminAccess.legacy] with an older server.
  final AdminAccess? access;
  final AdminOverviewSnapshot? overview;
  final List<Customer> customers;
  final List<PartnerStore> stores;
  final List<DigitalProduct> products;
  final List<CashRedemptionRequest> cashRequests;
  final List<ProductRedemption> productRedemptions;
  final List<MerchantAccount> merchantAccounts;
  final List<MerchantSettlementSummary> settlements;

  /// Latest loyalty transactions shown in the overview "recent activity"
  /// table. Previously this table rendered a hardcoded empty list.
  final List<LoyaltyTransaction> recentTransactions;
  final double? pointValueSyp;

  /// Configured minimum cash payout in SYP. Stored only; not enforced yet.
  final int? minCashWithdrawalSyp;

  /// Points granted once per customer for sharing the app. 0 disables it.
  final int? shareRewardPoints;
  final YallaCashFailure? failure;

  /// Every offer (all statuses) per store id, loaded on demand by
  /// [AdminAppCubit.loadStoreOffers]. Read them with [offersFor].
  final Map<String, StoreOffersState> storeOffers;

  /// Open account deletion requests from customers, oldest first.
  final List<AdminAccountDeletionRequest> deletionRequests;

  bool get isAuthenticated => session?.role == YallaUserRole.admin;

  StoreOffersState offersFor(String storeId) =>
      storeOffers[storeId] ?? const StoreOffersState();

  AdminAppState copyWith({
    LoadStatus? status,
    Object? session = _unset,
    Object? overview = _unset,
    List<Customer>? customers,
    List<PartnerStore>? stores,
    List<DigitalProduct>? products,
    List<CashRedemptionRequest>? cashRequests,
    List<ProductRedemption>? productRedemptions,
    List<MerchantAccount>? merchantAccounts,
    List<MerchantSettlementSummary>? settlements,
    List<LoyaltyTransaction>? recentTransactions,
    List<AdminAccountDeletionRequest>? deletionRequests,
    Object? pointValueSyp = _unset,
    Object? minCashWithdrawalSyp = _unset,
    Object? shareRewardPoints = _unset,
    Object? failure = _unset,
    Map<String, StoreOffersState>? storeOffers,
    Object? access = _unset,
  }) =>
      AdminAppState(
        status: status ?? this.status,
        access:
            identical(access, _unset) ? this.access : access as AdminAccess?,
        session:
            identical(session, _unset) ? this.session : session as AuthSession?,
        overview: identical(overview, _unset)
            ? this.overview
            : overview as AdminOverviewSnapshot?,
        customers: customers ?? this.customers,
        stores: stores ?? this.stores,
        products: products ?? this.products,
        cashRequests: cashRequests ?? this.cashRequests,
        productRedemptions: productRedemptions ?? this.productRedemptions,
        merchantAccounts: merchantAccounts ?? this.merchantAccounts,
        settlements: settlements ?? this.settlements,
        recentTransactions: recentTransactions ?? this.recentTransactions,
        pointValueSyp: identical(pointValueSyp, _unset)
            ? this.pointValueSyp
            : pointValueSyp as double?,
        minCashWithdrawalSyp: identical(minCashWithdrawalSyp, _unset)
            ? this.minCashWithdrawalSyp
            : minCashWithdrawalSyp as int?,
        shareRewardPoints: identical(shareRewardPoints, _unset)
            ? this.shareRewardPoints
            : shareRewardPoints as int?,
        failure: identical(failure, _unset)
            ? this.failure
            : failure as YallaCashFailure?,
        storeOffers: storeOffers ?? this.storeOffers,
        deletionRequests: deletionRequests ?? this.deletionRequests,
      );

  @override
  List<Object?> get props => [
        status,
        session,
        overview,
        customers,
        stores,
        products,
        cashRequests,
        productRedemptions,
        merchantAccounts,
        settlements,
        recentTransactions,
        pointValueSyp,
        minCashWithdrawalSyp,
        shareRewardPoints,
        failure,
        storeOffers,
        deletionRequests,
        access,
      ];

  /// True when [permission] is allowed. Before `/admin/me` has answered
  /// everything is hidden except what every admin may see.
  bool can(String permission) => access?.can(permission) ?? false;
  bool canAny(Iterable<String> permissions) =>
      access?.canAny(permissions) ?? false;
}

class AdminAppCubit extends Cubit<AdminAppState> {
  AdminAppCubit(this._repository) : super(const AdminAppState());

  final YallaCashRepository _repository;

  /// Monotonic refresh generation counter.
  ///
  /// Every refresh() call takes the next generation id; only the result of
  /// the LATEST generation may be emitted. Older concurrent refreshes are
  /// discarded when they finish late, so a stale snapshot can never
  /// overwrite newer state (e.g. resurrecting deleted rows or hiding new
  /// ones until an arbitrary later refresh).
  int _refreshGeneration = 0;

  Future<void> signIn({
    required String email,
    required String password,
  }) async {
    await _run(() async {
      final session =
          await _repository.signInAdmin(email: email, password: password);
      emit(state.copyWith(session: session));
      await refresh();
    });
  }

  Future<void> refresh() async {
    final generation = ++_refreshGeneration;
    try {
      emit(state.copyWith(status: LoadStatus.loading, failure: null));

      // Staff roles: load only what this person may see, so one forbidden
      // list never fails the whole dashboard. The server enforces the same
      // rules; this only avoids asking for data that would be refused.
      final access = await _loadAccess();
      if (generation != _refreshGeneration) return;
      bool any(List<String> permissions) => access.canAny(permissions);
      Future<Object?> load(bool allowed, Future<Object?> Function() call) =>
          allowed ? call() : Future<Object?>.value();
      final dashboard = any([AdminPermissions.dashboardView]);

      final results = await Future.wait<Object?>([
        load(dashboard, _repository.getAdminOverview),
        load(any([AdminPermissions.customersView]),
            _repository.listAdminCustomers),
        load(
          any([
            AdminPermissions.storesView,
            AdminPermissions.financeView,
            AdminPermissions.customersView,
            AdminPermissions.notificationsView,
            AdminPermissions.contentManage
          ]),
          _repository.listAdminStores,
        ),
        load(
            any([
              AdminPermissions.contentManage,
              AdminPermissions.requestsView
            ]),
            _repository.listAdminProducts),
        load(any([AdminPermissions.requestsView]),
            () => _repository.listAdminCashRequests(status: 'pending')),
        load(any([AdminPermissions.requestsView]),
            () => _repository.listAdminProductRedemptions(status: 'pending')),
        load(any([AdminPermissions.storesView]),
            _repository.listMerchantAccounts),
        load(any([AdminPermissions.financeView]), _repository.listSettlements),
        load(dashboard, _repository.getPointValue),
        load(
          any([
            AdminPermissions.financeView,
            AdminPermissions.customersView,
            AdminPermissions.dashboardView
          ]),
          () => _repository.listAdminRecentTransactions(limit: 8),
        ),
        load(dashboard, _repository.getMinCashWithdrawal),
        load(dashboard, _repository.getShareRewardPoints),
        load(
            any([
              AdminPermissions.requestsView,
              AdminPermissions.customersDelete
            ]),
            _repository.listAccountDeletionRequests),
      ]);

      // A newer refresh has started while this one was in flight: discard
      // this stale snapshot entirely.
      if (generation != _refreshGeneration) return;

      emit(
        state.copyWith(
          status: LoadStatus.success,
          access: access,
          overview: results[0] as AdminOverviewSnapshot?,
          customers: results[1] as List<Customer>? ?? const [],
          stores: results[2] as List<PartnerStore>? ?? const [],
          products: results[3] as List<DigitalProduct>? ?? const [],
          cashRequests: results[4] as List<CashRedemptionRequest>? ?? const [],
          productRedemptions:
              results[5] as List<ProductRedemption>? ?? const [],
          merchantAccounts: results[6] as List<MerchantAccount>? ?? const [],
          settlements:
              results[7] as List<MerchantSettlementSummary>? ?? const [],
          pointValueSyp: results[8] as double?,
          recentTransactions:
              results[9] as List<LoyaltyTransaction>? ?? const [],
          minCashWithdrawalSyp: results[10] as int?,
          shareRewardPoints: results[11] as int?,
          deletionRequests:
              results[12] as List<AdminAccountDeletionRequest>? ?? const [],
          failure: null,
        ),
      );
    } on YallaCashFailure catch (failure) {
      if (generation != _refreshGeneration) return;
      // Keep the currently displayed data, but DO NOT fake success: the
      // failure is stored in state so the UI can surface it.
      emit(
        state.copyWith(
          status: LoadStatus.failure,
          failure: failure,
        ),
      );
    } on Object catch (error, stackTrace) {
      if (generation != _refreshGeneration) return;
      emit(
        state.copyWith(
          status: LoadStatus.failure,
          failure: _unexpectedFailure(error, stackTrace),
        ),
      );
    }
  }

  /// `/admin/me`. A server that predates staff roles (404) or the demo
  /// repository (501) means full access, exactly as before roles existed.
  Future<AdminAccess> _loadAccess() async {
    try {
      return await PlatformApi(_repository).adminMe();
    } on YallaCashFailure catch (failure) {
      if (isPlatformUnavailable(failure)) return AdminAccess.legacy;
      rethrow;
    }
  }

  Future<bool> grantPoints(Customer customer, int points, String note) =>
      _run(() async {
        await _repository.grantCustomerPoints(
          customerId: customer.id,
          points: points,
          note: note,
        );
        await refresh();
      });

  Future<bool> deductPoints(Customer customer, int points, String note) =>
      _run(() async {
        await _repository.deductCustomerPoints(
          customerId: customer.id,
          points: points,
          note: note,
        );
        await refresh();
      });

  /// Carries out an account deletion. Returns what was done, or null when it
  /// was refused (the reason is in [AdminAppState.failure]).
  Future<CustomerDeletionResult?> deleteCustomer(String customerId,
      {bool confirmBalance = false}) async {
    CustomerDeletionResult? result;
    final ok = await _run(() async {
      result = await _repository.deleteCustomer(customerId,
          confirmBalance: confirmBalance);
      await refresh();
    });
    return ok ? result : null;
  }

  Future<bool> resolveCashRequest(
          CashRedemptionRequest request, bool approve) =>
      _run(() async {
        await _repository.resolveCashRequest(
            requestId: request.id, approve: approve);
        await refresh();
      });

  Future<bool> resolveProductRedemption(
          ProductRedemption redemption, bool approve) =>
      _run(() async {
        await _repository.resolveProductRedemption(
            redemptionId: redemption.id, approve: approve);
        await refresh();
      });

  /// Returns the recorded broadcast, or null when the request failed. The same
  /// [idempotencyKey] may be retried safely: the server returns the original.
  Future<NotificationBroadcast?> sendGeneralNotification({
    required String title,
    required String body,
    required String idempotencyKey,
  }) async {
    try {
      return await _repository.sendGeneralNotification(
        title: title,
        body: body,
        idempotencyKey: idempotencyKey,
      );
    } on Object {
      return null;
    }
  }

  /// Newest broadcasts first; a failed load shows an empty history.
  Future<List<NotificationBroadcast>> listNotificationBroadcasts() async {
    try {
      return await _repository.listNotificationBroadcasts();
    } on Object {
      return const [];
    }
  }

  /// The new store's id is assigned by the server, so the logo is uploaded
  /// only after the store has been created.
  Future<bool> createStore(
    PartnerStore store, {
    StoreLogoUpload? logo,
    StoreCoordinates? coordinates,
  }) =>
      _run(() async {
        final saved = await _repository.createStore(store);
        if (logo != null) await _repository.setStoreLogo(saved.id, logo);
        if (coordinates != null) await _saveCoordinates(saved.id, coordinates);
        await refresh();
      });

  /// Sent last, after everything else is saved. When it fails (e.g. a server
  /// that does not know coordinates yet) the list is still refreshed and the
  /// message says the store itself was saved, so it is not added twice.
  Future<void> _saveCoordinates(String storeId, StoreCoordinates? value) async {
    try {
      await _repository.setStoreCoordinates(storeId, value);
    } on YallaCashFailure catch (failure) {
      await refresh();
      throw YallaCashFailure(
        statusCode: failure.statusCode,
        code: 'coordinates_not_saved',
        message: 'تم حفظ المحل، لكن تعذر حفظ إحداثياته الآن. جرّب لاحقاً.',
        details: failure,
      );
    }
  }

  Future<bool> updateStore(
    PartnerStore store, {
    StoreLogoUpload? logo,
    bool removeLogo = false,
    ({StoreCoordinates? value})? coordinates,
  }) =>
      _run(() async {
        await _repository.updateStore(store);
        if (logo != null) {
          await _repository.setStoreLogo(store.id, logo);
        } else if (removeLogo) {
          await _repository.removeStoreLogo(store.id);
        }
        // Sent only when the admin changed it, as its own request.
        if (coordinates != null) {
          await _saveCoordinates(store.id, coordinates.value);
        }
        await refresh();
      });

  Future<bool> deleteStore(PartnerStore store) => _run(() async {
        await _repository.deleteStore(store.id);
        await refresh();
      });

  /// The server assigns new product ids, so an image is uploaded only after
  /// the product has been created.
  Future<bool> createProduct(DigitalProduct product,
          {StoreLogoUpload? image}) =>
      _run(() async {
        final saved = await _repository.createProduct(product);
        if (image != null) await _repository.setProductImage(saved.id, image);
        await refresh();
      });

  Future<bool> updateProduct(
    DigitalProduct product, {
    StoreLogoUpload? image,
    bool removeImage = false,
  }) =>
      _run(() async {
        await _repository.updateProduct(product);
        if (image != null) {
          await _repository.setProductImage(product.id, image);
        } else if (removeImage) {
          await _repository.removeProductImage(product.id);
        }
        await refresh();
      });

  Future<IssuedMerchantAccount?> createMerchantAccount({
    required String storeId,
    required String email,
    String? password,
    String? displayLabel,
  }) async {
    try {
      emit(state.copyWith(status: LoadStatus.loading, failure: null));
      final account = await _repository.createMerchantAccount(
        storeId: storeId,
        email: email,
        password: password,
        displayLabel: displayLabel,
      );
      await refresh();
      return account;
    } on YallaCashFailure catch (failure) {
      emit(state.copyWith(status: LoadStatus.failure, failure: failure));
      return null;
    } on Object catch (error, stackTrace) {
      emit(state.copyWith(
        status: LoadStatus.failure,
        failure: _unexpectedFailure(error, stackTrace),
      ));
      return null;
    }
  }

  /// Null when the preview cannot be loaded; nothing is changed by previewing.
  Future<MonthlySettlementPreview?> previewMonthlySettlement(
      String month) async {
    try {
      return await _repository.previewMonthlySettlement(month);
    } on Object {
      return null;
    }
  }

  /// Null when the run request fails. Successful merchants stay settled even
  /// when others fail, and the result lists each merchant's outcome.
  Future<MonthlySettlementRunResult?> runMonthlySettlement(String month) async {
    try {
      final result = await _repository.runMonthlySettlement(month);
      await refresh();
      return result;
    } on Object {
      return null;
    }
  }

  Future<List<MonthlySettlementRecord>> listMonthlySettlementHistory() async {
    try {
      return await _repository.listMonthlySettlementHistory();
    } on Object {
      return const [];
    }
  }

  Future<bool> settleStore(MerchantSettlementSummary settlement) =>
      _run(() async {
        await _repository.settleStore(
          storeId: settlement.storeId,
          periodStart: settlement.periodStart,
          periodEnd: settlement.periodEnd,
        );
        await refresh();
      });

  Future<bool> updatePointValue(double pointValueSyp) => _run(() async {
        final value = await _repository.updatePointValue(pointValueSyp);
        emit(state.copyWith(pointValueSyp: value));
        await refresh();
      });

  Future<bool> updateShareRewardPoints(int points) => _run(() async {
        final value = await _repository.updateShareRewardPoints(points);
        emit(state.copyWith(shareRewardPoints: value));
        await refresh();
      });

  Future<bool> updateMinCashWithdrawal(int amountSyp) => _run(() async {
        final value = await _repository.updateMinCashWithdrawal(amountSyp);
        emit(state.copyWith(minCashWithdrawalSyp: value));
        await refresh();
      });

  // ---- Store offers. These never touch the global status or failure.

  final _offersLoader = _StoreOffersLoader();

  /// Bumped on logout so late results from the old session are dropped.
  var _offersEpoch = 0;

  /// Admin preview images, held in memory only (never on disk), keyed by
  /// offer id and imageVersion so a new upload is fetched again. Concurrent
  /// requests share one download. Failed downloads are not cached.
  final Map<String, Future<OfferImageData>> _offerImages = {};
  static const _offerImageCacheSize = 40;

  /// Loads every offer of [storeId] into [AdminAppState.offersFor].
  Future<void> loadStoreOffers(String storeId) => _offersLoader.load(
        storeId: storeId,
        fetch: () => _repository.listAdminStoreOffers(storeId),
        isClosed: () => isClosed,
        update: (change) => _updateStoreOffers(storeId, change),
      );

  /// The server assigns the offer id, so the image is uploaded after the
  /// offer has been created.
  Future<bool> createOffer(
    String storeId,
    StoreOfferDraft draft, {
    StoreLogoUpload? image,
  }) =>
      _runOfferOperation(storeId, () async {
        final saved = await _repository.createOffer(storeId, draft);
        if (image != null) await _repository.setOfferImage(saved.id, image);
      });

  /// Applies [update] (skipped when empty), then the image change, if any.
  Future<bool> updateOffer(
    StoreOffer offer,
    StoreOfferUpdate update, {
    StoreLogoUpload? image,
    bool removeImage = false,
  }) =>
      _runOfferOperation(offer.storeId, () async {
        if (!update.isEmpty) await _repository.updateOffer(offer.id, update);
        if (image != null) {
          await _repository.setOfferImage(offer.id, image);
        } else if (removeImage) {
          await _repository.removeOfferImage(offer.id);
        }
      });

  /// Deletes exactly this offer.
  Future<bool> deleteOffer(StoreOffer offer) =>
      _runOfferOperation(offer.storeId, () async {
        await _repository.deleteOffer(offer.id);
      });

  /// Image bytes for [offer] from the authenticated admin preview endpoint,
  /// or null when the offer has no image. Throws [YallaCashFailure].
  Future<OfferImageData?> loadOfferImage(StoreOffer offer) {
    if (!offer.hasImage) return Future.value(null);
    final key = '${offer.id}@${offer.imageVersion}';
    final cached = _offerImages.remove(key);
    if (cached != null) {
      _offerImages[key] = cached; // most recently used goes last
      return cached;
    }
    final download = _repository.fetchAdminOfferImage(
      offer.id,
      imageVersion: offer.imageVersion,
    );
    _offerImages[key] = download;
    while (_offerImages.length > _offerImageCacheSize) {
      _offerImages.remove(_offerImages.keys.first);
    }
    download.then<void>((_) {}, onError: (Object _) {
      if (identical(_offerImages[key], download)) _offerImages.remove(key);
    });
    return download;
  }

  void _updateStoreOffers(
    String storeId,
    StoreOffersState Function(StoreOffersState current) change,
  ) =>
      emit(state.copyWith(
        storeOffers: _withStoreOffers(state.storeOffers, storeId, change),
      ));

  /// Runs an offer [action] with its own operation status on [storeId],
  /// then reloads that store's offers. The reload also runs after a failure,
  /// because the action may have partly succeeded (for example, the offer was
  /// created but its image upload failed). Returns true only on full success.
  Future<bool> _runOfferOperation(
    String storeId,
    Future<void> Function() action,
  ) async {
    final epoch = _offersEpoch;
    bool isCurrent() => !isClosed && epoch == _offersEpoch;

    _updateStoreOffers(
      storeId,
      (current) => current.copyWith(
        operationStatus: LoadStatus.loading,
        operationFailure: null,
      ),
    );
    YallaCashFailure? failure;
    try {
      await action();
    } on Object catch (error, stackTrace) {
      failure = _asFailure(error, stackTrace);
    }
    if (!isCurrent()) return false;
    await loadStoreOffers(storeId);
    if (!isCurrent()) return false;
    _updateStoreOffers(
      storeId,
      (current) => current.copyWith(
        operationStatus:
            failure == null ? LoadStatus.success : LoadStatus.failure,
        operationFailure: failure,
      ),
    );
    return failure == null;
  }

  Future<void> logout() async {
    await _repository.logout();
    _offersEpoch += 1;
    _offersLoader.reset();
    _offerImages.clear();
    emit(const AdminAppState());
  }

  /// Runs [action], emitting loading/success/failure states.
  ///
  /// Returns true only when the whole action (including its trailing
  /// refresh) completed without failure, so callers can distinguish real
  /// success from silent failures.
  Future<bool> _run(Future<void> Function() action) async {
    try {
      emit(state.copyWith(status: LoadStatus.loading, failure: null));
      await action();
      if (state.status == LoadStatus.loading) {
        emit(state.copyWith(status: LoadStatus.success, failure: null));
      }
      return state.failure == null;
    } on YallaCashFailure catch (failure) {
      emit(state.copyWith(status: LoadStatus.failure, failure: failure));
      return false;
    } on Object catch (error, stackTrace) {
      emit(state.copyWith(
        status: LoadStatus.failure,
        failure: _unexpectedFailure(error, stackTrace),
      ));
      return false;
    }
  }
}
