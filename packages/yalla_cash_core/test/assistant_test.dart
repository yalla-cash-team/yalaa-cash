import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';

/// The exact JSON shape returned by POST /customer/assistant/ask.
Map<String, Object?> answerJson({List<Object?>? cards}) => {
      'queryId': 'q-1',
      'outcome': 'ANSWER',
      'intent': {
        'key': 'wallet.balance',
        'titleAr': 'كم رصيد نقاطي؟',
        'category': 'WALLET'
      },
      'answer': 'رصيدك 1,200 نقطة.',
      'confidence': 0.91,
      'cards': cards ??
          [
            {'type': 'points', 'pointsBalance': 1200, 'availablePoints': 1000},
          ],
      'suggestions': [
        {'key': 'points.earn', 'titleAr': 'كيف أجمع النقاط؟'},
      ],
      'showSupport': false,
    };

class _Repo extends InMemoryYallaCashRepository {
  _Repo() : super(YallaCashStore.demo()..loginDemoCustomer());

  final asked = <({String? message, String? intentKey})>[];
  Object? error;
  Object? feedbackError;
  Object? topicsError;
  Completer<void>? gate;
  var topicCalls = 0;

  @override
  Future<AssistantReply> askAssistant(
      {String? message, String? intentKey}) async {
    asked.add((message: message, intentKey: intentKey));
    await gate?.future;
    if (error != null) throw error!;
    return AssistantReply.fromJson(
        {...answerJson(), 'queryId': 'q-${asked.length}'});
  }

  @override
  Future<List<AssistantTopicGroup>> getAssistantTopics() async {
    topicCalls++;
    if (topicsError != null) throw topicsError!;
    return const [
      AssistantTopicGroup(category: 'WALLET', titleAr: 'المحفظة', topics: [
        AssistantTopic(key: 'wallet.balance', titleAr: 'كم رصيد نقاطي؟'),
      ]),
    ];
  }

  @override
  Future<void> sendAssistantFeedback(String queryId,
      {required bool helpful}) async {
    if (feedbackError != null) throw feedbackError!;
  }
}

void main() {
  group('parsing', () {
    test('answer with every card type; unknown card types are skipped', () {
      final reply = AssistantReply.fromJson(answerJson(cards: [
        {'type': 'points', 'pointsBalance': 1200, 'availablePoints': 1000},
        {
          'type': 'store',
          'id': 's1',
          'name': 'مطعم البركة',
          'category': 'مطاعم',
          'city': 'دمشق'
        },
        {
          'type': 'offer',
          'id': 'o1',
          'storeId': 's1',
          'storeName': 'مطعم البركة',
          'title': 'خصم',
          'discountLabel': null
        },
        {
          'type': 'membership',
          'levelName': 'فضي',
          'nextLevelName': null,
          'percent': 40.4
        },
        {'type': 'from-the-future'},
      ]));
      expect(reply.outcome, AssistantOutcome.answer);
      expect(reply.cards, const [
        AssistantPointsCard(pointsBalance: 1200, availablePoints: 1000),
        AssistantStoreCard(
            id: 's1', name: 'مطعم البركة', category: 'مطاعم', city: 'دمشق'),
        AssistantOfferCard(
            id: 'o1', storeId: 's1', storeName: 'مطعم البركة', title: 'خصم'),
        AssistantMembershipCard(levelName: 'فضي', percent: 40),
      ]);
      expect(reply.suggestions.single.key, 'points.earn');
    });

    test('malformed responses fail with invalid_response', () {
      for (final bad in [
        {...answerJson(), 'outcome': 'OTHER'},
        {...answerJson(), 'answer': null},
        {...answerJson(), 'queryId': 5},
      ]) {
        expect(
            () => AssistantReply.fromJson(bad),
            throwsA(isA<YallaCashFailure>()
                .having((f) => f.code, 'code', 'invalid_response')));
      }
      expect(() => assistantTopicsFromJson({'a': 1}),
          throwsA(isA<YallaCashFailure>()));
    });
  });

  test('remote: paths, bearer token and bodies; no customer id is sent',
      () async {
    final requests = <http.Request>[];
    final tokens = InMemoryAuthTokenStore();
    await tokens.write(AuthTokens(
        accessToken: 'tok',
        refreshToken: 'r',
        expiresAt: DateTime.now().add(const Duration(hours: 1))));
    final repo = RemoteYallaCashRepository(YallaCashApiClient(
      environment: YallaCashEnvironment(
          apiBaseUrl: Uri.parse('https://api.test'), useRemoteBackend: true),
      tokenStore: tokens,
      httpClient: MockClient((request) async {
        requests.add(request);
        final Object body = switch (request.url.path.split('/').last) {
          'topics' => [
              {
                'category': 'WALLET',
                'titleAr': 'المحفظة',
                'intents': [
                  {'key': 'wallet.balance', 'titleAr': 'كم رصيد نقاطي؟'}
                ]
              }
            ],
          'feedback' => {'queryId': 'q-1', 'helpful': true},
          _ => answerJson(),
        };
        return http.Response.bytes(utf8.encode(jsonEncode(body)), 200,
            headers: {'content-type': 'application/json; charset=utf-8'});
      }),
    ));
    await repo.askAssistant(message: 'كم رصيدي');
    await repo.askAssistant(intentKey: 'wallet.balance');
    final topics = await repo.getAssistantTopics();
    await repo.sendAssistantFeedback('q-1', helpful: true);
    expect(topics.single.topics.single.key, 'wallet.balance');
    expect(
        requests
            .map((r) => '${r.method} ${r.url.path.split('/customer').last}'),
        [
          'POST /assistant/ask',
          'POST /assistant/ask',
          'GET /assistant/topics',
          'POST /assistant/feedback',
        ]);
    for (final r in requests) {
      expect(r.headers['authorization'] ?? r.headers['Authorization'],
          'Bearer tok');
    }
    expect(jsonDecode(requests[0].body), {'message': 'كم رصيدي'});
    expect(jsonDecode(requests[1].body), {'intentKey': 'wallet.balance'});
    expect(jsonDecode(requests[3].body), {'queryId': 'q-1', 'helpful': true});
  });

  group('conversation', () {
    late _Repo repo;
    late AssistantCubit cubit;
    setUp(() {
      repo = _Repo();
      cubit = AssistantCubit(repo);
    });
    tearDown(() => cubit.close());

    test('question then answer; blank text and double sends are ignored',
        () async {
      expect(cubit.ask('   '), isFalse);
      repo.gate = Completer();
      expect(cubit.ask(' كم رصيدي '), isTrue);
      expect(cubit.state.sending, isTrue);
      expect(cubit.ask('سؤال ثان'), isFalse);
      repo.gate!.complete();
      await pumpEventQueue();
      expect(repo.asked, [(message: 'كم رصيدي', intentKey: null)]);
      expect(cubit.state.sending, isFalse);
      expect(cubit.state.messages, hasLength(2));
      expect(cubit.state.messages.first, const AssistantQuestion('كم رصيدي'));
    });

    test('a topic is asked by key and shown by its title', () async {
      cubit.askTopic(
          const AssistantTopic(key: 'points.earn', titleAr: 'كيف أجمع؟'));
      await pumpEventQueue();
      expect(repo.asked.single, (message: null, intentKey: 'points.earn'));
      expect(cubit.state.messages.first, const AssistantQuestion('كيف أجمع؟'));
    });

    test('a failed question is kept once and can be retried', () async {
      repo.error = const YallaCashFailure(code: 'network_error', message: 'x');
      cubit.ask('كم رصيدي');
      await pumpEventQueue();
      expect(cubit.state.failure?.code, 'network_error');
      expect(cubit.state.messages, hasLength(1));
      repo.error = null;
      await cubit.retry();
      expect(cubit.state.failure, isNull);
      expect(cubit.state.messages, hasLength(2));
      expect(repo.asked, hasLength(2));
    });

    test('rating: once per answer, undone when rejected', () async {
      cubit.ask('كم رصيدي');
      await pumpEventQueue();
      AssistantAnswer last() => cubit.state.messages.last as AssistantAnswer;
      repo.feedbackError = const YallaCashFailure(message: 'x');
      await cubit.rate(last(), helpful: true);
      expect(last().helpful, isNull);
      repo.feedbackError = null;
      await cubit.rate(last(), helpful: false);
      await cubit.rate(last(), helpful: true);
      expect(last().helpful, isFalse);
    });

    test('topics load once; a failed load is tried again', () async {
      repo.topicsError = const YallaCashFailure(message: 'x');
      await cubit.loadTopics();
      expect(cubit.state.topicsLoad, AssistantTopicsLoad.failure);
      repo.topicsError = null;
      await cubit.loadTopics();
      await cubit.loadTopics();
      expect(cubit.state.topics, hasLength(1));
      expect(repo.topicCalls, 2);
    });

    test('closing while waiting does not throw', () async {
      repo.gate = Completer();
      cubit.ask('كم رصيدي');
      await cubit.close();
      repo.gate!.complete();
      await pumpEventQueue();
      // The chat may still be on screen after the session ended.
      expect(cubit.ask('سؤال'), isFalse);
      await cubit.loadTopics();
      await cubit.retry();
    });
  });

  test('in-memory demo has no invented answers', () async {
    final repo =
        InMemoryYallaCashRepository(YallaCashStore.demo()..loginDemoCustomer());
    final reply = await repo.askAssistant(message: 'كم رصيدي');
    expect(reply.outcome, AssistantOutcome.fallback);
    expect(reply.showSupport, isTrue);
    expect(reply.answer, isNull);
    expect(await repo.getAssistantTopics(), isEmpty);
  });

  test('a storage error reads as "label already seen"', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const store = SecureAssistantHintStore();
    expect(await store.isSeen(), isTrue);
    await store.markSeen();
  });
}
