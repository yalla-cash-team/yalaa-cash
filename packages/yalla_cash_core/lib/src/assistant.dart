import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:yalla_cash_core/src/core/failure.dart';
import 'package:yalla_cash_core/src/domain/yalla_cash_repository.dart';

/// "مساعد يلا كاش", the in-app help assistant (`/customer/assistant/*`).
///
/// Answers come only from the backend's approved knowledge base and the
/// signed-in customer's own data. Nothing is generated on the device.

/// Longest question the backend accepts.
const assistantMaxMessageLength = 300;

YallaCashFailure _invalid(String field) => YallaCashFailure(
      code: 'invalid_response',
      message: 'استجابة الخادم غير متوقعة.',
      details: 'Assistant.$field',
    );

Map<String, Object?> _map(Object? value, String field) {
  if (value is Map) return value.cast<String, Object?>();
  throw _invalid(field);
}

String _str(Object? value, String field) {
  if (value is String) return value;
  throw _invalid(field);
}

String? _optionalStr(Object? value) => value is String ? value : null;

int _int(Object? value, String field) {
  if (value is num) return value.round();
  throw _invalid(field);
}

/// A question the customer can tap: a suggestion or a listed topic.
class AssistantTopic extends Equatable {
  const AssistantTopic({required this.key, required this.titleAr});

  factory AssistantTopic.fromJson(Map<String, Object?> json) => AssistantTopic(
        key: _str(json['key'], 'topic.key'),
        titleAr: _str(json['titleAr'], 'topic.titleAr'),
      );

  final String key;
  final String titleAr;

  @override
  List<Object?> get props => [key, titleAr];
}

List<AssistantTopic> _topics(Object? value) => value is List
    ? [
        for (final t in value) AssistantTopic.fromJson(_map(t, 'topics[]')),
      ]
    : const [];

class AssistantTopicGroup extends Equatable {
  const AssistantTopicGroup({
    required this.category,
    required this.titleAr,
    required this.topics,
  });

  factory AssistantTopicGroup.fromJson(Map<String, Object?> json) =>
      AssistantTopicGroup(
        category: _str(json['category'], 'group.category'),
        titleAr: _str(json['titleAr'], 'group.titleAr'),
        topics: _topics(json['intents']),
      );

  final String category;
  final String titleAr;
  final List<AssistantTopic> topics;

  @override
  List<Object?> get props => [category, titleAr, topics];
}

/// Parses `GET /customer/assistant/topics` (a bare JSON array).
List<AssistantTopicGroup> assistantTopicsFromJson(Object? json) {
  if (json is! List) throw _invalid('topics');
  return [
    for (final raw in json) AssistantTopicGroup.fromJson(_map(raw, 'topics[]')),
  ];
}

/// Structured data shown under an answer.
sealed class AssistantCard extends Equatable {
  const AssistantCard();

  /// Null for a card type this app version does not know.
  static AssistantCard? fromJson(Map<String, Object?> json) =>
      switch (json['type']) {
        'points' => AssistantPointsCard(
            pointsBalance: _int(json['pointsBalance'], 'card.pointsBalance'),
            availablePoints:
                _int(json['availablePoints'], 'card.availablePoints'),
          ),
        'store' => AssistantStoreCard(
            id: _str(json['id'], 'card.id'),
            name: _str(json['name'], 'card.name'),
            category: _str(json['category'], 'card.category'),
            city: _str(json['city'], 'card.city'),
          ),
        'offer' => AssistantOfferCard(
            id: _str(json['id'], 'card.id'),
            storeId: _str(json['storeId'], 'card.storeId'),
            storeName: _str(json['storeName'], 'card.storeName'),
            title: _str(json['title'], 'card.title'),
            discountLabel: _optionalStr(json['discountLabel']),
          ),
        'membership' => AssistantMembershipCard(
            levelName: _optionalStr(json['levelName']),
            nextLevelName: _optionalStr(json['nextLevelName']),
            percent: json['percent'] == null
                ? null
                : _int(json['percent'], 'card.percent'),
          ),
        _ => null,
      };
}

class AssistantPointsCard extends AssistantCard {
  const AssistantPointsCard(
      {required this.pointsBalance, required this.availablePoints});

  final int pointsBalance;
  final int availablePoints;

  @override
  List<Object?> get props => [pointsBalance, availablePoints];
}

class AssistantStoreCard extends AssistantCard {
  const AssistantStoreCard({
    required this.id,
    required this.name,
    required this.category,
    required this.city,
  });

  final String id;
  final String name;
  final String category;
  final String city;

  @override
  List<Object?> get props => [id, name, category, city];
}

class AssistantOfferCard extends AssistantCard {
  const AssistantOfferCard({
    required this.id,
    required this.storeId,
    required this.storeName,
    required this.title,
    this.discountLabel,
  });

  final String id;
  final String storeId;
  final String storeName;
  final String title;
  final String? discountLabel;

  @override
  List<Object?> get props => [id, storeId, storeName, title, discountLabel];
}

class AssistantMembershipCard extends AssistantCard {
  const AssistantMembershipCard(
      {this.levelName, this.nextLevelName, this.percent});

  final String? levelName;
  final String? nextLevelName;
  final int? percent;

  @override
  List<Object?> get props => [levelName, nextLevelName, percent];
}

enum AssistantOutcome { answer, suggestions, fallback }

class AssistantReply extends Equatable {
  const AssistantReply({
    required this.queryId,
    required this.outcome,
    this.answer,
    this.cards = const [],
    this.suggestions = const [],
    this.showSupport = false,
  });

  factory AssistantReply.fromJson(Map<String, Object?> json) {
    final outcome = switch (json['outcome']) {
      'ANSWER' => AssistantOutcome.answer,
      'SUGGESTIONS' => AssistantOutcome.suggestions,
      'FALLBACK' => AssistantOutcome.fallback,
      _ => throw _invalid('outcome'),
    };
    final cards = json['cards'];
    return AssistantReply(
      queryId: _str(json['queryId'], 'queryId'),
      outcome: outcome,
      answer: outcome == AssistantOutcome.answer
          ? _str(json['answer'], 'answer')
          : null,
      cards: [
        if (cards is List)
          for (final c in cards)
            if (AssistantCard.fromJson(_map(c, 'cards[]')) case final card?)
              card,
      ],
      suggestions: _topics(json['suggestions']),
      showSupport: json['showSupport'] == true,
    );
  }

  final String queryId;
  final AssistantOutcome outcome;

  /// The approved answer text; only for [AssistantOutcome.answer].
  final String? answer;
  final List<AssistantCard> cards;
  final List<AssistantTopic> suggestions;

  /// Show "contact support". The app opens its own Contact Us destination;
  /// nothing from the conversation is attached.
  final bool showSupport;

  @override
  List<Object?> get props =>
      [queryId, outcome, answer, cards, suggestions, showSupport];
}

// ---------------------------------------------------------------------------
// Conversation
// ---------------------------------------------------------------------------

sealed class AssistantMessage extends Equatable {
  const AssistantMessage();
}

class AssistantQuestion extends AssistantMessage {
  const AssistantQuestion(this.text);

  final String text;

  @override
  List<Object?> get props => [text];
}

class AssistantAnswer extends AssistantMessage {
  const AssistantAnswer(this.reply, {this.helpful});

  final AssistantReply reply;

  /// The customer's rating, null until given.
  final bool? helpful;

  @override
  List<Object?> get props => [reply, helpful];
}

enum AssistantTopicsLoad { idle, loading, ready, failure }

class AssistantState extends Equatable {
  const AssistantState({
    this.messages = const [],
    this.topics = const [],
    this.topicsLoad = AssistantTopicsLoad.idle,
    this.sending = false,
    this.failure,
  });

  final List<AssistantMessage> messages;
  final List<AssistantTopicGroup> topics;
  final AssistantTopicsLoad topicsLoad;

  /// A question is waiting for its answer.
  final bool sending;

  /// The last question failed; [AssistantCubit.retry] sends it again.
  final YallaCashFailure? failure;

  AssistantState copyWith({
    List<AssistantMessage>? messages,
    List<AssistantTopicGroup>? topics,
    AssistantTopicsLoad? topicsLoad,
    bool? sending,
    YallaCashFailure? Function()? failure,
  }) =>
      AssistantState(
        messages: messages ?? this.messages,
        topics: topics ?? this.topics,
        topicsLoad: topicsLoad ?? this.topicsLoad,
        sending: sending ?? this.sending,
        failure: failure == null ? this.failure : failure(),
      );

  @override
  List<Object?> get props => [messages, topics, topicsLoad, sending, failure];
}

typedef _Request = ({String? message, String? intentKey});

/// One conversation of the signed-in customer, kept in memory only. Closed
/// when the session ends; calls on a closed conversation do nothing.
class AssistantCubit extends Cubit<AssistantState> {
  AssistantCubit(this._repository) : super(const AssistantState());

  final YallaCashRepository _repository;
  _Request? _last;

  /// Loads the topic shortcuts once; a failed load is tried again.
  Future<void> loadTopics() async {
    if (isClosed ||
        state.topicsLoad == AssistantTopicsLoad.loading ||
        state.topicsLoad == AssistantTopicsLoad.ready) {
      return;
    }
    emit(state.copyWith(topicsLoad: AssistantTopicsLoad.loading));
    try {
      final topics = await _repository.getAssistantTopics();
      if (isClosed) return;
      emit(state.copyWith(
          topics: topics, topicsLoad: AssistantTopicsLoad.ready));
    } catch (_) {
      if (isClosed) return;
      emit(state.copyWith(topicsLoad: AssistantTopicsLoad.failure));
    }
  }

  /// Sends a typed question. Empty text, or a question while one is still
  /// waiting, is ignored; returns whether it was sent.
  bool ask(String text) {
    final message = text.trim();
    if (isClosed || message.isEmpty || state.sending) return false;
    _start(message, (message: message, intentKey: null));
    return true;
  }

  /// Asks a listed topic or a suggestion.
  void askTopic(AssistantTopic topic) {
    if (isClosed || state.sending) return;
    _start(topic.titleAr, (message: null, intentKey: topic.key));
  }

  Future<void> retry() async {
    final last = _last;
    if (isClosed || last == null || state.sending || state.failure == null) {
      return;
    }
    emit(state.copyWith(sending: true, failure: () => null));
    await _send(last);
  }

  /// Rates one answer; the rating is undone if the server rejects it.
  Future<void> rate(AssistantAnswer answer, {required bool helpful}) async {
    if (isClosed || answer.helpful != null) return;
    _setRating(answer.reply.queryId, helpful);
    try {
      await _repository.sendAssistantFeedback(answer.reply.queryId,
          helpful: helpful);
    } catch (_) {
      if (!isClosed) _setRating(answer.reply.queryId, null);
    }
  }

  void _start(String question, _Request request) {
    _last = request;
    emit(state.copyWith(
      messages: [...state.messages, AssistantQuestion(question)],
      sending: true,
      failure: () => null,
    ));
    unawaited(_send(request));
  }

  Future<void> _send(_Request request) async {
    try {
      final reply = await _repository.askAssistant(
          message: request.message, intentKey: request.intentKey);
      if (isClosed) return;
      emit(state.copyWith(
        messages: [...state.messages, AssistantAnswer(reply)],
        sending: false,
      ));
    } catch (error) {
      if (isClosed) return;
      if (error is! YallaCashFailure) {
        // Type only: the question itself is never written to the device log.
        debugPrint('ASSISTANT ERROR: ${error.runtimeType}');
      }
      emit(state.copyWith(
        sending: false,
        failure: () => error is YallaCashFailure
            ? error
            : const YallaCashFailure(
                code: 'unexpected_error',
                message: 'حدث خطأ غير متوقع. حاول مرة أخرى.',
              ),
      ));
    }
  }

  void _setRating(String queryId, bool? helpful) {
    emit(state.copyWith(messages: [
      for (final m in state.messages)
        m is AssistantAnswer && m.reply.queryId == queryId
            ? AssistantAnswer(m.reply, helpful: helpful)
            : m,
    ]));
  }
}

// ---------------------------------------------------------------------------
// First-use label
// ---------------------------------------------------------------------------

/// Remembers on this device that the floating button's first-use label was
/// seen, so it is shown to a new user only once.
abstract class AssistantHintStore {
  Future<bool> isSeen();
  Future<void> markSeen();
}

class InMemoryAssistantHintStore implements AssistantHintStore {
  InMemoryAssistantHintStore({this.seen = false});

  bool seen;

  @override
  Future<bool> isSeen() async => seen;

  @override
  Future<void> markSeen() async {
    seen = true;
  }
}

/// A storage error reads as "seen": the label is optional and must never
/// keep coming back.
class SecureAssistantHintStore implements AssistantHintStore {
  const SecureAssistantHintStore({
    FlutterSecureStorage storage = const FlutterSecureStorage(),
  }) : _storage = storage;

  static const _key = 'yalla_cash_assistant_hint_seen';
  final FlutterSecureStorage _storage;

  @override
  Future<bool> isSeen() async {
    try {
      return await _storage.read(key: _key) != null;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> markSeen() async {
    try {
      await _storage.write(key: _key, value: '1');
    } catch (_) {
      // At worst the label shows once more next time.
    }
  }
}
