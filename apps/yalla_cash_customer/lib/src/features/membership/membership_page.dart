import 'dart:async';

import 'package:flutter/material.dart' hide Banner;
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_customer/src/ui/components.dart';
import 'package:yalla_cash_customer/src/ui/premium.dart';
import 'package:yalla_cash_customer/src/ui/tokens.dart';

/// "مستواي": the signed-in customer's membership level. Every figure comes
/// from the backend (`/customer/loyalty/*`), computed from the customer's own
/// purchases; nothing is calculated or invented here.
class CustomerMembershipPage extends StatefulWidget {
  const CustomerMembershipPage({required this.repository, super.key});

  final YallaCashRepository repository;

  @override
  State<CustomerMembershipPage> createState() => _CustomerMembershipPageState();
}

class _CustomerMembershipPageState extends State<CustomerMembershipPage> {
  late final MembershipCubit _cubit = MembershipCubit(widget.repository);

  @override
  void initState() {
    super.initState();
    unawaited(_cubit.load());
  }

  @override
  void dispose() {
    unawaited(_cubit.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('مستواي')),
      body: StreamBuilder<MembershipState>(
        stream: _cubit.stream,
        initialData: _cubit.state,
        builder: (context, snapshot) {
          final state = snapshot.data ?? _cubit.state;
          return RefreshIndicator(
            onRefresh: _cubit.load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(
                YcSpace.gutter,
                YcSpace.md,
                YcSpace.gutter,
                YcSpace.xxl,
              ),
              children: _content(state),
            ),
          );
        },
      ),
    );
  }

  List<Widget> _content(MembershipState state) {
    final status = state.status;
    void retry() => unawaited(_cubit.load());
    if (status == null) {
      return [
        if (state.load == MembershipLoad.failure)
          YcCard(
            key: const ValueKey('membership-error'),
            child: YcErrorState(
              title: 'تعذر تحميل مستواك',
              description: _failureMessage(state.failure),
              onRetry: retry,
            ),
          )
        else
          const YcSkeleton(
              key: ValueKey('membership-loading'), label: 'جارٍ تحميل مستواك'),
      ];
    }
    if (!status.enabled) {
      return const [
        YcCard(
          key: ValueKey('membership-disabled'),
          child: YcEmptyState(
            icon: Icons.workspace_premium_outlined,
            title: 'برنامج مستويات العضوية غير متاح حالياً',
            description: 'ستظهر هنا تفاصيل مستواك عند تفعيل البرنامج.',
          ),
        ),
      ];
    }
    final gap = const SizedBox(height: YcSpace.md);
    return [
      if (state.load == MembershipLoad.loading) const LinearProgressIndicator(),
      if (state.load == MembershipLoad.failure)
        YcInlineBanner(
          message: 'تعذر تحديث مستواك.',
          tone: YcTone.danger,
          actionLabel: 'إعادة المحاولة',
          onAction: retry,
        ),
      _LevelHero(status: status),
      gap,
      _NextLevelCard(status: status),
      gap,
      _PeriodCard(status: status),
      if (status.benefits.isNotEmpty) ...[
        gap,
        _BenefitsCard(benefits: status.benefits)
      ],
      if (state.rules?.enabled == true) ...[
        gap,
        _LevelsGuide(rules: state.rules!, current: status.currentLevel)
      ],
      if (state.history.isNotEmpty) ...[
        gap,
        _HistoryCard(history: state.history)
      ],
    ];
  }
}

String _failureMessage(YallaCashFailure? failure) {
  if (failure != null &&
      (failure.statusCode == 401 || failure.code == 'unauthorized')) {
    return 'انتهت الجلسة. سجّل الدخول مرة أخرى.';
  }
  if (failure?.statusCode == 429) {
    return 'طلبات كثيرة خلال وقت قصير. حاول بعد دقيقة.';
  }
  if (failure?.code == 'network_error') {
    return 'تعذر الاتصال بالخادم. تحقق من الشبكة وحاول مجدداً.';
  }
  return 'تحقق من اتصالك ثم حاول مجدداً.';
}

String _syp(int value) => '${formatNumber(value)} ل.س';

/// Arabic counted nouns: one, two, a "few" form for 3-10 (by the last two
/// digits), and the singular again from 11 on.
String _counted(int n,
        {required String one,
        required String two,
        required String few,
        required String many}) =>
    switch (n) {
      1 => one,
      2 => two,
      _ when n % 100 >= 3 && n % 100 <= 10 => '${formatNumber(n)} $few',
      _ => '${formatNumber(n)} $many',
    };

String _purchases(int n) => _counted(n,
    one: 'عملية شراء واحدة',
    two: 'عمليتا شراء',
    few: 'عمليات شراء',
    many: 'عملية شراء');

String _activeWeeks(int n) => _counted(n,
    one: 'أسبوع نشاط واحد',
    two: 'أسبوعا نشاط',
    few: 'أسابيع نشاط',
    many: 'أسبوع نشاط');

/// "2026-09-14" -> "14/09/2026".
String _calendarDate(String? value) {
  final parts = value?.split('-');
  if (parts == null || parts.length != 3) return value ?? '';
  return '${parts[2]}/${parts[1]}/${parts[0]}';
}

class _LevelHero extends StatelessWidget {
  const _LevelHero({required this.status});

  final MembershipStatus status;

  @override
  Widget build(BuildContext context) {
    final level = status.currentLevel;
    final since = status.levelSince;
    return YcCard(
      key: const ValueKey('membership-hero'),
      child: Row(
        children: [
          YcIconBadge(
            level == null
                ? Icons.workspace_premium_outlined
                : Icons.workspace_premium_rounded,
            tone: level == null ? YcTone.neutral : YcTone.brand,
            size: 56,
            circle: true,
          ),
          const SizedBox(width: YcSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('مستواك الحالي', style: YcType.meta(context)),
                const SizedBox(height: YcSpace.xxs),
                Text(
                  level?.nameAr ?? 'لم تصل إلى مستوى بعد',
                  style: YcType.title(context),
                ),
                if (level != null && since != null)
                  Text('منذ ${formatDate(since.toLocal())}',
                      style: YcType.meta(context)),
                const SizedBox(height: YcSpace.xxs),
                Text(
                  status.membershipStartDate == null
                      ? 'تبدأ عضويتك تلقائياً عند أول عملية شراء تتجاوز '
                          '${formatNumber(status.eligibleAmountAboveSyp)} ليرة سورية.'
                      : 'تاريخ بدء عضويتك: '
                          '${_calendarDate(status.membershipStartDate)}',
                  key: const ValueKey('membership-start'),
                  style: YcType.meta(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NextLevelCard extends StatelessWidget {
  const _NextLevelCard({required this.status});

  final MembershipStatus status;

  @override
  Widget build(BuildContext context) {
    final next = status.nextLevel;
    final progress = status.progress;
    if (next == null || progress == null) {
      return const YcCard(
        key: ValueKey('membership-top'),
        child: YcEmptyState(
          icon: Icons.emoji_events_rounded,
          tone: YcTone.success,
          title: 'وصلت إلى أعلى مستوى',
          description:
              'حافظ على نشاطك خلال فترة التقييم للبقاء في هذا المستوى.',
        ),
      );
    }
    return YcCard(
      key: const ValueKey('membership-next'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('للوصول إلى مستوى ${next.nameAr}',
              style: YcType.section(context)),
          const SizedBox(height: YcSpace.xs),
          YcProgressBar(
            value: progress.percent / 100,
            height: 8,
            semanticLabel: 'التقدم نحو مستوى ${next.nameAr}',
          ),
          const SizedBox(height: YcSpace.md),
          _MeasureRow(
            icon: Icons.receipt_long_rounded,
            title: 'عدد المشتريات',
            measure: progress.purchases,
            format: formatNumber,
          ),
          _MeasureRow(
            icon: Icons.payments_outlined,
            title: 'قيمة المشتريات',
            measure: progress.valueSyp,
            format: _syp,
          ),
          _MeasureRow(
            icon: Icons.date_range_rounded,
            title: 'أسابيع النشاط',
            measure: progress.activeWeeks,
            format: formatNumber,
          ),
        ],
      ),
    );
  }
}

class _MeasureRow extends StatelessWidget {
  const _MeasureRow({
    required this.icon,
    required this.title,
    required this.measure,
    required this.format,
  });

  final IconData icon;
  final String title;
  final MembershipMeasure measure;
  final String Function(int) format;

  @override
  Widget build(BuildContext context) {
    final done = measure.done;
    return Padding(
      padding: const EdgeInsets.only(top: YcSpace.sm),
      child: MergeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            YcIconBadge(icon,
                size: 36, tone: done ? YcTone.success : YcTone.brand),
            const SizedBox(width: YcSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: YcType.item(context)),
                  Text(
                    '${format(measure.current)} من ${format(measure.required)}',
                    style: YcType.meta(context),
                  ),
                  const SizedBox(height: YcSpace.xxs),
                  YcProgressBar(value: measure.percent / 100),
                  const SizedBox(height: YcSpace.xxs),
                  Text(
                    done ? 'مكتمل' : 'باقي ${format(measure.remaining)}',
                    style: YcType.meta(context)
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PeriodCard extends StatelessWidget {
  const _PeriodCard({required this.status});

  final MembershipStatus status;

  @override
  Widget build(BuildContext context) {
    final days = status.daysUntilOldestEligibleLeaves;
    final threshold = _syp(status.eligibleAmountAboveSyp);
    final lines = <String>[
      'يُحسب مستواك من مشترياتك خلال آخر ${status.windowDays} يوماً '
          '(من ${_calendarDate(status.windowStartDate)} إلى ${_calendarDate(status.windowEndDate)}).',
      'تُحتسب كل عملية شراء تزيد قيمتها عن $threshold بكامل قيمتها.',
      'مشترياتك المحتسبة: ${formatNumber(status.purchaseCount)} بقيمة ${_syp(status.purchaseValueSyp)}، '
          'خلال ${formatNumber(status.activeWeeks)} من ${formatNumber(status.activityBlockCount)} أسبوع.',
      if (days != null && days > 0)
        'أقدم عملية شراء محتسبة تخرج من فترة التقييم بعد ${formatNumber(days)} يوم.',
    ];
    return YcCard(
      key: const ValueKey('membership-period'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('فترة التقييم', style: YcType.section(context)),
          const SizedBox(height: YcSpace.xs),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: YcSpace.xxs),
              child: Text(line,
                  style: YcType.body(context)?.copyWith(height: 1.6)),
            ),
          if (status.ignoredSmallInvoices > 0) ...[
            const SizedBox(height: YcSpace.xs),
            YcInlineBanner(
              key: const ValueKey('membership-ignored'),
              icon: Icons.info_outline_rounded,
              message:
                  '${formatNumber(status.ignoredSmallInvoices)} عملية شراء بقيمة '
                  '$threshold أو أقل لم تُحتسب ضمن المستوى.',
            ),
          ],
        ],
      ),
    );
  }
}

class _BenefitsCard extends StatelessWidget {
  const _BenefitsCard({required this.benefits});

  final List<String> benefits;

  @override
  Widget build(BuildContext context) => YcCard(
        key: const ValueKey('membership-benefits'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('مزايا مستواك', style: YcType.section(context)),
            const SizedBox(height: YcSpace.xs),
            for (final benefit in benefits)
              Padding(
                padding: const EdgeInsets.only(bottom: YcSpace.xs),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.check_circle_rounded,
                        size: 18, color: YallaColors.success),
                    const SizedBox(width: YcSpace.xs),
                    Expanded(child: Text(benefit, style: YcType.body(context))),
                  ],
                ),
              ),
          ],
        ),
      );
}

class _LevelsGuide extends StatelessWidget {
  const _LevelsGuide({required this.rules, required this.current});

  final MembershipRulesInfo rules;
  final MembershipLevel? current;

  @override
  Widget build(BuildContext context) => YcCard(
        key: const ValueKey('membership-guide'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('مستويات العضوية', style: YcType.section(context)),
            const SizedBox(height: YcSpace.xxs),
            Text(
              'خلال آخر ${rules.windowDays} يوماً، يلزم تحقيق الشروط الثلاثة معاً:',
              style: YcType.meta(context),
            ),
            for (final rule in rules.levels)
              Padding(
                padding: const EdgeInsets.only(top: YcSpace.sm),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    YcIconBadge(
                      Icons.workspace_premium_rounded,
                      size: 36,
                      tone: rule.level.key == current?.key
                          ? YcTone.brand
                          : YcTone.neutral,
                    ),
                    const SizedBox(width: YcSpace.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            rule.level.key == current?.key
                                ? '${rule.level.nameAr} (مستواك)'
                                : rule.level.nameAr,
                            style: YcType.item(context),
                          ),
                          Text(
                            '${_purchases(rule.minPurchaseCount)} · '
                            '${_syp(rule.minPurchaseValueSyp)} · '
                            '${_activeWeeks(rule.minActiveWeeks)}',
                            style: YcType.meta(context),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({required this.history});

  final List<MembershipHistoryEntry> history;

  @override
  Widget build(BuildContext context) => YcCard(
        key: const ValueKey('membership-history'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('سجل المستويات', style: YcType.section(context)),
            for (final entry in history)
              Padding(
                padding: const EdgeInsets.only(top: YcSpace.sm),
                child: Row(
                  children: [
                    YcIconBadge(
                      entry.upgrade
                          ? Icons.trending_up_rounded
                          : Icons.trending_down_rounded,
                      size: 32,
                      tone: entry.upgrade ? YcTone.success : YcTone.warning,
                    ),
                    const SizedBox(width: YcSpace.sm),
                    Expanded(
                      child: Text(_historyText(entry),
                          style: YcType.body(context)),
                    ),
                    Text(formatDate(entry.createdAt.toLocal()),
                        style: YcType.meta(context)),
                  ],
                ),
              ),
          ],
        ),
      );

  static String _historyText(MembershipHistoryEntry entry) {
    final to = entry.toLevel;
    if (to == null) return 'خرجت من مستوى ${entry.fromLevel?.nameAr ?? ''}';
    return entry.upgrade
        ? 'وصلت إلى مستوى ${to.nameAr}'
        : 'انتقلت إلى مستوى ${to.nameAr}';
  }
}
