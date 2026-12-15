import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart' show LoadStatus;
import 'package:yalla_cash_customer/src/push_notifications.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('yallacash/push_tray');
  late List<String> calls;

  setUp(() {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return 0;
    });
  });
  tearDown(() => TestDefaultBinaryMessengerBinding
      .instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, null));

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test('clears tray pushes once the inbox confirms nothing is unread',
      () async {
    final sync = PushTraySync();
    // Signed in, inbox still loading: unknown, nothing cleared.
    sync.update(
        signedIn: true, inboxStatus: LoadStatus.loading, unreadCount: 0);
    sync.update(
        signedIn: true, inboxStatus: LoadStatus.success, unreadCount: 2);
    await settle();
    expect(calls, isEmpty);

    // The last unread one is read (or expires): the badge goes away.
    sync.update(signedIn: true, inboxStatus: LoadStatus.empty, unreadCount: 0);
    await settle();
    expect(calls, ['clearDelivered']);

    // Repeated states do not call again.
    sync.update(signedIn: true, inboxStatus: LoadStatus.empty, unreadCount: 0);
    await settle();
    expect(calls, hasLength(1));

    // A new push arrives, then sign-out: cleared again.
    sync.update(
        signedIn: true, inboxStatus: LoadStatus.success, unreadCount: 1);
    sync.update(signedIn: false, inboxStatus: LoadStatus.initial, unreadCount: 0);
    await settle();
    expect(calls, hasLength(2));
  });

  test('a failed inbox load never clears the tray', () async {
    final sync = PushTraySync();
    sync.update(
        signedIn: true, inboxStatus: LoadStatus.success, unreadCount: 1);
    sync.update(
        signedIn: true, inboxStatus: LoadStatus.failure, unreadCount: 0);
    await settle();
    expect(calls, isEmpty);
  });

  test('a missing platform channel is harmless', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await const PushTray().clearDelivered();
  });
}
