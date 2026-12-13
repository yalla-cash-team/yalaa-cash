import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yalla_cash_admin/src/admin_app.dart';
import 'package:yalla_cash_admin/src/proximity_admin.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart' hide Banner;

/// A valid 1x1 PNG.
final _upload = StoreLogoUpload(
  bytes: base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='),
  contentType: 'image/png',
);

class _Repo extends InMemoryYallaCashRepository {
  _Repo(super.store);

  YallaCashFailure? failure;
  final calls = <String>[];

  @override
  Future<AdminProximityBanner> getProximityBanner() async {
    if (failure != null) throw failure!;
    return super.getProximityBanner();
  }

  @override
  Future<AdminProximityBanner> setProximityBannerImage(StoreLogoUpload image) {
    calls.add('image');
    return super.setProximityBannerImage(image);
  }

  @override
  Future<AdminProximityCombined> updateProximityCombined(
      AdminProximityCombined text) {
    calls.add('combined');
    return super.updateProximityCombined(text);
  }

  @override
  Future<AdminProximityCombined> resetProximityCombined() {
    calls.add('reset');
    return super.resetProximityCombined();
  }

  @override
  Future<AdminProximityBanner> updateProximityBanner(
      AdminProximityBanner banner) {
    calls.add('texts');
    return super.updateProximityBanner(banner);
  }
}

void main() {
  late YallaCashStore store;
  late _Repo repo;

  setUp(() => repo = _Repo(store = YallaCashStore.demo()));

  PartnerStore partner() =>
      store.stores.firstWhere((s) => s.isActive && s.cityId != null);

  Future<void> pump(WidgetTester tester, Widget body,
      {Size size = const Size(1400, 1600)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Saving closes the only page, so a second opening starts afresh.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(
      theme: buildYallaTheme(Brightness.light),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Scaffold(body: body),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  Finder inPreview(String key, String text) =>
      find.descendant(of: find.byKey(Key(key)), matching: find.text(text));

  String textOf(WidgetTester tester, String key) =>
      tester.widget<Text>(find.byKey(Key(key))).data!;

  group('activation banner', () {
    Future<void> open(WidgetTester tester) => pump(
        tester,
        ProximityBannerAdmin(
            repository: repo,
            pickImage: () async => (image: _upload, error: null)));

    testWidgets('starts switched off with the suggested texts', (tester) async {
      await open(tester);
      expect(
          inPreview(
              'proximity-banner-preview', 'خلّي عروض المحلات توصلك وين ما كنت'),
          findsOneWidget);
      expect(textOf(tester, 'proximity-banner-status'), 'متوقف');
    });

    testWidgets('previews every change before it is saved', (tester) async {
      await open(tester);
      await tester.enterText(
          find.byKey(const Key('proximity-banner-title')), 'عنوان جديد');
      await tester.enterText(
          find.byKey(const Key('proximity-banner-button')), 'ابدأ');
      await tap(tester, 'pick-proximity-image');
      expect(
          inPreview('proximity-banner-preview', 'عنوان جديد'), findsOneWidget);
      expect(inPreview('proximity-banner-preview', 'ابدأ'), findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const Key('proximity-banner-preview')),
              matching: find.byType(Image)),
          findsOneWidget);
      expect(repo.calls, isEmpty);
    });

    testWidgets('saves the picture, then the texts and the switch',
        (tester) async {
      await repo
          .updateDiscoverySettings(const DiscoverySettings(mapEnabled: true));
      await open(tester);
      await tap(tester, 'pick-proximity-image');
      await tester.enterText(
          find.byKey(const Key('proximity-banner-description')), 'وصف جديد');
      await tap(tester, 'proximity-banner-active');
      await tap(tester, 'save-proximity-banner');
      expect(repo.calls, ['image', 'texts']);
      final banner = (await repo.getProximityConfig()).banner!;
      expect(banner.description, 'وصف جديد');
      expect(banner.imageUrl, isNotNull);
      expect(textOf(tester, 'proximity-banner-status'), contains('ظاهر'));

      await tap(tester, 'remove-proximity-image');
      await tap(tester, 'save-proximity-banner');
      expect((await repo.getProximityBanner()).imageUrl, isNull);
    });

    testWidgets('says when the nearby-stores switch hides it', (tester) async {
      await open(tester);
      await tap(tester, 'proximity-banner-active');
      await tap(tester, 'save-proximity-banner');
      expect(textOf(tester, 'proximity-banner-status'),
          contains('المحلات القريبة متوقفة'));
    });

    testWidgets('empty texts are not sent', (tester) async {
      await open(tester);
      await tester.enterText(
          find.byKey(const Key('proximity-banner-title')), ' ');
      await tap(tester, 'save-proximity-banner');
      expect(textOf(tester, 'proximity-banner-error'), 'اكتب عنوان البانر.');
      expect(repo.calls, isEmpty);
    });

    testWidgets('an older server is explained, with a retry', (tester) async {
      repo.failure = const YallaCashFailure(
          statusCode: 404, code: 'not_found', message: 'Cannot GET');
      await open(tester);
      expect(
          find.text('هذه الميزة غير متوفرة على الخادم بعد.'), findsOneWidget);
      repo.failure = null;
      await tester.tap(find.text('إعادة المحاولة'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('save-proximity-banner')), findsOneWidget);
    });

    testWidgets('fits a phone', (tester) async {
      await pump(tester, ProximityBannerAdmin(repository: repo),
          size: const Size(360, 720));
      expect(tester.takeException(), isNull);
    });
  });

  group('store notification', () {
    Future<void> open(WidgetTester tester) =>
        pump(tester, StoreProximityDialog(repository: repo, store: partner()));

    Future<void> write(WidgetTester tester) async {
      await tester.enterText(find.byKey(const Key('proximity-alert-title')),
          'راما سنتر قريب منك!');
      await tester.enterText(
          find.byKey(const Key('proximity-alert-body')), 'مرّ علينا');
      await tester.pumpAndSettle();
    }

    testWidgets('previews exactly the written notification', (tester) async {
      await open(tester);
      await write(tester);
      expect(inPreview('notification-preview', 'راما سنتر قريب منك!'),
          findsOneWidget);
      expect(inPreview('notification-preview', 'مرّ علينا'), findsOneWidget);
    });

    testWidgets('cannot be enabled without coordinates', (tester) async {
      await open(tester);
      await write(tester);
      await tap(tester, 'proximity-alert-enabled');
      await tap(tester, 'save-proximity-alert');
      expect(textOf(tester, 'proximity-alert-error'), contains('إحداثيات'));
      // The text alone can be prepared.
      await tap(tester, 'proximity-alert-enabled');
      await tap(tester, 'save-proximity-alert');
      final alert = await repo.getStoreProximityAlert(partner().id);
      expect(alert.title, 'راما سنتر قريب منك!');
      expect(alert.isEnabled, isFalse);
    });

    testWidgets('links to a running offer of the same store', (tester) async {
      await repo.setStoreCoordinates(
          partner().id, const StoreCoordinates(35.93, 36.63));
      final offer = await repo.createOffer(
          partner().id, const StoreOfferDraft(title: 'خصم اليوم'));
      await open(tester);
      await write(tester);
      await tap(tester, 'proximity-alert-offer');
      await tester.tap(find.text('خصم اليوم').last);
      await tester.pumpAndSettle();
      await tap(tester, 'proximity-alert-enabled');
      await tap(tester, 'save-proximity-alert');
      final alert = await repo.getStoreProximityAlert(partner().id);
      expect(alert.isEnabled, isTrue);
      expect(alert.offerId, offer.id);

      // Once it ended, the text about it cannot be saved as still running.
      await repo.updateOffer(offer.id, const StoreOfferUpdate(isActive: false));
      await open(tester);
      expect(textOf(tester, 'proximity-alert-status'), contains('العرض'));
      await tap(tester, 'save-proximity-alert');
      expect(textOf(tester, 'proximity-alert-error'), contains('انتهى العرض'));
    });
  });

  group('notification for several stores', () {
    Future<void> open(WidgetTester tester) =>
        pump(tester, ProximityCombinedAdmin(repository: repo));
    const title = Key('proximity-combined-title');
    const body = Key('proximity-combined-body');

    testWidgets('is on the banner page, under the banner', (tester) async {
      await pump(tester, ProximityBannerAdmin(repository: repo));
      expect(find.byType(ProximityCombinedAdmin), findsOneWidget);
      expect(find.text('الإشعار المجمّع لعدة متاجر'), findsOneWidget);
    });

    testWidgets('starts with the default text, previewed for 2 and 5 stores',
        (tester) async {
      await open(tester);
      expect(textOf(tester, 'proximity-combined-status'),
          'يُستخدم الآن النص الافتراضي.');
      expect(inPreview('proximity-combined-preview-2', 'متجران بالقرب منك'),
          findsOneWidget);
      expect(
          inPreview('proximity-combined-preview-2',
              'المحل الأول، المحل الثاني. اضغط لتشوف المتاجر والعروض القريبة.'),
          findsOneWidget);
      expect(inPreview('proximity-combined-preview-5', '5 متاجر بالقرب منك'),
          findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const Key('proximity-combined-preview-5')),
              matching: find.textContaining('المحل الرابع وغيرها')),
          findsOneWidget);
      expect(find.byKey(const Key('reset-proximity-combined')), findsNothing);
    });

    testWidgets('the chips insert a placeholder where the cursor is, live',
        (tester) async {
      await open(tester);
      await tester.enterText(find.byKey(title), 'عروض في ');
      await tester.tap(find.byKey(const Key('insert-count')));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byKey(title)).controller!.text,
          'عروض في {count}');
      expect(inPreview('proximity-combined-preview-2', 'عروض في متجران'),
          findsOneWidget);
      await tester.enterText(find.byKey(body), 'مرّ على ');
      await tester.tap(find.byKey(const Key('insert-stores')));
      await tester.pumpAndSettle();
      expect(
          inPreview('proximity-combined-preview-2',
              'مرّ على المحل الأول، المحل الثاني'),
          findsOneWidget);
    });

    for (final (titleText, bodyText, message) in [
      ('{name} قريب', '{stores}', 'المتغيرات المسموحة فقط'),
      ('{count} قريبة', 'بدون أسماء', 'أضف {stores}'),
      ('', '{stores}', 'اكتب عنوان الإشعار'),
    ]) {
      testWidgets('refuses "$titleText" / "$bodyText" before sending',
          (tester) async {
        await open(tester);
        await tester.enterText(find.byKey(title), titleText);
        await tester.enterText(find.byKey(body), bodyText);
        await tap(tester, 'save-proximity-combined');
        expect(textOf(tester, 'proximity-combined-error'), contains(message));
        expect(repo.calls, isEmpty);
      });
    }

    testWidgets('saves, then goes back to the default', (tester) async {
      await open(tester);
      await tester.enterText(find.byKey(title), '{count} فيها عروض');
      await tester.enterText(find.byKey(body), '{stores} قريبة منك');
      await tap(tester, 'save-proximity-combined');
      expect(repo.calls, ['combined']);
      expect(
          await repo.getProximityCombined(),
          const AdminProximityCombined(
              title: '{count} فيها عروض', body: '{stores} قريبة منك'));
      expect(textOf(tester, 'proximity-combined-status'),
          'يُستخدم الآن نص الإدارة.');
      await tap(tester, 'reset-proximity-combined');
      expect(repo.calls, ['combined', 'reset']);
      expect(
          await repo.getProximityCombined(), AdminProximityCombined.defaults);
      expect(tester.widget<TextField>(find.byKey(title)).controller!.text,
          '{count} بالقرب منك');
    });

    testWidgets('fits a phone', (tester) async {
      await pump(tester, ProximityCombinedAdmin(repository: repo),
          size: const Size(360, 2400));
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('both are reachable from the Admin panel', (tester) async {
    tester.view.physicalSize = const Size(1600, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(YallaCashAdminApp(store: store, skipLogin: true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('بانر تفعيل تنبيهات المتاجر القريبة'));
    await tester.pumpAndSettle();
    expect(find.byType(ProximityBannerAdmin), findsOneWidget);
    await tester.tap(find.text('المحلات').first);
    await tester.pumpAndSettle();
    await tap(tester, 'store-proximity-${partner().id}');
    expect(find.byType(StoreProximityDialog), findsOneWidget);
  });
}
