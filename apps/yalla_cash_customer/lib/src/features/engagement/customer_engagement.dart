import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';

/// Feature flags and minimal usage analytics for the signed-in customer.
///
/// What is recorded: app opens (one per session), tab views, store and
/// offer views, and notification opens (one per notification). Never typed
/// text, passwords, codes, phone numbers or location. Nothing is queued or
/// sent unless the server's `analytics` flag is on; the server also keeps
/// at most one `notification_open` per notification and one `app_open` per
/// session, so retries can never double count.
class CustomerEngagement extends ChangeNotifier {
  CustomerEngagement({
    required this.api,
    this.platform,
    this.appVersion,
    Random? random,
    DateTime Function()? clock,
    this.flushDelay = const Duration(seconds: 15),
    this.sessionTimeout = const Duration(minutes: 30),
  })  : _random = random ?? Random.secure(),
        _clock = clock ?? DateTime.now {
    _sessionId = _uuid();
  }

  final PlatformApi api;
  final String? platform;
  final String? appVersion;
  final Duration flushDelay;

  /// A return after this long in the background starts a new session.
  final Duration sessionTimeout;

  static const _batchSize = 50;
  static const _flushAt = 20;
  static const _maxQueued = 200;

  final Random _random;
  final DateTime Function() _clock;

  FeatureFlags _flags = const FeatureFlags();
  bool _flagsLoaded = false;
  String? _accountId;
  late String _sessionId;
  final _queue = <AppEvent>[];
  final _openedBroadcasts = <String>{};
  Timer? _timer;
  bool _sending = false;
  bool _serverMissing = false;
  DateTime? _pausedAt;

  FeatureFlags get flags => _flags;
  String get sessionId => _sessionId;

  /// Events waiting to be sent (tests and diagnostics).
  List<AppEvent> get pending => List.unmodifiable(_queue);

  /// Sign-in, sign-out and account switches: nothing from one account is
  /// ever sent with another account's session.
  Future<void> setAccount(String? accountId) async {
    if (accountId == _accountId) return;
    _accountId = accountId;
    _timer?.cancel();
    _queue.clear();
    _openedBroadcasts.clear();
    _flagsLoaded = false;
    _serverMissing = false;
    if (_flags != const FeatureFlags()) {
      _flags = const FeatureFlags();
      notifyListeners();
    }
    if (accountId == null) return;
    _sessionId = _uuid();
    track('app_open');
    await reloadFlags();
  }

  Future<void> reloadFlags() async {
    final account = _accountId;
    if (account == null) return;
    FeatureFlags flags;
    try {
      flags = await api.features();
    } on Object {
      flags = const FeatureFlags();
    }
    if (_accountId != account) return;
    _flagsLoaded = true;
    if (!flags.analytics) _queue.clear();
    final changed = !_sameFlags(flags, _flags);
    _flags = flags;
    if (changed) notifyListeners();
    if (_queue.isNotEmpty) _schedule();
  }

  /// Queues one event. Before the flags arrive, events wait; they are
  /// dropped if analytics turns out to be off.
  void track(
    String name, {
    String? screen,
    String? storeId,
    String? offerId,
    String? broadcastId,
  }) {
    if (_accountId == null || _serverMissing) return;
    if (_flagsLoaded && !_flags.analytics) return;
    if (!AppEvent.names.contains(name)) return;
    if (name == 'notification_open' &&
        (broadcastId == null || !_openedBroadcasts.add(broadcastId))) {
      return;
    }
    _queue.add(AppEvent(
      eventId: _uuid(),
      name: name,
      occurredAt: _clock(),
      screen: screen,
      storeId: storeId,
      offerId: offerId,
      broadcastId: broadcastId,
    ));
    if (_queue.length > _maxQueued) {
      _queue.removeRange(0, _queue.length - _maxQueued);
    }
    if (!_flagsLoaded) return;
    if (_queue.length >= _flushAt) {
      unawaited(flush());
    } else {
      _schedule();
    }
  }

  /// A push or inbox notification the customer opened.
  void notificationOpened(String? broadcastId) {
    if (broadcastId == null || broadcastId.isEmpty) return;
    track('notification_open', broadcastId: broadcastId);
  }

  void screenViewed(String screen) => track('screen_view', screen: screen);

  void appPaused() {
    _pausedAt = _clock();
    unawaited(flush());
  }

  void appResumed() {
    final pausedAt = _pausedAt;
    _pausedAt = null;
    if (_accountId == null || pausedAt == null) return;
    if (_clock().difference(pausedAt) >= sessionTimeout) {
      _sessionId = _uuid();
      track('app_open');
    }
    unawaited(reloadFlags());
  }

  Future<void> flush() async {
    _timer?.cancel();
    final account = _accountId;
    if (_sending || _queue.isEmpty || account == null || !_flagsLoaded) {
      return;
    }
    if (!_flags.analytics) {
      _queue.clear();
      return;
    }
    _sending = true;
    final batch = _queue.take(_batchSize).toList(growable: false);
    final session = _sessionId;
    var scheduleNext = true;
    try {
      await api.sendEvents(
        sessionId: session,
        events: batch,
        platform: platform,
        appVersion: appVersion,
      );
      _queue.removeWhere(batch.contains);
    } on YallaCashFailure catch (e) {
      if (isPlatformUnavailable(e)) {
        // An older server: stop collecting for this account.
        _serverMissing = true;
        _queue.clear();
        scheduleNext = false;
      } else if (e.statusCode == 400) {
        _queue.removeWhere(batch.contains);
      } else {
        scheduleNext = false; // network or server trouble: try again later
      }
    } on Object {
      scheduleNext = false;
    } finally {
      _sending = false;
    }
    if (_accountId == account && _queue.isNotEmpty && scheduleNext) _schedule();
  }

  void _schedule() {
    if (_timer?.isActive ?? false) return;
    _timer = Timer(flushDelay, () => unawaited(flush()));
  }

  /// RFC 4122 version 4.
  String _uuid() {
    final b = List<int>.generate(16, (_) => _random.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
        '${h.substring(16, 20)}-${h.substring(20)}';
  }

  static bool _sameFlags(FeatureFlags a, FeatureFlags b) =>
      a.analytics == b.analytics &&
      a.storeRatings == b.storeRatings &&
      a.personalizedOffers == b.personalizedOffers &&
      a.merchantTeams == b.merchantTeams;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

/// Makes [CustomerEngagement] available to every route; widgets that read
/// it rebuild when the flags change.
class CustomerEngagementScope extends InheritedNotifier<CustomerEngagement> {
  const CustomerEngagementScope({
    required CustomerEngagement engagement,
    required super.child,
    super.key,
  }) : super(notifier: engagement);

  static CustomerEngagement? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<CustomerEngagementScope>()
      ?.notifier;

  /// For callbacks: no rebuild dependency.
  static CustomerEngagement? read(BuildContext context) => context
      .getInheritedWidgetOfExactType<CustomerEngagementScope>()
      ?.notifier;
}
