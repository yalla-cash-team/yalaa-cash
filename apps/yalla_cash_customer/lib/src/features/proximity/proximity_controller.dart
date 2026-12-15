import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';

/// What the customer chose about nearby-store notifications. Nothing runs
/// before [enabled].
enum ProximityDecision { undecided, enabled, disabled, declined }

enum ProximityPermission { notifications, location, background }

/// Android's answer to one permission question. [blocked]: Android no longer
/// shows the question, only its settings can change it.
enum ProximityAnswer { granted, denied, blocked }

/// The state on this phone, read from the Android part.
class ProximityStatus {
  const ProximityStatus({
    this.available = true,
    this.playServices = true,
    this.decision = ProximityDecision.undecided,
    this.notifications = false,
    this.preciseLocation = false,
    this.backgroundLocation = false,
    this.locationServices = true,
    this.hasSettings = true,
  });

  /// Not an Android phone: the feature does not exist there.
  static const unavailable = ProximityStatus(available: false);

  factory ProximityStatus.fromMap(Map<Object?, Object?> map) => ProximityStatus(
        playServices: map['playServices'] == true,
        decision: ProximityDecision.values
                .where((d) => d.name == map['decision'])
                .firstOrNull ??
            ProximityDecision.undecided,
        notifications: map['notifications'] == true,
        preciseLocation: map['preciseLocation'] == true,
        backgroundLocation: map['backgroundLocation'] == true,
        locationServices: map['locationServices'] == true,
        hasSettings: map['hasSettings'] == true,
      );

  final bool available;

  /// Google Play services, which detect arriving at a store.
  final bool playServices;
  final ProximityDecision decision;
  final bool notifications;
  final bool preciseLocation;
  final bool backgroundLocation;

  /// The phone's own location switch.
  final bool locationServices;

  /// Whether the stores were downloaded and are still recent.
  final bool hasSettings;

  bool get supported => available && playServices;
  bool get enabled => decision == ProximityDecision.enabled;
  bool get permitted => notifications && preciseLocation && backgroundLocation;
}

/// The Android part, replaceable in tests.
abstract interface class ProximityPlatform {
  Future<ProximityStatus> status();
  Future<ProximityAnswer> request(ProximityPermission permission);

  /// Opens Android's page for [permission], or the phone's location switch.
  Future<void> openSettings(ProximityPermission? permission);
  Future<ProximityStatus> enable(Uri baseUrl);
  Future<ProximityStatus> disable({required bool declined});
  Future<ProximityStatus> refresh(Uri baseUrl);
  Future<ProximityStatus> setAccount(String? customerId);

  /// The stores of a tapped notification, separated by commas, or null without
  /// a tap. Each tap is returned once.
  Future<String?> takeTarget();
  set onOpened(VoidCallback? handler);
}

class AndroidProximityPlatform implements ProximityPlatform {
  AndroidProximityPlatform();

  static const _channel = MethodChannel('yallacash/proximity');

  Future<ProximityStatus> _status(String method, [Object? arguments]) async {
    try {
      final map =
          await _channel.invokeMapMethod<Object?, Object?>(method, arguments);
      return map == null
          ? ProximityStatus.unavailable
          : ProximityStatus.fromMap(map);
    } on MissingPluginException {
      return ProximityStatus.unavailable;
    } on PlatformException catch (error) {
      debugPrint('PROXIMITY: $method failed (${error.message})');
      return ProximityStatus.unavailable;
    }
  }

  @override
  Future<ProximityStatus> status() => _status('status');

  @override
  Future<ProximityAnswer> request(ProximityPermission permission) async {
    final answer = await _channel
        .invokeMethod<String>('requestPermission', {'kind': permission.name});
    return ProximityAnswer.values.where((a) => a.name == answer).firstOrNull ??
        ProximityAnswer.denied;
  }

  @override
  Future<void> openSettings(ProximityPermission? permission) =>
      _channel.invokeMethod<void>('openSettings', {
        'kind': switch (permission) {
          null => 'location',
          ProximityPermission.notifications => 'notifications',
          _ => 'app',
        },
      });

  @override
  Future<ProximityStatus> enable(Uri baseUrl) =>
      _status('enable', {'baseUrl': '$baseUrl'});

  @override
  Future<ProximityStatus> disable({required bool declined}) =>
      _status('disable', {'declined': declined});

  @override
  Future<ProximityStatus> refresh(Uri baseUrl) =>
      _status('refresh', {'baseUrl': '$baseUrl'});

  @override
  Future<ProximityStatus> setAccount(String? customerId) =>
      _status('setAccount', {'id': customerId});

  @override
  Future<String?> takeTarget() async {
    try {
      return await _channel.invokeMethod<String>('takeTarget');
    } on MissingPluginException {
      return null;
    }
  }

  @override
  set onOpened(VoidCallback? handler) =>
      _channel.setMethodCallHandler(handler == null
          ? null
          : (call) async {
              if (call.method == 'opened') handler();
            });
}

/// Nearby-store notifications as the app's screens see them.
class ProximityController extends ChangeNotifier {
  ProximityController({
    required this.repository,
    required this.baseUrl,
    ProximityPlatform? platform,
  }) : platform = platform ?? AndroidProximityPlatform();

  final YallaCashRepository repository;

  /// The API the Android part reads the stores from.
  final Uri baseUrl;
  final ProximityPlatform platform;

  ProximityStatus _status = ProximityStatus.unavailable;
  ProximityStatus get status => _status;

  ProximityConfig _config = ProximityConfig.disabled;

  /// The administrator's switch and banner.
  ProximityConfig get config => _config;

  String? _account;
  var _disposed = false;

  /// The invitation on Home: only while the customer never answered it. After
  /// enabling, refusing or switching off it is not shown again; the feature
  /// stays in the settings.
  ProximityBanner? get invitation => _config.enabled &&
          _status.supported &&
          _status.decision == ProximityDecision.undecided
      ? _config.banner
      : null;

  /// Whether the settings have anything to offer.
  bool get hasSettings =>
      _status.available && (_config.enabled || _status.enabled);

  /// One line for the settings page and the side menu: "on" only when it
  /// really works.
  String get summary {
    if (!_config.enabled) return 'الميزة موقّفة هلأ من يلا كاش';
    if (!_status.enabled) return 'موقّفة';
    if (!_status.permitted) return 'ما عم تشتغل: ناقصها إذن من الموبايل';
    if (!_status.locationServices) return 'ما عم تشتغل: خدمة الموقع مسكّرة';
    if (!_status.hasSettings) return 'رح تشتغل لما يرجع النت';
    return 'مفعّلة';
  }

  void _set(ProximityStatus status, [ProximityConfig? config]) {
    if (_disposed) return;
    _status = status;
    _config = config ?? _config;
    notifyListeners();
  }

  /// Follows the signed-in customer; null after signing out.
  Future<void> setAccount(String? customerId) async {
    if (customerId == _account) return;
    _account = customerId;
    _set(await platform.setAccount(customerId));
    if (customerId != null) await load();
  }

  /// Reads the administrator's settings and this phone's state. Without a
  /// connection, or on an older server, the app simply goes on.
  Future<void> load() async {
    if (_account == null || !_status.available) return;
    var config = _config;
    try {
      config = await repository.getProximityConfig();
    } on YallaCashFailure catch (failure) {
      if (failure.statusCode == 404) config = ProximityConfig.disabled;
    } on Object catch (error) {
      debugPrint('PROXIMITY: settings not loaded ($error)');
    }
    if (_disposed) return;
    _set(_status, config);
    _set(await (_status.enabled
        ? platform.refresh(baseUrl)
        : platform.status()));
  }

  Future<void> reloadStatus() async {
    if (_status.available) _set(await platform.status());
  }

  Future<void> enable() async => _set(await platform.enable(baseUrl));

  /// [declined]: refused while activating, rather than switched off.
  Future<void> disable({bool declined = false}) async =>
      _set(await platform.disable(declined: declined));

  /// [handler] gets every tapped notification: a store id, or null for the
  /// list of nearby stores. Pass null when no screen can open them.
  void handleTaps(void Function(List<String> storeIds)? handler) {
    if (handler == null) {
      platform.onOpened = null;
      return;
    }
    Future<void> deliver() async {
      final target = await platform.takeTarget();
      if (target == null) return;
      handler([
        for (final id in target.split(','))
          if (id.isNotEmpty) id,
      ]);
    }

    platform.onOpened = () => unawaited(deliver());
    unawaited(deliver());
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
