import 'package:flutter/material.dart' hide Banner;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_customer/src/customer_app.dart';
import 'package:yalla_cash_customer/src/features/home/secondary_ad_carousel.dart';
import 'package:yalla_cash_customer/src/features/proximity/proximity_controller.dart';
import 'package:yalla_cash_customer/src/features/proximity/proximity_settings_page.dart';
import 'package:yalla_cash_customer/src/features/stores_map/stores_map_page.dart';
import 'package:yalla_cash_customer/src/ui/customer_theme.dart';

/// Nearby-store notifications in the app: the invitation on Home, the settings
/// page with its permission flow, and what a tapped notification opens. When a
/// notification is shown is decided in Kotlin (ProximityRulesTest).

const _banner = AdminProximityBanner(
  isActive: true,
  title: 'اجعل عروض المحلات تصلك أينما كنت',
  description:
      'فعّل الموقع والتنبيهات لتعرف العروض القريبة منك، حتى عندما يكون التطبيق مغلقاً.',
  buttonLabel: 'فعّل الآن',
);

/// An Android phone: remembers what was asked and answers as the test says.
class _Phone implements ProximityPlatform {
  _Phone({this.playServices = true});

  final bool playServices;
  var decision = ProximityDecision.undecided;
  final granted = <ProximityPermission>{};
  final answers = <ProximityPermission, ProximityAnswer>{};
  var locationOn = true;
  final calls = <String>[];
  String? target;
  VoidCallback? opened;

  @override
  Future<ProximityStatus> status() async => ProximityStatus(
        playServices: playServices,
        decision: decision,
        notifications: granted.contains(ProximityPermission.notifications),
        preciseLocation: granted.contains(ProximityPermission.location),
        backgroundLocation: granted.contains(ProximityPermission.background),
        locationServices: locationOn,
      );

  @override
  Future<ProximityAnswer> request(ProximityPermission permission) async {
    calls.add('ask ${permission.name}');
    final answer = answers[permission] ?? ProximityAnswer.granted;
    if (answer == ProximityAnswer.granted) granted.add(permission);
    return answer;
  }

  @override
  Future<void> openSettings(ProximityPermission? permission) async =>
      calls.add('settings ${permission?.name ?? 'phone location'}');

  @override
  Future<ProximityStatus> enable(Uri baseUrl) {
    calls.add('enable $baseUrl');
    decision = ProximityDecision.enabled;
    return status();
  }

  @override
  Future<ProximityStatus> disable({required bool declined}) {
    calls.add(declined ? 'decline' : 'disable');
    decision =
        declined ? ProximityDecision.declined : ProximityDecision.disabled;
    return status();
  }

  @override
  Future<ProximityStatus> refresh(Uri baseUrl) {
    calls.add('refresh');
    return status();
  }

  @override
  Future<ProximityStatus> setAccount(String? customerId) {
    calls.add('account $customerId');
    return status();
  }

  @override
  Future<String?> takeTarget() async {
    final value = target;
    target = null;
    return value;
  }

  @override
  set onOpened(VoidCallback? handler) => opened = handler;
}

class _Repo extends InMemoryYallaCashRepository {
  _Repo(super.store);

  List<HomeAd> ads = const [];
  YallaCashFailure? failure;

  @override
  Future<List<HomeAd>> listHomeAds({String? governorateId}) async => ads;

  @override
  Future<ProximityConfig> getProximityConfig() async {
    if (failure case final error?) throw error;
    return super.getProximityConfig();
  }
}

void main() {
  late YallaCashStore store;
  late _Repo repo;
  late _Phone phone;
  late ProximityController controller;

  final invitation = find.byKey(const Key('proximity-invitation'));
  final toggle = find.byKey(const Key('proximity-switch'));

  setUp(() async {
    store = YallaCashStore.demo()..loginDemoCustomer();
    repo = _Repo(store);
    phone = _Phone();
    controller = ProximityController(
        repository: repo,
        baseUrl: Uri.parse('https://api.test'),
        platform: phone);
    await repo
        .updateDiscoverySettings(const DiscoverySettings(mapEnabled: true));
    await repo.updateProximityBanner(_banner);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Widget app(Widget home, {Brightness brightness = Brightness.light}) =>
      MaterialApp(
        theme: buildCustomerTheme(brightness),
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: home,
      );

  Future<void> pumpShell(WidgetTester tester, {double width = 400}) async {
    tester.view.physicalSize = Size(width, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final cubit = CustomerAppCubit(repo);
    addTearDown(cubit.close);
    await controller.setAccount('customer');
    await tester.pumpWidget(app(CustomerShell(
      cubit: cubit,
      state: cubit.state.copyWith(
        customer: store.currentCustomer,
        stores: store.stores.toList(),
      ),
      repository: repo,
      darkMode: false,
      onDarkModeChanged: (_) {},
      proximity: controller,
    )));
    await settle(tester);
  }

  Future<void> pumpPage(WidgetTester tester,
      {double width = 400,
      double textScale = 1,
      Brightness brightness = Brightness.light}) async {
    tester.view.physicalSize = Size(width, 1200);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await controller.setAccount('customer');
    await tester.pumpWidget(app(ProximitySettingsPage(controller: controller),
        brightness: brightness));
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, Object target) async {
    await tester.tap(switch (target) {
      final String text => find.text(text),
      final Finder finder => finder,
      _ => find.byKey(target as Key),
    });
    await settle(tester);
  }

  const accept = Key('proximity-disclosure-accept');
  const acceptBackground = Key('proximity-background-accept');

  group('invitation on Home', () {
    testWidgets('comes first, and only opens the settings', (tester) async {
      repo.ads = const [
        HomeAd(id: 'a', title: 'إعلان', imageUrl: 'https://cdn.example/a.png'),
      ];
      await pumpShell(tester);
      expect(invitation.hitTestable(), findsOneWidget);
      expect(find.text('فعّل الآن'), findsOneWidget);
      phone.calls.clear();
      await tap(tester, invitation);
      expect(find.byType(ProximitySettingsPage), findsOneWidget);
      expect(phone.calls.where((c) => c.startsWith('ask')), isEmpty);
      expect(tester.widget<Switch>(toggle).value, isFalse);
      tester.takeException(); // the advertisement's picture has no network
    });

    testWidgets('shows without any advertisement too', (tester) async {
      await pumpShell(tester);
      expect(invitation, findsOneWidget);
    });

    testWidgets('makes room for the advertisements once enabled',
        (tester) async {
      repo.ads = const [
        HomeAd(id: 'a', title: 'إعلان', imageUrl: 'https://cdn.example/a.png'),
      ];
      await pumpShell(tester);
      await tap(tester, invitation);
      await tap(tester, toggle);
      await tap(tester, accept);
      await tap(tester, acceptBackground);
      expect(tester.widget<Switch>(toggle).value, isTrue);
      await tester.pageBack();
      await settle(tester);
      expect(invitation, findsNothing);
      expect(find.byType(SecondaryAdCarousel), findsOneWidget);
      tester.takeException();
    });

    for (final decision in [
      ProximityDecision.enabled,
      ProximityDecision.disabled,
      ProximityDecision.declined,
    ]) {
      testWidgets('is gone when the customer answered: ${decision.name}',
          (tester) async {
        phone.decision = decision;
        await pumpShell(tester);
        expect(invitation, findsNothing);
        // The settings stay available in the drawer.
        tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
        await settle(tester);
        // Enabled without Android's permissions does not work, and says so.
        expect(
            find.text(decision == ProximityDecision.enabled
                ? 'لا تعمل: ينقصها إذن من الهاتف'
                : 'متوقفة'),
            findsOneWidget);
        await tap(tester, 'تنبيهات المتاجر القريبة');
        expect(find.byType(ProximitySettingsPage), findsOneWidget);
      });
    }

    testWidgets('follows the administrator and the phone', (tester) async {
      await repo.updateProximityBanner(const AdminProximityBanner(
          title: 't', description: 'd', buttonLabel: 'b'));
      await pumpShell(tester);
      expect(invitation, findsNothing);

      await repo.updateProximityBanner(_banner);
      await controller.load();
      await settle(tester);
      expect(invitation, findsOneWidget);

      // The emergency switch: no invitation and no settings row.
      await repo.updateDiscoverySettings(const DiscoverySettings());
      await controller.load();
      await settle(tester);
      expect(invitation, findsNothing);
      expect(controller.hasSettings, isFalse);
    });

    testWidgets('never appears without Google Play services', (tester) async {
      phone = _Phone(playServices: false);
      controller = ProximityController(
          repository: repo,
          baseUrl: Uri.parse('https://api.test'),
          platform: phone);
      await pumpShell(tester);
      expect(invitation, findsNothing);
    });

    for (final width in [320.0, 412.0]) {
      testWidgets('fits ${width}dp', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpShell(tester, width: width);
        expect(invitation, findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('settings', () {
    testWidgets('explains first, then asks one permission at a time',
        (tester) async {
      await pumpPage(tester);
      phone.calls.clear();
      await tap(tester, toggle);
      expect(
          find.textContaining('حتى عندما يكون التطبيق مغلقاً'), findsWidgets);
      expect(phone.calls, isEmpty);
      await tap(tester, accept);
      expect(phone.calls, ['ask notifications', 'ask location']);
      expect(find.textContaining('السماح طوال الوقت'), findsWidgets);
      await tap(tester, acceptBackground);
      expect(phone.calls, [
        'ask notifications',
        'ask location',
        'ask background',
        'enable https://api.test',
      ]);
      expect(find.text('مفعّلة'), findsOneWidget);
    });

    testWidgets('"not now" asks Android nothing and is remembered',
        (tester) async {
      await pumpPage(tester);
      phone.calls.clear();
      await tap(tester, toggle);
      await tap(tester, 'ليس الآن');
      expect(phone.calls, ['decline']);
      expect(controller.invitation, isNull);
      expect(tester.widget<Switch>(toggle).value, isFalse);
    });

    for (final denied in ProximityPermission.values) {
      testWidgets('denied ${denied.name}: stops there, browsing still works',
          (tester) async {
        phone.answers[denied] = ProximityAnswer.denied;
        await pumpPage(tester);
        phone.calls.clear();
        await tap(tester, toggle);
        await tap(tester, accept);
        if (denied == ProximityPermission.background) {
          await tap(tester, acceptBackground);
        }
        expect(phone.calls.last, 'decline');
        expect(phone.calls[phone.calls.length - 2], 'ask ${denied.name}');
        expect(phone.calls.any((c) => c.startsWith('enable')), isFalse);
        expect(find.byType(SnackBar), findsOneWidget);

        // Only the customer's own new tap asks again.
        phone.answers.clear();
        await tester.pump(const Duration(seconds: 5));
        await tap(tester, toggle);
        await tap(tester, accept);
        await tap(tester, acceptBackground);
        expect(controller.status.enabled, isTrue);
      });
    }

    testWidgets('blocked by Android: offers its settings', (tester) async {
      phone.answers[ProximityPermission.location] = ProximityAnswer.blocked;
      await pumpPage(tester);
      await tap(tester, toggle);
      await tap(tester, accept);
      await tap(tester, const Key('proximity-open-settings'));
      expect(phone.calls.last, 'settings location');
    });

    testWidgets('a permission revoked later is shown and can be repaired',
        (tester) async {
      phone
        ..decision = ProximityDecision.enabled
        ..granted.addAll(
            [ProximityPermission.notifications, ProximityPermission.location]);
      await pumpPage(tester);
      expect(find.text('لا تعمل: ينقصها إذن من الهاتف'), findsOneWidget);
      // Refusing the repair does not change the customer's choice.
      phone.answers[ProximityPermission.background] = ProximityAnswer.denied;
      await tap(tester, const Key('proximity-repair'));
      await tap(tester, accept);
      await tap(tester, acceptBackground);
      expect(phone.decision, ProximityDecision.enabled);
      phone.answers.clear();
      await tester.pump(const Duration(seconds: 5));
      await tap(tester, const Key('proximity-repair'));
      await tap(tester, accept);
      await tap(tester, acceptBackground);
      expect(find.text('مفعّلة'), findsOneWidget);
    });

    testWidgets('returning from Android reads the permissions again',
        (tester) async {
      phone
        ..decision = ProximityDecision.enabled
        ..granted.addAll(ProximityPermission.values);
      await pumpPage(tester);
      expect(find.text('مفعّلة'), findsOneWidget);
      phone.granted.remove(ProximityPermission.location);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(find.text('لا تعمل: ينقصها إذن من الهاتف'), findsOneWidget);
    });

    testWidgets('the phone\'s location switch', (tester) async {
      phone
        ..decision = ProximityDecision.enabled
        ..granted.addAll(ProximityPermission.values)
        ..locationOn = false;
      await pumpPage(tester);
      await tap(tester, const Key('proximity-location-on'));
      expect(phone.calls.last, 'settings phone location');
    });

    testWidgets('switching off and on again', (tester) async {
      phone
        ..decision = ProximityDecision.enabled
        ..granted.addAll(ProximityPermission.values);
      await pumpPage(tester);
      await tap(tester, toggle);
      expect(phone.calls.last, 'disable');
      await tap(tester, toggle);
      await tap(tester, accept);
      expect(phone.decision, ProximityDecision.enabled,
          reason: 'with the permissions still there nothing else is explained');
    });

    testWidgets('switched off by Yalla Cash: can be turned off, not on',
        (tester) async {
      await repo.updateDiscoverySettings(const DiscoverySettings());
      phone.decision = ProximityDecision.enabled;
      await pumpPage(tester);
      expect(find.text('الميزة متوقفة حالياً من يلا كاش'), findsOneWidget);
      await tap(tester, toggle);
      expect(phone.decision, ProximityDecision.disabled);
      expect(tester.widget<Switch>(toggle).onChanged, isNull);
    });

    testWidgets('an unsupported phone is told so', (tester) async {
      phone = _Phone(playServices: false);
      controller = ProximityController(
          repository: repo,
          baseUrl: Uri.parse('https://api.test'),
          platform: phone);
      await pumpPage(tester);
      expect(find.byKey(const Key('proximity-unsupported')), findsOneWidget);
      expect(toggle, findsNothing);
    });

    for (final (width, scale, brightness) in [
      (320.0, 2.0, Brightness.light),
      (412.0, 1.0, Brightness.dark),
    ]) {
      testWidgets('fits ${width}dp at ${scale}x $brightness', (tester) async {
        phone.decision = ProximityDecision.enabled;
        await pumpPage(tester,
            width: width, textScale: scale, brightness: brightness);
        expect(tester.takeException(), isNull);
        await tap(tester, toggle);
        await tap(tester, toggle);
        expect(find.byKey(const Key('proximity-disclosure')), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('tapped notification', () {
    testWidgets('one store opens its page, also outside the saved city',
        (tester) async {
      final target =
          store.stores.firstWhere((s) => s.isActive && s.cityId != null);
      phone.target = target.id;
      await pumpShell(tester);
      expect(
          tester
              .widget<StoreDetailsPage>(find.byType(StoreDetailsPage))
              .store
              .id,
          target.id);
      expect(phone.target, isNull);
    });

    testWidgets('several stores open the list of nearby stores',
        (tester) async {
      store.updateCustomerCity('city-idlib');
      await pumpShell(tester);
      expect(find.byType(StoresMapPage), findsNothing);
      // Two stores of a city the customer did not choose, not the first ones
      // of its list.
      final mine = store.currentCustomer!.cityId;
      final away = store.stores
          .where((s) => s.isActive && s.cityId != null && s.cityId != mine)
          .toList();
      final city = away
          .map((s) => s.cityId)
          .firstWhere((c) => away.where((s) => s.cityId == c).length > 2);
      final announced = [
        for (final s in away.where((s) => s.cityId == city).skip(1).take(2))
          s.id
      ];
      phone.target = announced.join(',');
      phone.opened!();
      await settle(tester);
      expect(find.byType(StoresMapPage), findsOneWidget);
      double top(String id) =>
          tester.getTopLeft(find.byKey(ValueKey('map-store-$id'))).dy;
      expect(top(announced.first), lessThan(top(announced.last)));
      final listed = tester
          .widgetList(find.descendant(
              of: find.byKey(const Key('map-store-list')),
              matching: find.byWidgetPredicate((w) =>
                  '${w.key}'.contains('map-store-') &&
                  w.key is ValueKey<String>)))
          .map((w) => (w.key! as ValueKey<String>).value)
          .toList();
      expect(listed.take(2), announced.map((id) => 'map-store-$id'));
      // Looking is not choosing.
      expect(store.currentCustomer!.cityId, mine);
    });

    testWidgets('a store that is gone opens the list instead', (tester) async {
      phone.target = 'removed';
      await pumpShell(tester);
      expect(find.byType(StoresMapPage), findsOneWidget);
    });
  });

  group('account and server', () {
    test('signing out, the same customer, an older server', () async {
      await controller.setAccount('a');
      await controller.setAccount('a');
      await controller.setAccount(null);
      await controller.setAccount('b');
      expect(phone.calls.where((c) => c.startsWith('account')),
          ['account a', 'account null', 'account b']);

      expect(controller.invitation, isNotNull);
      // No connection: what is known stays.
      repo.failure =
          const YallaCashFailure(code: 'network_error', message: 'offline');
      await controller.load();
      expect(controller.invitation, isNotNull);
      // A server without the feature: nothing is offered.
      repo.failure = const YallaCashFailure(
          statusCode: 404, code: 'not_found', message: 'none');
      await controller.load();
      expect(controller.invitation, isNull);
    });

    test('the Android part is refreshed only while enabled', () async {
      await controller.setAccount('a');
      expect(phone.calls, isNot(contains('refresh')));
      phone.decision = ProximityDecision.enabled;
      await controller.reloadStatus();
      await controller.load();
      expect(phone.calls.last, 'refresh');
    });

    testWidgets('the whole app: demo sign-in and sign-out', (tester) async {
      // A phone: the demo button of debug builds needs its height.
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 860);
      addTearDown(tester.view.reset);
      final demo = YallaCashStore.demo();
      await tester.pumpWidget(
          YallaCashCustomerApp(store: demo, proximityPlatform: phone));
      await settle(tester);
      expect(phone.calls, isEmpty);
    });
  });

  group('Android channel', () {
    const channel = MethodChannel('yallacash/proximity');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('a platform without it has no feature', () async {
      final platform = AndroidProximityPlatform();
      expect((await platform.status()).supported, isFalse);
      expect(await platform.takeTarget(), isNull);
    });

    test('reads Android\'s answers', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        return switch (call.method) {
          'requestPermission' => 'blocked',
          _ => {
              'playServices': true,
              'decision': 'enabled',
              'notifications': true,
              'preciseLocation': true,
              'backgroundLocation': false,
              'locationServices': true,
              'hasSettings': true,
            },
        };
      });
      final platform = AndroidProximityPlatform();
      final status = await platform.status();
      expect(status.enabled, isTrue);
      expect(status.permitted, isFalse);
      expect(await platform.request(ProximityPermission.background),
          ProximityAnswer.blocked);
    });
  });
}
