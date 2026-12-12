import { BadRequestException, ConflictException, Injectable, NotFoundException } from "@nestjs/common";
import { AssistantIntent, Prisma } from "@prisma/client";
import { MembershipStatusService } from "../membership/membership-status.service";
import { PrismaService } from "../prisma/prisma.service";
import { isLoyaltyIntent, LOG_RETENTION_DAYS, placeholdersOf, RESOLVER_VARIABLES } from "./assistant-constants";
import { AssistantKnowledgeService } from "./assistant-knowledge.service";
import { AssistantService } from "./assistant.service";
import {
  AssistantListQueryDto,
  AssistantTestDto,
  CreateAssistantIntentDto,
  CreateAssistantSynonymDto,
  UpdateAssistantIntentDto,
} from "./dto/assistant.dto";
import { normalizeArabic } from "./engine/arabic";

const DAY_MS = 86_400_000;

/// Admin knowledge-base management. New and edited intents are DRAFT and
/// invisible to customers until an admin approves them.
@Injectable()
export class AssistantAdminService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly knowledge: AssistantKnowledgeService,
    private readonly assistant: AssistantService,
    private readonly membership: MembershipStatusService,
  ) {}

  listIntents(query: AssistantListQueryDto) {
    return this.prisma.assistantIntent.findMany({
      where: query.status ? { status: query.status } : {},
      include: { phrases: { select: { id: true, textAr: true }, orderBy: { createdAt: "asc" } } },
      orderBy: [{ category: "asc" }, { displayOrder: "asc" }, { key: "asc" }],
      take: query.limit,
    });
  }

  async createIntent(actorId: string, dto: CreateAssistantIntentDto) {
    this.checkPlaceholders(dto.answerAr, dto.resolver ?? null);
    try {
      const intent = await this.prisma.assistantIntent.create({
        data: {
          key: dto.key,
          category: dto.category,
          titleAr: dto.titleAr,
          answerAr: dto.answerAr,
          resolver: dto.resolver ?? null,
          keywords: dto.keywords ?? [],
          followUpKeys: dto.followUpKeys ?? [],
          displayOrder: dto.displayOrder ?? 0,
          status: "DRAFT",
          updatedByUserId: actorId,
          phrases: { create: dto.phrases.map((textAr) => ({ textAr, normalized: normalizeArabic(textAr) })) },
        },
        include: { phrases: { select: { id: true, textAr: true } } },
      });
      this.knowledge.invalidate();
      return intent;
    } catch (error) {
      if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === "P2002") {
        throw new ConflictException("An intent with this key already exists.");
      }
      throw error;
    }
  }

  /// Any edit returns the intent to DRAFT: customers keep seeing nothing
  /// from it until it is approved again.
  async updateIntent(actorId: string, id: string, dto: UpdateAssistantIntentDto) {
    const current = await this.findIntent(id);
    const resolver = dto.resolver === undefined ? current.resolver : dto.resolver;
    this.checkPlaceholders(dto.answerAr ?? current.answerAr, resolver);
    const updated = await this.prisma.$transaction(async (tx) => {
      if (dto.phrases) {
        await tx.assistantPhrase.deleteMany({ where: { intentId: id } });
        await tx.assistantPhrase.createMany({
          data: dto.phrases.map((textAr) => ({ intentId: id, textAr, normalized: normalizeArabic(textAr) })),
        });
      }
      return tx.assistantIntent.update({
        where: { id },
        data: {
          category: dto.category,
          titleAr: dto.titleAr,
          answerAr: dto.answerAr,
          resolver: dto.resolver === undefined ? undefined : dto.resolver,
          keywords: dto.keywords,
          followUpKeys: dto.followUpKeys,
          displayOrder: dto.displayOrder,
          status: current.status === "ARCHIVED" ? "ARCHIVED" : "DRAFT",
          approvedByUserId: null,
          approvedAt: null,
          updatedByUserId: actorId,
        },
        include: { phrases: { select: { id: true, textAr: true } } },
      });
    });
    this.knowledge.invalidate();
    return updated;
  }

  async approveIntent(actorId: string, id: string, now = new Date()) {
    const intent = await this.prisma.assistantIntent.findUnique({
      where: { id },
      include: { phrases: { select: { id: true } } },
    });
    if (!intent) throw new NotFoundException("Intent not found.");
    if (intent.status === "ARCHIVED") throw new ConflictException("Archived intents cannot be approved.");
    if (intent.phrases.length === 0) throw new BadRequestException("Add at least one example phrase first.");
    this.checkPlaceholders(intent.answerAr, intent.resolver);
    if (isLoyaltyIntent(intent) && !(await this.membership.rules()).enabled) {
      throw new ConflictException("Loyalty answers can be approved only while the loyalty program is enabled.");
    }
    const approved = await this.prisma.assistantIntent.update({
      where: { id },
      data: { status: "APPROVED", approvedByUserId: actorId, approvedAt: now },
    });
    this.knowledge.invalidate();
    return approved;
  }

  async archiveIntent(actorId: string, id: string) {
    await this.findIntent(id);
    const archived = await this.prisma.assistantIntent.update({
      where: { id },
      data: { status: "ARCHIVED", updatedByUserId: actorId },
    });
    this.knowledge.invalidate();
    return archived;
  }

  listSynonyms() {
    return this.prisma.assistantSynonym.findMany({ orderBy: { term: "asc" } });
  }

  async createSynonym(dto: CreateAssistantSynonymDto) {
    const term = normalizeArabic(dto.term);
    const canonical = normalizeArabic(dto.canonical);
    if (!term || !canonical || term === canonical) {
      throw new BadRequestException("term and canonical must be different words.");
    }
    try {
      const synonym = await this.prisma.assistantSynonym.create({ data: { term, canonical } });
      this.knowledge.invalidate();
      return synonym;
    } catch (error) {
      if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === "P2002") {
        throw new ConflictException("This synonym already exists.");
      }
      throw error;
    }
  }

  async deleteSynonym(id: string) {
    const found = await this.prisma.assistantSynonym.findUnique({ where: { id } });
    if (!found) throw new NotFoundException("Synonym not found.");
    await this.prisma.assistantSynonym.delete({ where: { id } });
    this.knowledge.invalidate();
    return { id, deleted: true };
  }

  /// Masked logs (no customer ids) for improving the knowledge base.
  logs(query: AssistantListQueryDto) {
    return this.prisma.assistantQueryLog.findMany({
      where: query.outcome ? { outcome: query.outcome } : {},
      orderBy: { createdAt: "desc" },
      take: query.limit,
      select: { id: true, maskedText: true, outcome: true, intentKey: true, confidence: true, helpful: true, createdAt: true },
    });
  }

  async stats(now = new Date()) {
    const since = new Date(now.getTime() - LOG_RETENTION_DAYS * DAY_MS);
    const [byOutcome, byIntent, helpful] = await Promise.all([
      this.prisma.assistantQueryLog.groupBy({ by: ["outcome"], where: { createdAt: { gte: since } }, _count: { _all: true } }),
      this.prisma.assistantQueryLog.groupBy({
        by: ["intentKey"],
        where: { createdAt: { gte: since }, intentKey: { not: null } },
        _count: { _all: true },
      }),
      this.prisma.assistantQueryLog.groupBy({
        by: ["helpful"],
        where: { createdAt: { gte: since }, helpful: { not: null } },
        _count: { _all: true },
      }),
    ]);
    return {
      days: LOG_RETENTION_DAYS,
      byOutcome: Object.fromEntries(byOutcome.map((r) => [r.outcome, r._count._all])),
      byIntent: Object.fromEntries(byIntent.map((r) => [r.intentKey ?? "", r._count._all])),
      feedback: {
        helpful: helpful.find((r) => r.helpful === true)?._count._all ?? 0,
        notHelpful: helpful.find((r) => r.helpful === false)?._count._all ?? 0,
      },
    };
  }

  purgeLogs(now = new Date()) {
    return this.assistant.purgeOldLogs(now);
  }

  /// Dry run of the matcher (nothing is logged, no customer data is read).
  async test(dto: AssistantTestDto) {
    const { matcher, intents } = await this.knowledge.index({ includeDrafts: dto.includeDrafts ?? false });
    const match = matcher.match(dto.message);
    return {
      ...match,
      candidates: match.candidates.map((c) => ({
        ...c,
        titleAr: intents.get(c.key)?.titleAr ?? null,
        status: intents.get(c.key)?.status ?? null,
      })),
    };
  }

  private async findIntent(id: string): Promise<AssistantIntent> {
    const intent = await this.prisma.assistantIntent.findUnique({ where: { id } });
    if (!intent) throw new NotFoundException("Intent not found.");
    return intent;
  }

  /// Every {{placeholder}} must be provided by the intent's resolver.
  private checkPlaceholders(answerAr: string, resolver: string | null) {
    const allowed = resolver ? RESOLVER_VARIABLES[resolver] ?? [] : [];
    const unknown = placeholdersOf(answerAr).filter((p) => !allowed.includes(p));
    if (unknown.length) {
      throw new BadRequestException(
        `Placeholders not provided by ${resolver ?? "(no resolver)"}: ${unknown.join(", ")}.`,
      );
    }
  }
}
