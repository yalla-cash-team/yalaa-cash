import 'dart:async';

import 'package:flutter/material.dart' hide Banner;
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_customer/src/ui/components.dart';
import 'package:yalla_cash_customer/src/ui/premium.dart';
import 'package:yalla_cash_customer/src/ui/tokens.dart';

/// "مساعد يلا كاش": the help chat. The conversation lives in [cubit], owned
/// by the shell, so the drawer and the floating button open the same one.
/// Answers come from the backend's approved knowledge base only.
class CustomerAssistantPage extends StatefulWidget {
  const CustomerAssistantPage({
    required this.cubit,
    required this.onContactSupport,
    required this.onOpenMembership,
    required this.storeAction,
    super.key,
  });

  static const fallbackText =
      'لم أتمكن من الوصول إلى إجابة دقيقة. يمكنك التواصل مع فريق الدعم مباشرة.';
  static const supportLabel = 'تواصل مع الدعم عبر واتساب';

  final AssistantCubit cubit;

  /// The app's existing Contact Us action. It takes no argument: nothing from
  /// the conversation can be passed along.
  final Future<void> Function() onContactSupport;
  final VoidCallback onOpenMembership;

  /// Opens a store's page, or null when this store can't be opened here.
  final VoidCallback? Function(String storeId) storeAction;

  @override
  State<CustomerAssistantPage> createState() => _CustomerAssistantPageState();
}

class _CustomerAssistantPageState extends State<CustomerAssistantPage> {
  final _input = TextEditingController();

  @override
  void initState() {
    super.initState();
    unawaited(widget.cubit.loadTopics());
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _send() {
    if (widget.cubit.ask(_input.text)) _input.clear();
  }

  Future<void> _contactSupport() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.onContactSupport();
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('تعذر فتح واتساب.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('مساعد يلا كاش')),
      body: SafeArea(
        child: StreamBuilder<AssistantState>(
          stream: widget.cubit.stream,
          initialData: widget.cubit.state,
          builder: (context, _) {
            // The cubit outlives this page: always read its current state.
            final state = widget.cubit.state;
            final items = _items(state);
            return Column(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.topCenter,
                    // Reversed: the newest message stays in view.
                    child: ListView.builder(
                      key: const ValueKey('assistant-messages'),
                      reverse: true,
                      shrinkWrap: true,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(
                        YcSpace.gutter,
                        YcSpace.md,
                        YcSpace.gutter,
                        YcSpace.md,
                      ),
                      itemCount: items.length,
                      itemBuilder: (context, index) => Padding(
                        padding: const EdgeInsets.only(bottom: YcSpace.sm),
                        child: items[items.length - 1 - index],
                      ),
                    ),
                  ),
                ),
                _Composer(
                  controller: _input,
                  sending: state.sending,
                  onSend: _send,
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  List<Widget> _items(AssistantState state) {
    final cubit = widget.cubit;
    final failure = state.failure;
    final messages = state.messages;
    return [
      _Intro(
        state: state,
        onTopic: state.sending ? null : cubit.askTopic,
        onRetry: () => unawaited(cubit.loadTopics()),
      ),
      for (final (index, message) in messages.indexed)
        switch (message) {
          AssistantQuestion(:final text) => _Bubble(mine: true, text: text),
          AssistantAnswer() => _AnswerView(
              key: ValueKey('assistant-answer-${message.reply.queryId}-$index'),
              message: message,
              // Only the newest answer offers follow-up questions.
              showSuggestions: index == messages.length - 1 && !state.sending,
              onTopic: cubit.askTopic,
              onRate: (helpful) =>
                  unawaited(cubit.rate(message, helpful: helpful)),
              onContactSupport: _contactSupport,
              onOpenMembership: widget.onOpenMembership,
              storeAction: widget.storeAction,
            ),
        },
      if (state.sending) const _Typing(),
      if (failure != null)
        YcInlineBanner(
          key: const ValueKey('assistant-error'),
          message: _failureMessage(failure),
          tone: YcTone.danger,
          actionLabel: 'إعادة المحاولة',
          onAction: () => unawaited(cubit.retry()),
        ),
    ];
  }
}

String _failureMessage(YallaCashFailure failure) {
  if (failure.isUnauthorized || failure.code == 'unauthorized') {
    return 'انتهت الجلسة. سجّل الدخول مرة أخرى.';
  }
  if (failure.statusCode == 429) {
    return 'أسئلة كثيرة خلال وقت قصير. حاول بعد دقيقة.';
  }
  if (failure.code == 'network_error') {
    return 'تعذر الاتصال بالخادم. تحقق من الشبكة وحاول مجدداً.';
  }
  return 'تعذر إرسال سؤالك. حاول مجدداً.';
}

// ---------------------------------------------------------------------------
// Welcome and topic shortcuts
// ---------------------------------------------------------------------------

class _Intro extends StatefulWidget {
  const _Intro({
    required this.state,
    required this.onTopic,
    required this.onRetry,
  });

  final AssistantState state;

  /// Null while a question is waiting.
  final ValueChanged<AssistantTopic>? onTopic;
  final VoidCallback onRetry;

  @override
  State<_Intro> createState() => _IntroState();
}

class _IntroState extends State<_Intro> {
  String? _category;

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final ask = widget.onTopic;
    final open = state.topics.where((g) => g.category == _category).firstOrNull;
    return YcCard(
      key: const ValueKey('assistant-intro'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const YcIconBadge(Icons.smart_toy_rounded, circle: true),
              const SizedBox(width: YcSpace.sm),
              Expanded(
                child: Text('أهلاً! كيف فينا نساعدك؟',
                    style: YcType.section(context)),
              ),
            ],
          ),
          const SizedBox(height: YcSpace.xs),
          Text(
            state.topics.isEmpty
                ? 'اكتب سؤالك بالأسفل.'
                : 'اكتب سؤالك بالأسفل، أو اختر موضوعاً.',
            style: YcType.body(context),
          ),
          if (state.topicsLoad == AssistantTopicsLoad.loading)
            const Padding(
              padding: EdgeInsets.only(top: YcSpace.sm),
              child: LinearProgressIndicator(
                key: ValueKey('assistant-topics-loading'),
                semanticsLabel: 'جارٍ تحميل المواضيع',
              ),
            ),
          if (state.topicsLoad == AssistantTopicsLoad.failure)
            Padding(
              padding: const EdgeInsets.only(top: YcSpace.sm),
              child: YcInlineBanner(
                message: 'تعذر تحميل المواضيع.',
                tone: YcTone.warning,
                actionLabel: 'إعادة المحاولة',
                onAction: widget.onRetry,
              ),
            ),
          if (state.topics.isNotEmpty) ...[
            const SizedBox(height: YcSpace.sm),
            Wrap(
              spacing: YcSpace.xs,
              runSpacing: YcSpace.xxs,
              children: [
                for (final group in state.topics)
                  ChoiceChip(
                    label: Text(group.titleAr),
                    selected: group.category == _category,
                    showCheckmark: false,
                    onSelected: (selected) => setState(
                        () => _category = selected ? group.category : null),
                  ),
              ],
            ),
            if (open != null) ...[
              const SizedBox(height: YcSpace.xs),
              _TopicList(topics: open.topics, onTopic: ask),
            ],
          ],
        ],
      ),
    );
  }
}

/// Tappable questions, one per line so long titles wrap instead of clipping.
class _TopicList extends StatelessWidget {
  const _TopicList({required this.topics, required this.onTopic});

  final List<AssistantTopic> topics;
  final ValueChanged<AssistantTopic>? onTopic;

  @override
  Widget build(BuildContext context) {
    final ask = onTopic;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final topic in topics)
          Padding(
            padding: const EdgeInsets.only(top: YcSpace.xxs),
            child: OutlinedButton(
              onPressed: ask == null ? null : () => ask(topic),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 48),
                alignment: AlignmentDirectional.centerStart,
                padding: const EdgeInsets.symmetric(
                  horizontal: YcSpace.sm,
                  vertical: YcSpace.xs,
                ),
              ),
              child: Text(topic.titleAr, textAlign: TextAlign.start),
            ),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Messages
// ---------------------------------------------------------------------------

class _Bubble extends StatelessWidget {
  const _Bubble({required this.mine, required this.text});

  final bool mine;
  final String text;

  @override
  Widget build(BuildContext context) {
    final surface = YcSurface.of(context);
    const radius = Radius.circular(YcRadius.md);
    const tail = Radius.circular(4);
    return Align(
      alignment: mine
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: FractionallySizedBox(
        widthFactor: .86,
        child: Align(
          alignment: mine
              ? AlignmentDirectional.centerEnd
              : AlignmentDirectional.centerStart,
          child: Semantics(
            liveRegion: !mine,
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: YcSpace.md,
                vertical: YcSpace.sm,
              ),
              decoration: BoxDecoration(
                color: mine ? YallaColors.primaryStrong : surface.card,
                border: mine ? null : Border.all(color: surface.hairline),
                borderRadius: BorderRadiusDirectional.only(
                  topStart: radius,
                  topEnd: radius,
                  bottomStart: mine ? radius : tail,
                  bottomEnd: mine ? tail : radius,
                ),
              ),
              child: Text(
                text,
                style: YcType.body(context)?.copyWith(
                  color: mine ? Colors.white : YcColors.of(context).ink,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Typing extends StatelessWidget {
  const _Typing();

  @override
  Widget build(BuildContext context) => Align(
        key: const ValueKey('assistant-typing'),
        alignment: AlignmentDirectional.centerStart,
        child: Semantics(
          label: 'جارٍ البحث عن إجابة',
          liveRegion: true,
          child: const Padding(
            padding: EdgeInsets.all(YcSpace.xs),
            child: SizedBox.square(
              dimension: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
          ),
        ),
      );
}

class _AnswerView extends StatelessWidget {
  const _AnswerView({
    required this.message,
    required this.showSuggestions,
    required this.onTopic,
    required this.onRate,
    required this.onContactSupport,
    required this.onOpenMembership,
    required this.storeAction,
    super.key,
  });

  final AssistantAnswer message;
  final bool showSuggestions;
  final ValueChanged<AssistantTopic> onTopic;
  final ValueChanged<bool> onRate;
  final VoidCallback onContactSupport;
  final VoidCallback onOpenMembership;
  final VoidCallback? Function(String storeId) storeAction;

  @override
  Widget build(BuildContext context) {
    final reply = message.reply;
    final text = switch (reply.outcome) {
      AssistantOutcome.answer => reply.answer ?? '',
      AssistantOutcome.suggestions => 'ماذا تقصد تحديداً؟ اختر السؤال الأقرب:',
      AssistantOutcome.fallback => CustomerAssistantPage.fallbackText,
    };
    // Suggestions ARE the reply when the question was unclear.
    final suggestions =
        showSuggestions || reply.outcome == AssistantOutcome.suggestions
            ? reply.suggestions
            : const <AssistantTopic>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Bubble(mine: false, text: text),
        for (final card in reply.cards)
          Padding(
            padding: const EdgeInsets.only(top: YcSpace.xs),
            child: _card(card),
          ),
        if (reply.showSupport || reply.outcome == AssistantOutcome.fallback)
          Padding(
            padding: const EdgeInsets.only(top: YcSpace.xs),
            child: FilledButton.icon(
              key: const ValueKey('assistant-support'),
              onPressed: onContactSupport,
              icon: const Icon(Icons.message_outlined),
              label: const Text(CustomerAssistantPage.supportLabel),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
            ),
          ),
        if (reply.outcome == AssistantOutcome.answer)
          _Rating(helpful: message.helpful, onRate: onRate),
        if (suggestions.isNotEmpty) ...[
          if (reply.outcome == AssistantOutcome.answer)
            Padding(
              padding: const EdgeInsets.only(top: YcSpace.xxs),
              child: Text('أسئلة قد تهمك', style: YcType.meta(context)),
            ),
          _TopicList(topics: suggestions, onTopic: onTopic),
        ],
      ],
    );
  }

  Widget _card(AssistantCard card) => YcCard(
        padding: EdgeInsets.zero,
        child: switch (card) {
          AssistantPointsCard() => YcListRow(
              icon: Icons.stars_rounded,
              iconTone: YcTone.warning,
              title: 'رصيدك: ${formatNumber(card.pointsBalance)} نقطة',
              titleMaxLines: 2,
              subtitle:
                  'المتاح للاستخدام: ${formatNumber(card.availablePoints)} نقطة',
            ),
          AssistantStoreCard() => YcListRow(
              icon: Icons.storefront_rounded,
              title: card.name,
              titleMaxLines: 2,
              subtitle: '${card.category} · ${card.city}',
              onTap: storeAction(card.id),
            ),
          AssistantOfferCard() => YcListRow(
              icon: Icons.local_offer_rounded,
              iconTone: YcTone.warning,
              title: card.title,
              titleMaxLines: 2,
              subtitle: card.discountLabel == null
                  ? card.storeName
                  : '${card.storeName} · ${card.discountLabel}',
              onTap: storeAction(card.storeId),
            ),
          AssistantMembershipCard() => YcListRow(
              icon: Icons.workspace_premium_rounded,
              title: card.levelName == null
                  ? 'لم تصل إلى مستوى بعد'
                  : 'مستواك: ${card.levelName}',
              titleMaxLines: 2,
              subtitle: switch ((card.nextLevelName, card.percent)) {
                (final next?, final percent?) => 'التقدم نحو $next: $percent%',
                _ => null,
              },
              onTap: onOpenMembership,
            ),
        },
      );
}

class _Rating extends StatelessWidget {
  const _Rating({required this.helpful, required this.onRate});

  final bool? helpful;
  final ValueChanged<bool> onRate;

  @override
  Widget build(BuildContext context) {
    if (helpful != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: YcSpace.xs),
        child: Text('شكراً على ملاحظتك.', style: YcType.meta(context)),
      );
    }
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('هل أفادك الجواب؟', style: YcType.meta(context)),
        IconButton(
          tooltip: 'أفادني',
          onPressed: () => onRate(true),
          icon: const Icon(Icons.thumb_up_outlined, size: 20),
        ),
        IconButton(
          tooltip: 'لم يفدني',
          onPressed: () => onRate(false),
          icon: const Icon(Icons.thumb_down_outlined, size: 20),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Input
// ---------------------------------------------------------------------------

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.sending,
    required this.onSend,
  });

  final TextEditingController controller;
  final bool sending;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final surface = YcSurface.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: surface.card,
        border: Border(top: BorderSide(color: surface.hairline)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          YcSpace.sm,
          YcSpace.xs,
          YcSpace.sm,
          YcSpace.xs,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('assistant-input'),
                controller: controller,
                minLines: 1,
                maxLines: 4,
                maxLength: assistantMaxMessageLength,
                keyboardType: TextInputType.text,
                textInputAction: TextInputAction.send,
                // Keeps the keyboard open after sending.
                onEditingComplete: onSend,
                // The counter appears only near the limit.
                buildCounter: (context,
                        {required currentLength,
                        required isFocused,
                        required maxLength}) =>
                    currentLength < assistantMaxMessageLength - 50
                        ? null
                        : Text('$currentLength / $maxLength',
                            style: YcType.meta(context)),
                decoration: const InputDecoration(hintText: 'اكتب سؤالك...'),
              ),
            ),
            const SizedBox(width: YcSpace.xs),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (context, value, _) => IconButton.filled(
                key: const ValueKey('assistant-send'),
                tooltip: 'إرسال',
                onPressed: sending || value.text.trim().isEmpty ? null : onSend,
                style: IconButton.styleFrom(fixedSize: const Size(48, 48)),
                icon: const Icon(Icons.send_rounded),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
