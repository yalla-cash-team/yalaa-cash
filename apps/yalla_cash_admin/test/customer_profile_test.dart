import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yalla_cash_admin/src/admin_app.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart' hide Banner;

/// In-memory data only (isolated test). Records the history requests and
/// can behave like a server that does not have the profile endpoints yet.
class _Repo extends InMemoryYallaCashRepository {
  _Repo(super.store);

  bool serverLacksProfile = false;
  final purchaseRanges = <HistoryRange>[];
  final ledgerKinds = <List<PointsEntryKind>>[];

  static const _missing = YallaCashFailure(
      statusCode: 404, code: 'not_found', message: 'Cannot GET');

  @override
  Future<AdminCustomerProfile> getAdminCustomerProfile(String customerId) {
    if (serverLacksProfile) throw _missing;
    return super.getAdminCustomerProfile(customerId);
  }

  @override
  Future<HistoryPage<CustomerPurchase>> listCustomerPurchases(
    String customerId, {
    String? cursor,
    int limit = 25,
    HistoryRange range = HistoryRange.all,
    String? storeId,
  }) {
    if (serverLacksProfile) throw _missing;
    purchaseRanges.add(range);
    return super.listCustomerPurchases(customerId,
        cursor: cursor, limit: limit, range: range, storeId: storeId);
  }

  @override
  Future<HistoryPage<PointsLedgerItem>> listCustomerPointsLedger(
    String customerId, {
    String? cursor,
    int limit = 25,
    HistoryRange range = HistoryRange.all,
    List<PointsEntryKind> kinds = const [],
  }) {
    if (serverLacksProfile) throw _missing;
    ledgerKinds.add(kinds);
    return super.listCustomerPointsLedger(customerId,
        cursor: cursor, limit: limit, range: range, kinds: kinds);
  }
}

void main() {
  late YallaCashStore store;
  late _Repo repo;
  late AdminAppCubit cubit;
  late Customer customer;

  setUp(() {
    store = YallaCashStore.demo();
    repo = _Repo(store);
    cubit = AdminAppCubit(repo);
    customer = store.customers.firstWhere((c) => c.id == 'cust-001');
  });
  tearDown(() => cubit.close());

  Future<void> pump(WidgetTester tester,
      {CustomerProfileTab tab = CustomerProfileTab.info}) async {
    tester.view.physicalSize = const Size(1440, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Scaffold(
        body: CustomerProfilePage(
          cubit: cubit,
          repository: repo,
          customer: customer,
          initialTab: tab,
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> openTab(WidgetTester tester, String label) async {
    await tester.tap(find.descendant(
        of: find.byKey(const Key('profile-tabs')),
        matching: find.textContaining(label)));
    await tester.pumpAndSettle();
  }

  testWidgets('shows the stored totals and personal data, with a back button',
      (tester) async {
    await pump(tester);
    final purchases = store.transactionsForCustomer(customer.id);
    final total = purchases.fold<int>(0, (s, t) => s + t.amountSyp);

    expect(find.byKey(const Key('admin-back')), findsOneWidget);
    expect(find.text(customer.name), findsWidgets);
    expect(find.text(customer.id), findsOneWidget);
    expect(find.text('${formatNumber(total)} ل.س'), findsWidgets);
    expect(find.text('${purchases.length} عملية شراء'), findsOneWidget);
    expect(find.text('آخر نشاط مسجّل'), findsOneWidget);
    expect(find.text('المشتريات (${purchases.length})'), findsOneWidget);
    expect(find.byKey(const Key('profile-endpoint-missing')), findsNothing);
  });

  testWidgets('shows the WhatsApp contact number with a chat button',
      (tester) async {
    await pump(tester);
    expect(find.text('رقم الواتساب'), findsOneWidget);
    expect(find.byKey(const Key('customer-whatsapp')), findsNothing);
    customer = customer.copyWith(contactPhone: '+963933123456');
    await tester.pumpWidget(const SizedBox());
    await pump(tester);
    expect(find.text('+963933123456'), findsOneWidget);
    expect(find.text('رقم للتواصل فقط، غير موثّق برمز'), findsOneWidget);
    expect(
        tester
            .widget<OutlinedButton>(find.byKey(const Key('customer-whatsapp')))
            .onPressed,
        isNotNull);
  });

  testWidgets('purchases list every recorded purchase and filter by date',
      (tester) async {
    await pump(tester, tab: CustomerProfileTab.purchases);
    for (final t in store.transactionsForCustomer(customer.id)) {
      expect(find.text('${formatNumber(t.amountSyp)} ل.س'), findsWidgets);
      expect(find.text(t.storeName), findsWidgets);
    }
    expect(repo.purchaseRanges.last.isAll, isTrue);

    await tester.tap(find.byKey(const Key('history-range-days30')));
    await tester.pumpAndSettle();

    final range = repo.purchaseRanges.last;
    expect(range.from, isNotNull);
    expect(DateTime.now().difference(range.from!).inDays, lessThan(31));
    // The demo purchases are older than 30 days: nothing is invented.
    expect(find.text('لا توجد سجلات في هذه الفترة'), findsOneWidget);
  });

  testWidgets('a store row opens its purchases', (tester) async {
    await pump(tester, tab: CustomerProfileTab.stores);
    final first = store.transactionsForCustomer(customer.id).first;
    await tester.tap(find.text(first.storeName).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('purchases-store')), findsOneWidget);
    expect(find.text('${formatNumber(first.amountSyp)} ل.س'), findsWidgets);
  });

  testWidgets('administrative adjustments show the note and ask for admin types',
      (tester) async {
    await repo.grantCustomerPoints(
        customerId: customer.id, points: 15, note: 'تعويض عن خطأ');
    await pump(tester, tab: CustomerProfileTab.adjustments);
    expect(repo.ledgerKinds.last,
        [PointsEntryKind.adminGrant, PointsEntryKind.adminDeduct]);
    expect(find.text('تعويض عن خطأ'), findsOneWidget);
    expect(find.text('+15'), findsOneWidget);
    expect(find.textContaining('لا يسجّل الخادم اسم المسؤول'), findsOneWidget);
  });

  testWidgets('a server without the new endpoints shows that honestly',
      (tester) async {
    repo.serverLacksProfile = true;
    await pump(tester);
    expect(find.byKey(const Key('profile-endpoint-missing')), findsOneWidget);
    // Only the balance (from the customers list) is shown as a number.
    expect(find.text('${formatNumber(customer.pointsBalance)} نقطة'),
        findsWidgets);
    expect(find.text('غير متاح'), findsWidgets);

    await openTab(tester, 'المشتريات');
    expect(find.byKey(const Key('history-endpoint-missing')), findsOneWidget);
    // Cash requests still come from the existing endpoint.
    await openTab(tester, 'طلبات الكاش');
    expect(find.byKey(const Key('history-endpoint-missing')), findsNothing);
  });
}
