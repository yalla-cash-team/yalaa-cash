import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yalla_cash_admin/src/admin_app.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart' hide Banner;

/// Records deletions and answers with a chosen result or failure.
class _Repo extends InMemoryYallaCashRepository {
  _Repo(super.store);

  final calls = <(String, bool)>[];
  CustomerDeletionResult result = const CustomerDeletionResult(
      anonymised: true, pointsBalanceAtDeletion: 0, firebaseAuth: 'DELETED');
  YallaCashFailure? failure;

  @override
  Future<CustomerDeletionResult> deleteCustomer(String customerId,
      {bool confirmBalance = false}) async {
    calls.add((customerId, confirmBalance));
    if (failure != null) throw failure!;
    return result;
  }
}

AdminAccountDeletionRequest _request(
        {int points = 0, int cash = 0, int products = 0}) =>
    AdminAccountDeletionRequest(
      id: 'r1',
      customerId: 'c-del',
      name: 'سارة',
      phone: '+963900000000',
      pointsBalance: points,
      pendingCashRequests: cash,
      pendingProductRedemptions: products,
      requestedAt: DateTime(2026, 12, 10),
    );

void main() {
  late _Repo repo;
  late AdminAppCubit cubit;

  setUp(() {
    repo = _Repo(YallaCashStore.demo());
    cubit = AdminAppCubit(repo);
  });
  tearDown(() => cubit.close());

  Future<void> pump(
      WidgetTester tester, List<AdminAccountDeletionRequest> requests) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Scaffold(
        body: CustomersAdmin(
          cubit: cubit,
          customers: const [],
          deletionRequests: requests,
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> openDialog(WidgetTester tester) async {
    await tester.tap(find.text('تنفيذ الحذف'));
    await tester.pumpAndSettle();
  }

  FilledButton submit(WidgetTester tester) => tester
      .widget<FilledButton>(find.byKey(const Key('delete-customer-submit')));

  testWidgets('no card without requests', (tester) async {
    await pump(tester, const []);
    expect(find.byKey(const Key('account-deletion-requests')), findsNothing);
  });

  testWidgets('lists open requests with their counts', (tester) async {
    await pump(tester, [_request(points: 1500, cash: 1)]);
    expect(find.text('طلبات حذف الحساب (1)'), findsOneWidget);
    expect(find.text('سارة'), findsOneWidget);
    expect(find.textContaining('طلبات معلقة: 1'), findsOneWidget);
  });

  testWidgets('pending requests block the deletion', (tester) async {
    await pump(tester, [_request(points: 1500, cash: 1, products: 2)]);
    await openDialog(tester);
    expect(find.byKey(const Key('delete-customer-pending')), findsOneWidget);
    expect(find.textContaining('سحب نقدي: 1'), findsOneWidget);
    expect(
        find.byKey(const Key('delete-customer-confirm-balance')), findsNothing);
    expect(submit(tester).onPressed, isNull);
  });

  testWidgets('a balance needs the explicit confirmation, which is sent',
      (tester) async {
    await pump(tester, [_request(points: 1500)]);
    await openDialog(tester);
    expect(find.textContaining('${formatNumber(1500)} نقطة'), findsWidgets);
    expect(submit(tester).onPressed, isNull);
    await tester.tap(find.byKey(const Key('delete-customer-confirm-balance')));
    await tester.pumpAndSettle();
    expect(submit(tester).onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('delete-customer-submit')));
    await tester.pumpAndSettle();
    expect(repo.calls, [('c-del', true)]);
    expect(find.textContaining('وبقيت سجلاته المالية دون اسم'), findsOneWidget);
  });

  testWidgets('cancel deletes nothing', (tester) async {
    await pump(tester, [_request()]);
    await openDialog(tester);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(repo.calls, isEmpty);
  });

  testWidgets('no balance: deletes without confirmation, warns about Firebase',
      (tester) async {
    repo.result = const CustomerDeletionResult(
        anonymised: false, pointsBalanceAtDeletion: 0, firebaseAuth: 'FAILED');
    await pump(tester, [_request()]);
    await openDialog(tester);
    expect(
        find.byKey(const Key('delete-customer-confirm-balance')), findsNothing);
    await tester.tap(find.byKey(const Key('delete-customer-submit')));
    await tester.pumpAndSettle();
    expect(repo.calls, [('c-del', false)]);
    expect(find.textContaining('تم حذف حساب سارة بالكامل'), findsOneWidget);
    expect(
        find.textContaining('احذفه يدوياً من لوحة Firebase'), findsOneWidget);
  });

  testWidgets('a server refusal is shown', (tester) async {
    repo.failure = const YallaCashFailure(
        statusCode: 409,
        code: 'conflict',
        message: 'Finish the pending requests first');
    await pump(tester, [_request()]);
    await openDialog(tester);
    await tester.tap(find.byKey(const Key('delete-customer-submit')));
    await tester.pumpAndSettle();
    expect(find.text('Finish the pending requests first'), findsOneWidget);
  });

  testWidgets('the table delete icon uses the same dialog', (tester) async {
    final store = YallaCashStore.demo();
    final customer = store.customers.first;
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CustomersAdmin(cubit: cubit, customers: [customer]),
      ),
    ));
    await tester.pumpAndSettle();
    // The wide DataTable sits in a scroll view the tester can't hit at this
    // size, so press the row's delete button directly.
    tester
        .widget<IconButton>(find.ancestor(
            of: find.byIcon(Icons.delete_outline_rounded),
            matching: find.byType(IconButton)))
        .onPressed!();
    await tester.pumpAndSettle();
    expect(find.text('حذف حساب ${customer.name}'), findsOneWidget);
    expect(find.byKey(const Key('delete-customer-submit')), findsOneWidget);
  });
}
