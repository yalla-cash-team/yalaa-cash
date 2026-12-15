import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_customer/src/features/engagement/customer_engagement.dart';
import 'package:yalla_cash_customer/src/features/engagement/engagement_widgets.dart';

typedef Handler = Object? Function(Map<String, Object?>? body);

class _Repo extends InMemoryYallaCashRepository {
  _Repo(this.routes) : super(YallaCashStore.demo());

  final Map<String, Handler> routes;
  final calls = <(String, Map<String, Object?>?)>[];

  @override
  Future<Object?> platformRequest(
    String method,
    String path, {
    Map<String, Object?>? query,
    Map<String, Object?>? body,
  }) async {
    calls.add(('$method $path', body));
    final handler = routes['$method $path'];
    if (handler == null) {
      throw const YallaCashFailure(
          statusCode: 404, code: 'not_found', message: 'Not Found');
    }
    return handler(body);
  }

  List<Map<String, Object?>> get sentBatches => [
        for (final c in calls)
          if (c.$1 == 'POST /customer/events') c.$2!,
      ];

  List<Map<String, Object?>> get sentEvents => [
        for (final b in sentBatches)
          for (final e in b['events']! as List) e as Map<String, Object?>,
      ];
}

Map<String, Handler> _routes({
  bool analytics = true,
  bool ratings = false,
  bool offers = false,
}) =>
    {
      'GET /app/features': (_) => {
            'analytics': analytics,
            'storeRatings': ratings,
            'personalizedOffers': offers,
          },
      'POST /customer/events': (body) =>
          {'accepted': (body!['events']! as List).length},
    };

final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');

void main() {
  group('CustomerEngagement analytics', () {
    test('flag off: nothing is queued or sent', () async {
      final repo = _Repo(_routes(analytics: false));
      final e = CustomerEngagement(api: PlatformApi(repo));
      await e.setAccount('c1');
      e.screenViewed('wallet');
      e.notificationOpened('b1');
      await e.flush();

      expect(e.pending, isEmpty);
      expect(repo.sentBatches, isEmpty);
      e.dispose();
    });

    test('flag on: one app_open, then batched events with UUID ids',
        () async {
      final repo = _Repo(_routes());
      final e = CustomerEngagement(api: PlatformApi(repo), platform: 'android');
      await e.setAccount('c1');
      e.screenViewed('wallet');
      e.track('store_view', storeId: 's1');
      await e.flush();

      expect(repo.sentBatches, hasLength(1));
      final batch = repo.sentBatches.single;
      expect(batch['sessionId'], e.sessionId);
      expect(batch['platform'], 'android');
      final names = [for (final ev in repo.sentEvents) ev['name']];
      expect(names, ['app_open', 'screen_view', 'store_view']);
      for (final ev in repo.sentEvents) {
        expect(ev['eventId'], matches(_uuid));
        // Only identifiers: never text, location or contact details.
        expect(
            ev.keys,
            everyElement(isIn(const [
              'eventId',
              'name',
              'occurredAt',
              'screen',
              'storeId',
              'offerId',
              'broadcastId',
            ])));
      }
      expect(e.pending, isEmpty);
      e.dispose();
    });

    test('a notification counts as opened once, whatever the path', () async {
      final repo = _Repo(_routes());
      final e = CustomerEngagement(api: PlatformApi(repo));
      await e.setAccount('c1');
      e.notificationOpened('b1'); // push tap
      e.notificationOpened('b1'); // the same one from the inbox
      e.notificationOpened('b2');
      e.notificationOpened(null);
      await e.flush();

      final opens = [
        for (final ev in repo.sentEvents)
          if (ev['name'] == 'notification_open') ev['broadcastId'],
      ];
      expect(opens, ['b1', 'b2']);
      // Opening notifications is not an app launch.
      expect(repo.sentEvents.where((ev) => ev['name'] == 'app_open'),
          hasLength(1));
      e.dispose();
    });

    test('a push tapped before the flags arrive is kept, then sent', () async {
      final features = Completer<Object?>();
      final repo = _Repo({
        ..._routes(),
        'GET /app/features': (_) => features.future,
      });
      final e = CustomerEngagement(api: PlatformApi(repo));
      final loading = e.setAccount('c1');
      e.notificationOpened('b1');
      await e.flush(); // flags unknown: nothing is sent yet
      expect(repo.sentBatches, isEmpty);

      features.complete({'analytics': true});
      await loading;
      await e.flush();
      expect([for (final ev in repo.sentEvents) ev['name']],
          ['app_open', 'notification_open']);
      e.dispose();
    });

    test('events waiting for the flags are dropped when analytics is off',
        () async {
      final features = Completer<Object?>();
      final repo = _Repo({
        ..._routes(),
        'GET /app/features': (_) => features.future,
      });
      final e = CustomerEngagement(api: PlatformApi(repo));
      final loading = e.setAccount('c1');
      e.notificationOpened('b1');
      features.complete({'analytics': false});
      await loading;
      await e.flush();

      expect(e.pending, isEmpty);
      expect(repo.sentBatches, isEmpty);
      e.dispose();
    });

    test('switching accounts drops the old queue and starts a new session',
        () async {
      final repo = _Repo(_routes());
      final e = CustomerEngagement(
          api: PlatformApi(repo), flushDelay: const Duration(hours: 1));
      await e.setAccount('c1');
      final first = e.sessionId;
      e.screenViewed('wallet');
      await e.setAccount('c2');
      await e.flush();

      expect(e.sessionId, isNot(first));
      expect(repo.sentBatches.single['sessionId'], e.sessionId);
      expect([for (final ev in repo.sentEvents) ev['name']], ['app_open']);

      await e.setAccount(null);
      e.screenViewed('home');
      expect(e.pending, isEmpty);
      expect(e.flags.analytics, isFalse);
      e.dispose();
    });

    test('an older server without the endpoint stops collection', () async {
      final repo = _Repo({
        'GET /app/features': (_) => {'analytics': true},
      });
      final e = CustomerEngagement(api: PlatformApi(repo));
      await e.setAccount('c1');
      await e.flush();
      e.screenViewed('wallet');

      expect(e.pending, isEmpty);
      expect(repo.calls.where((c) => c.$1 == 'POST /customer/events'),
          hasLength(1));
      e.dispose();
    });

    test('a network failure keeps the events for the next attempt', () async {
      var fail = true;
      final repo = _Repo({
        ..._routes(),
        'POST /customer/events': (body) {
          if (fail) {
            throw const YallaCashFailure(
                code: 'network_error', message: 'offline');
          }
          return {'accepted': 1};
        },
      });
      final e = CustomerEngagement(api: PlatformApi(repo));
      await e.setAccount('c1');
      await e.flush();
      expect(e.pending, hasLength(1));

      fail = false;
      await e.flush();
      expect(e.pending, isEmpty);
      e.dispose();
    });

    test('a long background pause starts a new session with one app_open',
        () async {
      var now = DateTime(2026, 12, 15, 10);
      final repo = _Repo(_routes());
      final e = CustomerEngagement(api: PlatformApi(repo), clock: () => now);
      await e.setAccount('c1');
      final first = e.sessionId;

      e.appPaused();
      now = now.add(const Duration(minutes: 5));
      e.appResumed();
      expect(e.sessionId, first);

      e.appPaused();
      now = now.add(const Duration(minutes: 31));
      e.appResumed();
      await Future<void>.delayed(Duration.zero);
      await e.flush();
      expect(e.sessionId, isNot(first));
      expect(repo.sentEvents.where((ev) => ev['name'] == 'app_open'),
          hasLength(2));
      e.dispose();
    });
  });

  group('engagement widgets', () {
    Future<CustomerEngagement> pump(
      WidgetTester tester,
      _Repo repo,
      Widget child,
    ) async {
      final e = CustomerEngagement(
          api: PlatformApi(repo), flushDelay: const Duration(hours: 1));
      addTearDown(e.dispose);
      await tester.pumpWidget(MaterialApp(
        home: CustomerEngagementScope(
          engagement: e,
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(body: SingleChildScrollView(child: child)),
          ),
        ),
      ));
      await tester.runAsync(() => e.setAccount('c1'));
      await tester.pumpAndSettle();
      return e;
    }

    testWidgets('rating card is hidden while the flag is off', (tester) async {
      final repo = _Repo(_routes(ratings: false));
      await pump(tester, repo, const StoreRatingCard(storeId: 's1'));

      expect(find.byKey(const Key('store-rating-card')), findsNothing);
      expect(repo.calls.where((c) => c.$1.contains('/rating')), isEmpty);
    });

    testWidgets('without a purchase the customer sees the average only',
        (tester) async {
      final repo = _Repo({
        ..._routes(ratings: true),
        'GET /customer/stores/s1/rating': (_) =>
            {'enabled': true, 'canRate': false, 'average': 4.25, 'count': 8},
      });
      await pump(tester, repo, const StoreRatingCard(storeId: 's1'));

      expect(find.text('4.3 من 5 · 8 تقييم'), findsOneWidget);
      expect(find.byKey(const Key('store-rating-locked')), findsOneWidget);
      expect(find.byKey(const Key('rate-star-1')), findsNothing);
    });

    testWidgets('after a purchase the customer can rate and change it',
        (tester) async {
      final repo = _Repo({
        ..._routes(ratings: true),
        'GET /customer/stores/s1/rating': (_) =>
            {'enabled': true, 'canRate': true, 'count': 0},
        'PUT /customer/stores/s1/rating': (body) => {
              'enabled': true,
              'canRate': true,
              'myRating': body!['rating'],
              'average': (body['rating']! as int).toDouble(),
              'count': 1,
            },
      });
      await pump(tester, repo, const StoreRatingCard(storeId: 's1'));
      expect(find.text('لا توجد تقييمات لهذا المحل بعد'), findsOneWidget);

      await tester.tap(find.byKey(const Key('rate-star-4')));
      await tester.pumpAndSettle();

      final put = repo.calls.where((c) => c.$1 == 'PUT /customer/stores/s1/rating');
      expect(put.single.$2, {'rating': 4});
      expect(find.text('4.0 من 5 · 1 تقييم'), findsOneWidget);
      expect(find.text('تقييمك (يمكنك تغييره)'), findsOneWidget);
    });

    testWidgets('offers for you are hidden while the flag is off',
        (tester) async {
      final repo = _Repo(_routes(offers: false));
      await pump(tester, repo, ForYouOffersSection(onOpenStore: (_) {}));

      expect(find.byKey(const Key('for-you-section')), findsNothing);
      expect(repo.calls.where((c) => c.$1.contains('for-you')), isEmpty);
    });

    testWidgets('offers for you open the store and record an offer view',
        (tester) async {
      final repo = _Repo({
        ..._routes(offers: true),
        'GET /customer/offers/for-you': (_) => {
              'enabled': true,
              'items': [
                {
                  'id': 'o1',
                  'storeId': 's1',
                  'title': 'خصم 10% على القهوة',
                  'discountLabel': '10%',
                  'storeName': 'مقهى الشام',
                  'reason': 'purchased_store',
                },
              ],
            },
      });
      final opened = <String>[];
      final e = await pump(
          tester, repo, ForYouOffersSection(onOpenStore: opened.add));

      expect(find.text('عروض لك'), findsOneWidget);
      expect(find.text('من محل اشتريت منه'), findsOneWidget);
      await tester.tap(find.byKey(const Key('for-you-o1')));
      await tester.pump();

      expect(opened, ['s1']);
      expect(
          e.pending.where((ev) => ev.name == 'offer_view' && ev.offerId == 'o1'),
          hasLength(1));
    });
  });
}
