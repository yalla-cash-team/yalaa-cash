import { BadRequestException, Injectable, Logger, NotFoundException } from "@nestjs/common";
import { AssistantIntent } from "@prisma/client";
import { PrismaService } from "../prisma/prisma.service";
import { MembershipStatusService } from "../membership/membership-status.service";
import { ASSISTANT_CATEGORIES, isLoyaltyIntent, LOG_RETENTION_DAYS, PLACEHOLDER_PATTERN } from "./assistant-constants";
import { AssistantKnowledgeService } from "./assistant-knowledge.service";
import { AssistantCard, AssistantResolversService } from "./assistant-resolvers.service";
import { AskAssistantDto } from "./dto/assistant.dto";
import { maskQuery } from "./engine/mask";
import { MatchOutcome } from "./engine/matcher";

export interface AssistantReply {
  queryId: string;
  outcome: MatchOutcome;
  intent: { key: string; titleAr: string; category: string } | null;
  answer: string | null;
  confidence: number;
  cards: AssistantCard[];
  suggestions: { key: string; titleAr: string }[];
  /// Show the "contact support on WhatsApp" action. The client uses its own
  /// existing Contact Us destination; nothing from the chat is sent.
  showSupport: boolean;
}

const PURGE_INTERVAL_MS = 60 * 60 * 1000;
const DAY_MS = 86_400_000;

/// Customer side of "مساعد يلا كاش": deterministic matching over the
/// APPROVED knowledge base, read-only dynamic data of the asking customer,
/// masked logs kept 30 days. No external AI.
@Injectable()
export class AssistantService {
  private readonly logger = new Logger(AssistantService.name);
  private lastPurgeAt = 0;

  constructor(
    private readonly prisma: PrismaService,
    private readonly knowledge: AssistantKnowledgeService,
    private readonly resolvers: AssistantResolversService,
    private readonly membership: MembershipStatusService,
  ) {}

  async ask(customerId: string, dto: AskAssistantDto, now = new Date()): Promise<AssistantReply> {
    const hasMessage = typeof dto.message === "string" && dto.message.length > 0;
    const hasKey = typeof dto.intentKey === "string";
    if (hasMessage === hasKey) throw new BadRequestException("Send either a message or an intentKey.");

    const { matcher, intents } = await this.available();
    let outcome: MatchOutcome;
    let intent: AssistantIntent | undefined;
    let confidence: number;
    let candidates: { key: string }[] = [];
    if (hasKey) {
      intent = intents.get(dto.intentKey!);
      outcome = intent ? "ANSWER" : "FALLBACK";
      confidence = intent ? 1 : 0;
    } else {
      let match = matcher.match(dto.message!);
      if (match.outcome !== "ANSWER") {
        // A store's name is unknown vocabulary to the knowledge base.
        const generalized = await this.resolvers.generalizeStoreNames(customerId, dto.message!);
        if (generalized) match = matcher.match(generalized);
      }
      outcome = match.outcome;
      confidence = match.confidence;
      candidates = match.candidates;
      intent = match.intentKey ? intents.get(match.intentKey) : undefined;
    }

    let reply: Omit<AssistantReply, "queryId">;
    if (outcome === "ANSWER" && intent) {
      reply = (await this.answer(intent, customerId, dto.message ?? "", confidence, intents, now)) ?? this.fallback(confidence);
    } else {
      const suggestions =
        outcome === "SUGGESTIONS"
          ? candidates
              .map((c) => intents.get(c.key))
              .filter((i): i is AssistantIntent => !!i)
              .map((i) => ({ key: i.key, titleAr: i.titleAr }))
          : [];
      reply = suggestions.length
        ? { outcome, intent: null, answer: null, confidence, cards: [], suggestions, showSupport: false }
        : this.fallback(confidence);
    }

    const log = await this.prisma.assistantQueryLog.create({
      data: {
        customerId,
        maskedText: hasKey ? `[topic:${dto.intentKey}]` : maskQuery(dto.message!),
        outcome: reply.outcome,
        intentKey: reply.intent?.key ?? null,
        confidence: reply.confidence,
      },
      select: { id: true },
    });
    void this.purgeIfDue(now);
    return { queryId: log.id, ...reply };
  }

  /// Approved topics grouped by category, for the chat's shortcut chips.
  async topics() {
    const { intents } = await this.available();
    const groups = new Map<string, { key: string; titleAr: string }[]>();
    for (const intent of intents.values()) {
      const list = groups.get(intent.category) ?? [];
      list.push({ key: intent.key, titleAr: intent.titleAr });
      groups.set(intent.category, list);
    }
    return Object.keys(ASSISTANT_CATEGORIES)
      .filter((c) => groups.has(c))
      .map((category) => ({ category, titleAr: ASSISTANT_CATEGORIES[category], intents: groups.get(category)! }));
  }

  /// Helpful / not helpful on the customer's OWN answer only.
  async feedback(customerId: string, queryId: string, helpful: boolean) {
    const { count } = await this.prisma.assistantQueryLog.updateMany({
      where: { id: queryId, customerId },
      data: { helpful },
    });
    if (count !== 1) throw new NotFoundException("Question not found.");
    return { queryId, helpful };
  }

  /// Deletes masked logs older than LOG_RETENTION_DAYS.
  async purgeOldLogs(now = new Date()) {
    const { count } = await this.prisma.assistantQueryLog.deleteMany({
      where: { createdAt: { lt: new Date(now.getTime() - LOG_RETENTION_DAYS * DAY_MS) } },
    });
    this.lastPurgeAt = now.getTime();
    return { deleted: count };
  }

  /// The approved knowledge base, without the loyalty answers while the
  /// loyalty program is not live: they are neither answered, suggested nor
  /// listed, even if an admin approved them.
  private async available() {
    const { matcher, intents } = await this.knowledge.index();
    if (![...intents.values()].some(isLoyaltyIntent)) return { matcher, intents };
    const { enabled } = await this.membership.rules();
    if (enabled) return { matcher, intents };
    return { matcher, intents: new Map([...intents].filter(([, intent]) => !isLoyaltyIntent(intent))) };
  }

  private async purgeIfDue(now: Date) {
    if (now.getTime() - this.lastPurgeAt < PURGE_INTERVAL_MS) return;
    this.lastPurgeAt = now.getTime();
    try {
      await this.purgeOldLogs(now);
    } catch (error) {
      this.logger.warn(`Assistant log purge failed: ${(error as Error).name}`);
    }
  }

  private async answer(
    intent: AssistantIntent,
    customerId: string,
    question: string,
    confidence: number,
    intents: Map<string, AssistantIntent>,
    now: Date,
  ): Promise<Omit<AssistantReply, "queryId"> | null> {
    let vars: Record<string, string> = {};
    let cards: AssistantCard[] = [];
    let showSupport = false;
    if (intent.resolver) {
      const data = await this.resolvers.resolve(intent.resolver, customerId, question, now);
      if (!data) return null;
      ({ vars, cards } = data);
      showSupport = data.showSupport ?? false;
    }
    let missing = false;
    const answer = intent.answerAr.replace(PLACEHOLDER_PATTERN, (_m, name: string) => {
      const value = vars[name];
      if (value === undefined || value === "") missing = true;
      return value ?? "";
    });
    if (missing) return null;
    return {
      outcome: "ANSWER",
      intent: { key: intent.key, titleAr: intent.titleAr, category: intent.category },
      answer,
      confidence,
      cards,
      suggestions: intent.followUpKeys
        .map((k) => intents.get(k))
        .filter((i): i is AssistantIntent => !!i)
        .map((i) => ({ key: i.key, titleAr: i.titleAr })),
      showSupport,
    };
  }

  private fallback(confidence: number): Omit<AssistantReply, "queryId"> {
    return {
      outcome: "FALLBACK",
      intent: null,
      answer: null,
      confidence,
      cards: [],
      suggestions: [],
      showSupport: true,
    };
  }
}
