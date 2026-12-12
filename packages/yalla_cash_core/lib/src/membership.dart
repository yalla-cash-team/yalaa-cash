import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:yalla_cash_core/src/core/failure.dart';
import 'package:yalla_cash_core/src/domain/yalla_cash_repository.dart';

/// Customer membership levels (`GET /customer/loyalty/status|rules|history`).
///
/// Everything shown comes from the backend: levels, targets, progress,
/// window and benefits are computed there from the customer's own purchases.
/// Nothing is calculated or invented on the device.

YallaCashFailure _invalid(String field) => YallaCashFailure(
      code: 'invalid_response',
      message: 'استجابة الخادم غير متوقعة.',
      details: 'Membership.$field',
    );

Map<String, Object?> _map(Object? value, String field) {
  if (value is Map) return value.cast<String, Object?>();
  throw _invalid(field);
}

int _int(Object? value, String field) {
  if (value is int) return value;
  if (value is num && value == value.roundToDouble()) return value.toInt();
  throw _invalid(field);
}

String _str(Object? value, String field) {
  if (value is String) return value;
  throw _invalid(field);
}

DateTime? _date(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toUtc() : null;

List<String> _strings(Object? value) => value is List
    ? [
        for (final v in value)
          if (v is String) v
      ]
    : const [];

class MembershipLevel extends Equatable {
  const MembershipLevel(
      {required this.key, required this.rank, required this.nameAr});

  factory MembershipLevel.fromJson(Map<String, Object?> json) =>
      MembershipLevel(
        key: _str(json['key'], 'level.key'),
        rank: _int(json['rank'] ?? 0, 'level.rank'),
        nameAr: _str(json['nameAr'], 'level.nameAr'),
      );

  /// SILVER | GOLD | PLATINUM | DIAMOND
  final String key;
  final int rank;
  final String nameAr;

  @override
  List<Object?> get props => [key, rank, nameAr];
}

/// One requirement towards the next level.
class MembershipMeasure extends Equatable {
  const MembershipMeasure({
    required this.required,
    required this.current,
    required this.remaining,
    required this.percent,
  });

  factory MembershipMeasure.fromJson(Map<String, Object?> json, String field) =>
      MembershipMeasure(
        required: _int(json['required'], '$field.required'),
        current: _int(json['current'], '$field.current'),
        remaining: _int(json['remaining'], '$field.remaining'),
        percent: _int(json['percent'], '$field.percent').clamp(0, 100),
      );

  final int required;
  final int current;
  final int remaining;

  /// 0..100
  final int percent;

  bool get done => remaining == 0;

  @override
  List<Object?> get props => [required, current, remaining, percent];
}

class MembershipProgress extends Equatable {
  const MembershipProgress({
    required this.purchases,
    required this.valueSyp,
    required this.activeWeeks,
    required this.percent,
  });

  factory MembershipProgress.fromJson(Map<String, Object?> json) =>
      MembershipProgress(
        purchases: MembershipMeasure.fromJson(
            _map(json['purchases'], 'purchases'), 'purchases'),
        valueSyp: MembershipMeasure.fromJson(
            _map(json['valueSyp'], 'valueSyp'), 'valueSyp'),
        activeWeeks: MembershipMeasure.fromJson(
            _map(json['activeWeeks'], 'activeWeeks'), 'activeWeeks'),
        percent: _int(json['percent'], 'progress.percent').clamp(0, 100),
      );

  final MembershipMeasure purchases;
  final MembershipMeasure valueSyp;
  final MembershipMeasure activeWeeks;

  /// The weakest of the three measures.
  final int percent;

  @override
  List<Object?> get props => [purchases, valueSyp, activeWeeks, percent];
}

class MembershipStatus extends Equatable {
  const MembershipStatus({
    required this.enabled,
    this.membershipStartDate,
    this.currentLevel,
    this.benefits = const [],
    this.levelSince,
    this.nextLevel,
    this.progress,
    this.purchaseCount = 0,
    this.purchaseValueSyp = 0,
    this.activeWeeks = 0,
    this.ignoredSmallInvoices = 0,
    this.windowDays = 0,
    this.activityBlockCount = 0,
    this.windowStartDate,
    this.windowEndDate,
    this.eligibleAmountAboveSyp = 0,
    this.oldestEligibleLeavesAt,
    this.daysUntilOldestEligibleLeaves,
  });

  /// The program is switched off (or not approved yet).
  static const disabled = MembershipStatus(enabled: false);

  factory MembershipStatus.fromJson(Map<String, Object?> json) {
    if (json['enabled'] != true) return disabled;
    final current = json['currentLevel'];
    final next = json['nextLevel'];
    final progress = json['progress'];
    final metrics = _map(json['metrics'], 'metrics');
    final window = _map(json['window'], 'window');
    final days = json['daysUntilOldestEligibleLeaves'];
    return MembershipStatus(
      enabled: true,
      membershipStartDate: json['membershipStartDate'] as String?,
      currentLevel: current is Map
          ? MembershipLevel.fromJson(_map(current, 'currentLevel'))
          : null,
      benefits: current is Map ? _strings(current['benefits']) : const [],
      levelSince: _date(json['levelSince']),
      nextLevel: next is Map
          ? MembershipLevel.fromJson(_map(next, 'nextLevel'))
          : null,
      progress: progress is Map
          ? MembershipProgress.fromJson(_map(progress, 'progress'))
          : null,
      purchaseCount: _int(metrics['purchaseCount'], 'metrics.purchaseCount'),
      purchaseValueSyp:
          _int(metrics['purchaseValueSyp'], 'metrics.purchaseValueSyp'),
      activeWeeks: _int(metrics['activeWeeks'], 'metrics.activeWeeks'),
      ignoredSmallInvoices:
          _int(metrics['ignoredSmallInvoices'], 'metrics.ignoredSmallInvoices'),
      windowDays: _int(window['windowDays'], 'window.windowDays'),
      activityBlockCount:
          _int(window['activityBlockCount'], 'window.activityBlockCount'),
      windowStartDate: window['startDate'] as String?,
      windowEndDate: window['endDate'] as String?,
      eligibleAmountAboveSyp:
          _int(json['eligibleAmountAboveSyp'], 'eligibleAmountAboveSyp'),
      oldestEligibleLeavesAt: _date(json['oldestEligibleLeavesAt']),
      daysUntilOldestEligibleLeaves: days is int ? days : null,
    );
  }

  final bool enabled;

  /// Day of the customer's first eligible purchase (YYYY-MM-DD); null until
  /// they make one. It never changes afterwards.
  final String? membershipStartDate;
  final MembershipLevel? currentLevel;

  /// Approved, display-only benefits of [currentLevel].
  final List<String> benefits;
  final DateTime? levelSince;
  final MembershipLevel? nextLevel;

  /// Towards [nextLevel]; null at the top level.
  final MembershipProgress? progress;
  final int purchaseCount;
  final int purchaseValueSyp;
  final int activeWeeks;

  /// The customer's invoices in the window at or below [eligibleAmountAboveSyp].
  final int ignoredSmallInvoices;
  final int windowDays;
  final int activityBlockCount;
  final String? windowStartDate;
  final String? windowEndDate;

  /// Only invoices ABOVE this amount count.
  final int eligibleAmountAboveSyp;
  final DateTime? oldestEligibleLeavesAt;
  final int? daysUntilOldestEligibleLeaves;

  @override
  List<Object?> get props => [
        enabled,
        membershipStartDate,
        currentLevel,
        benefits,
        levelSince,
        nextLevel,
        progress,
        purchaseCount,
        purchaseValueSyp,
        activeWeeks,
        ignoredSmallInvoices,
        windowDays,
        activityBlockCount,
        windowStartDate,
        windowEndDate,
        eligibleAmountAboveSyp,
        oldestEligibleLeavesAt,
        daysUntilOldestEligibleLeaves,
      ];
}

/// One level with its targets, for "how levels work".
class MembershipLevelRule extends Equatable {
  const MembershipLevelRule({
    required this.level,
    required this.minPurchaseCount,
    required this.minActiveWeeks,
    required this.minPurchaseValueSyp,
    this.benefits = const [],
  });

  factory MembershipLevelRule.fromJson(Map<String, Object?> json) =>
      MembershipLevelRule(
        level: MembershipLevel.fromJson(json),
        minPurchaseCount:
            _int(json['minPurchaseCount'], 'rule.minPurchaseCount'),
        minActiveWeeks: _int(json['minActiveWeeks'], 'rule.minActiveWeeks'),
        minPurchaseValueSyp:
            _int(json['minPurchaseValueSyp'], 'rule.minPurchaseValueSyp'),
        benefits: _strings(json['benefits']),
      );

  final MembershipLevel level;
  final int minPurchaseCount;
  final int minActiveWeeks;
  final int minPurchaseValueSyp;
  final List<String> benefits;

  @override
  List<Object?> get props =>
      [level, minPurchaseCount, minActiveWeeks, minPurchaseValueSyp, benefits];
}

class MembershipRulesInfo extends Equatable {
  const MembershipRulesInfo({
    required this.enabled,
    this.levels = const [],
    this.windowDays = 0,
    this.eligibleAmountAboveSyp = 0,
  });

  static const disabled = MembershipRulesInfo(enabled: false);

  factory MembershipRulesInfo.fromJson(Map<String, Object?> json) {
    if (json['enabled'] != true) return disabled;
    final levels = json['levels'];
    if (levels is! List) throw _invalid('levels');
    return MembershipRulesInfo(
      enabled: true,
      levels: [
        for (final l in levels)
          MembershipLevelRule.fromJson(_map(l, 'levels[]'))
      ],
      windowDays: _int(json['windowDays'], 'windowDays'),
      eligibleAmountAboveSyp:
          _int(json['eligibleAmountAboveSyp'], 'eligibleAmountAboveSyp'),
    );
  }

  final bool enabled;
  final List<MembershipLevelRule> levels;
  final int windowDays;
  final int eligibleAmountAboveSyp;

  @override
  List<Object?> get props =>
      [enabled, levels, windowDays, eligibleAmountAboveSyp];
}

class MembershipHistoryEntry extends Equatable {
  const MembershipHistoryEntry({
    required this.id,
    required this.fromLevel,
    required this.toLevel,
    required this.upgrade,
    required this.createdAt,
  });

  factory MembershipHistoryEntry.fromJson(Map<String, Object?> json) {
    final from = json['fromLevel'];
    final to = json['toLevel'];
    return MembershipHistoryEntry(
      id: _str(json['id'], 'history.id'),
      fromLevel: from is Map
          ? MembershipLevel.fromJson(_map(from, 'fromLevel'))
          : null,
      toLevel: to is Map ? MembershipLevel.fromJson(_map(to, 'toLevel')) : null,
      upgrade: json['direction'] == 'UP',
      createdAt:
          _date(json['createdAt']) ?? (throw _invalid('history.createdAt')),
    );
  }

  final String id;
  final MembershipLevel? fromLevel;
  final MembershipLevel? toLevel;
  final bool upgrade;
  final DateTime createdAt;

  @override
  List<Object?> get props => [id, fromLevel, toLevel, upgrade, createdAt];
}

List<MembershipHistoryEntry> membershipHistoryFromJson(
    Map<String, Object?> json) {
  if (json['enabled'] != true) return const [];
  final items = json['items'];
  if (items is! List) throw _invalid('items');
  return [
    for (final item in items)
      MembershipHistoryEntry.fromJson(_map(item, 'items[]'))
  ];
}

// ---------------------------------------------------------------------------
// Cubit
// ---------------------------------------------------------------------------

enum MembershipLoad { loading, ready, failure }

class MembershipState extends Equatable {
  const MembershipState({
    this.load = MembershipLoad.loading,
    this.status,
    this.rules,
    this.history = const [],
    this.failure,
  });

  final MembershipLoad load;
  final MembershipStatus? status;
  final MembershipRulesInfo? rules;
  final List<MembershipHistoryEntry> history;
  final YallaCashFailure? failure;

  @override
  List<Object?> get props => [load, status, rules, history, failure];
}

/// Loads the signed-in customer's own membership (status, rules, history).
class MembershipCubit extends Cubit<MembershipState> {
  MembershipCubit(this._repository) : super(const MembershipState());

  final YallaCashRepository _repository;

  Future<void> load() async {
    emit(MembershipState(
        load: MembershipLoad.loading,
        status: state.status,
        rules: state.rules,
        history: state.history));
    try {
      final status = await _repository.getMembershipStatus();
      if (!status.enabled) {
        if (!isClosed) {
          emit(const MembershipState(
              load: MembershipLoad.ready, status: MembershipStatus.disabled));
        }
        return;
      }
      final results = await Future.wait<Object>([
        _repository.getMembershipRules(),
        _repository.getMembershipHistory(),
      ]);
      if (isClosed) return;
      emit(MembershipState(
        load: MembershipLoad.ready,
        status: status,
        rules: results[0] as MembershipRulesInfo,
        history: results[1] as List<MembershipHistoryEntry>,
      ));
    } catch (error, stackTrace) {
      if (isClosed) return;
      final failure = error is YallaCashFailure
          ? error
          : YallaCashFailure(
              code: 'unexpected_error',
              message: 'حدث خطأ غير متوقع. حاول مرة أخرى.',
              details: error);
      if (error is! YallaCashFailure) {
        debugPrint('MEMBERSHIP ERROR: $error\n$stackTrace');
      }
      emit(MembershipState(
          load: MembershipLoad.failure,
          failure: failure,
          status: state.status,
          rules: state.rules,
          history: state.history));
    }
  }
}
