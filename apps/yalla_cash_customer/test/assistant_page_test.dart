import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_customer/src/features/assistant/assistant_page.dart';
import 'package:yalla_cash_customer/src/ui/customer_theme.dart';

const _balance = AssistantTopic(key: 'wallet.balance', titleAr: 'كم رصيدي؟');
const _earn = AssistantTopic(key: 'points.earn', titleAr: 'كيف أجمع النقاط؟');

class _Repo extends InMemoryYallaCashRepository {
  _Repo() : super(YallaCashStore.demo()..loginDemoCustomer());

  AssistantReply reply = const AssistantReply(
    queryId: 'q',
    outcome: AssistantOutcome.answer,
    answer: 'رصيدك 1,200 نقطة.',
    cards: [AssistantPointsCard(pointsBalance: 1200, availablePoints: 1000)],
    suggestions: [_earn],
  );
  Object? error;
  Object? topicsError;
  Completer<void>? gate;
  List<AssistantTopicGroup> topics = const [
    AssistantTopicGroup(
        category: 'WALLET', titleAr: 'المحفظة', topics: [_balance]),
    AssistantTopicGroup(category: 'POINTS', titleAr: 'النقاط', topics: [_earn]),
  ];
  final asked = <({String? message, String? intentKey})>[];
  final ratings = <(String, bool)>[];

  @override
  Future<AssistantReply> askAssistant(
      {String? message, String? intentKey}) async {
    asked.add((message: message, intentKey: intentKey));
    await gate?.future;
    if (error != null) throw error!;
    return reply;
  }

  @override
  Future<List<AssistantTopicGroup>> getAssistantTopics() async {
    if (topicsError != null) throw topicsError!;
    return topics;
  }

  @override
  Future<void> sendAssistantFeedback(String queryId,
      {required bool helpful}) async {
    ratings.add((queryId, helpful));
  }
}

void main() {
  late _Repo repo;
  late AssistantCubit cubit;
  var supportCalls = 0;
  var membershipCalls = 0;
  final openedStores = <String>[];

  setUp(() {
    repo = _Repo();
    cubit = AssistantCubit(repo);
    supportCalls = 0;
    membershipCalls = 0;
    openedStores.clear();
  });
  tearDown(() => cubit.close());

  Future<void> pump(WidgetTester tester,
      {double width = 390,
      double height = 800,
      double scale = 1,
      Brightness brightness = Brightness.light,
      Future<void> Function()? onSupport}) async {
    tester.view.physicalSize = Size(width * 2, height * 2);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(() {
      tester.view.reset();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    await tester.pumpWidget(MaterialApp(
      theme: buildCustomerTheme(brightness),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: CustomerAssistantPage(
        cubit: cubit,
        onContactSupport: onSupport ?? () async => supportCalls++,
        onOpenMembership: () => membershipCalls++,
        storeAction: (id) => id == 's-1' ? () => openedStores.add(id) : null,
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byKey(const ValueKey('assistant-input')), text);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('assistant-send')));
  }

  testWidgets('typed question: loading, answer, card and follow-ups',
      (tester) async {
    await pump(tester);
    expect(find.text('مساعد يلا كاش'), findsOneWidget);
    final send = find.byKey(const ValueKey('assistant-send'));
    expect(tester.widget<IconButton>(send).onPressed, isNull);

    repo.gate = Completer();
    await type(tester, 'قديش رصيدي');
    await tester.pump();
    expect(find.text('قديش رصيدي'), findsOneWidget); // bubble, input cleared
    expect(find.byKey(const ValueKey('assistant-typing')), findsOneWidget);
    repo.gate!.complete();
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('assistant-typing')), findsNothing);
    expect(find.text('رصيدك 1,200 نقطة.'), findsOneWidget);
    expect(find.text('المتاح للاستخدام: 1,000 نقطة'), findsOneWidget);
    expect(find.byKey(const ValueKey('assistant-support')), findsNothing);
    await tester.tap(find.text('كيف أجمع النقاط؟'));
    await tester.pumpAndSettle();
    expect(repo.asked, [
      (message: 'قديش رصيدي', intentKey: null),
      (message: null, intentKey: 'points.earn'),
    ]);
  });

  testWidgets('the keyboard send action sends the question', (tester) async {
    await pump(tester);
    await tester.enterText(
        find.byKey(const ValueKey('assistant-input')), 'كم رصيدي');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();
    expect(repo.asked.single.message, 'كم رصيدي');
  });

  testWidgets('topic shortcuts: category, then its question', (tester) async {
    await pump(tester);
    expect(find.text('كم رصيدي؟'), findsNothing);
    await tester.tap(find.text('المحفظة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('كم رصيدي؟'));
    await tester.pumpAndSettle();
    expect(repo.asked.single, (message: null, intentKey: 'wallet.balance'));
  });

  testWidgets('no approved topics yet: no empty shortcut area', (tester) async {
    repo.topics = const [];
    await pump(tester);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.text('اكتب سؤالك بالأسفل.'), findsOneWidget);
  });

  testWidgets('topics failure can be retried', (tester) async {
    repo.topicsError = const YallaCashFailure(message: 'x');
    await pump(tester);
    expect(find.text('تعذر تحميل المواضيع.'), findsOneWidget);
    repo.topicsError = null;
    await tester.tap(find.text('إعادة المحاولة'));
    await tester.pumpAndSettle();
    expect(find.text('المحفظة'), findsOneWidget);
  });

  testWidgets('unclear question: suggestions to choose from', (tester) async {
    repo.reply = const AssistantReply(
        queryId: 'q',
        outcome: AssistantOutcome.suggestions,
        suggestions: [_balance, _earn]);
    await pump(tester);
    await type(tester, 'النقاط');
    await tester.pumpAndSettle();
    expect(find.textContaining('ماذا تقصد'), findsOneWidget);
    expect(find.text('كم رصيدي؟'), findsOneWidget);
    expect(find.byTooltip('أفادني'), findsNothing);
  });

  testWidgets('fallback: the exact text and the existing support action',
      (tester) async {
    repo.reply = const AssistantReply(
        queryId: 'q', outcome: AssistantOutcome.fallback, showSupport: true);
    await pump(tester);
    await type(tester, 'شو الطقس');
    await tester.pumpAndSettle();
    expect(
        find.text(
            'لم أتمكن من الوصول إلى إجابة دقيقة. يمكنك التواصل مع فريق الدعم مباشرة.'),
        findsOneWidget);
    await tester.tap(find.text('تواصل مع الدعم عبر واتساب'));
    await tester.pumpAndSettle();
    expect(supportCalls, 1);
  });

  testWidgets('WhatsApp that cannot open shows a message', (tester) async {
    repo.reply = const AssistantReply(
        queryId: 'q', outcome: AssistantOutcome.fallback, showSupport: true);
    await pump(tester, onSupport: () async => throw Exception('no app'));
    await type(tester, 'شو الطقس');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('assistant-support')));
    await tester.pumpAndSettle();
    expect(find.text('تعذر فتح واتساب.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('error keeps the question once and retries it', (tester) async {
    repo.error = const YallaCashFailure(code: 'network_error', message: 'x');
    await pump(tester);
    await type(tester, 'كم رصيدي');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('assistant-error')), findsOneWidget);
    repo.error = null;
    await tester.tap(find.text('إعادة المحاولة'));
    await tester.pumpAndSettle();
    expect(find.text('كم رصيدي'), findsOneWidget);
    expect(find.text('رصيدك 1,200 نقطة.'), findsOneWidget);
    expect(repo.asked, hasLength(2));
  });

  testWidgets('too many questions: a clear message', (tester) async {
    repo.error = const YallaCashFailure(statusCode: 429, message: 'x');
    await pump(tester);
    await type(tester, 'كم رصيدي');
    await tester.pumpAndSettle();
    expect(find.textContaining('حاول بعد دقيقة'), findsOneWidget);
  });

  testWidgets('rating is sent once and thanked', (tester) async {
    await pump(tester);
    await type(tester, 'كم رصيدي');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('لم يفدني'));
    await tester.pumpAndSettle();
    expect(repo.ratings, [('q', false)]);
    expect(find.text('شكراً على ملاحظتك.'), findsOneWidget);
    expect(find.byTooltip('أفادني'), findsNothing);
  });

  testWidgets('store, offer and level cards open existing pages',
      (tester) async {
    repo.reply = const AssistantReply(
      queryId: 'q',
      outcome: AssistantOutcome.answer,
      answer: 'تفضل.',
      cards: [
        AssistantStoreCard(
            id: 's-1', name: 'مطعم البركة', category: 'مطاعم', city: 'دمشق'),
        AssistantStoreCard(
            id: 's-9', name: 'متجر بعيد', category: 'ألبسة', city: 'دوما'),
        AssistantOfferCard(
            id: 'o-1',
            storeId: 's-1',
            storeName: 'البركة',
            title: 'خصم الغداء',
            discountLabel: '20%'),
        AssistantMembershipCard(
            levelName: 'فضي', nextLevelName: 'ذهبي', percent: 40),
      ],
    );
    await pump(tester, height: 1200);
    await type(tester, 'عروض');
    await tester.pumpAndSettle();
    await tester.tap(find.text('مطعم البركة'));
    await tester.tap(find.text('متجر بعيد')); // not loaded: no action
    await tester.tap(find.text('خصم الغداء'));
    await tester.tap(find.text('مستواك: فضي'));
    expect(find.text('التقدم نحو ذهبي: 40%'), findsOneWidget);
    expect(openedStores, ['s-1', 's-1']);
    expect(membershipCalls, 1);
  });

  testWidgets('input is limited to 300 characters', (tester) async {
    await pump(tester);
    await type(tester, 'ا' * 400);
    await tester.pumpAndSettle();
    expect(repo.asked.single.message, hasLength(300));
  });

  testWidgets('reopening the page keeps the conversation', (tester) async {
    await pump(tester);
    await type(tester, 'كم رصيدي');
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await pump(tester);
    expect(find.text('رصيدك 1,200 نقطة.'), findsOneWidget);
  });

  testWidgets('no overflow: 320dp, large text, dark; nothing says AI',
      (tester) async {
    repo.reply = const AssistantReply(
      queryId: 'q',
      outcome: AssistantOutcome.answer,
      answer: 'جواب طويل جداً يحتاج إلى عدة أسطر على الشاشات الصغيرة للتأكد.',
      cards: [AssistantPointsCard(pointsBalance: 1200, availablePoints: 1000)],
      suggestions: [_balance, _earn],
      showSupport: true,
    );
    await pump(tester, width: 320, height: 640, scale: 1.6);
    await type(tester, 'سؤال طويل جداً جداً جداً جداً جداً جداً عن النقاط');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await pump(tester, width: 360, brightness: Brightness.dark);
    expect(tester.takeException(), isNull);
    for (final t in tester.widgetList<Text>(find.byType(Text))) {
      expect(t.data ?? '', isNot(matches(RegExp(r'\bAI\b|ذكاء'))));
    }
  });
}
