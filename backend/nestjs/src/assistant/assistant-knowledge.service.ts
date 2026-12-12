import { Injectable } from "@nestjs/common";
import { AssistantIntent } from "@prisma/client";
import { PrismaService } from "../prisma/prisma.service";
import { normalizeArabic } from "./engine/arabic";
import { IntentMatcher } from "./engine/matcher";

export interface KnowledgeIndex {
  matcher: IntentMatcher;
  intents: Map<string, AssistantIntent>;
}

/// The knowledge base as a ready matcher. Customers only ever get APPROVED
/// intents; admins can test with drafts included. Cached briefly; every
/// admin write calls invalidate().
@Injectable()
export class AssistantKnowledgeService {
  static readonly CACHE_MS = 60_000;
  private readonly cache = new Map<string, { at: number; value: KnowledgeIndex }>();

  constructor(private readonly prisma: PrismaService) {}

  invalidate(): void {
    this.cache.clear();
  }

  async index(options: { includeDrafts?: boolean } = {}): Promise<KnowledgeIndex> {
    const mode = options.includeDrafts ? "drafts" : "approved";
    const cached = this.cache.get(mode);
    if (cached && Date.now() - cached.at < AssistantKnowledgeService.CACHE_MS) return cached.value;

    const [rows, synonyms] = await Promise.all([
      this.prisma.assistantIntent.findMany({
        where: { status: { in: options.includeDrafts ? ["APPROVED", "DRAFT"] : ["APPROVED"] } },
        include: { phrases: { select: { textAr: true } } },
        orderBy: [{ displayOrder: "asc" }, { key: "asc" }],
      }),
      this.prisma.assistantSynonym.findMany({ select: { term: true, canonical: true } }),
    ]);
    const synonymMap = Object.fromEntries(synonyms.map((s) => [normalizeArabic(s.term), normalizeArabic(s.canonical)]));
    const matcher = new IntentMatcher(
      rows.map((r) => ({
        key: r.key,
        titleAr: r.titleAr,
        category: r.category,
        // The title is also an example phrase.
        phrases: [r.titleAr, ...r.phrases.map((p) => p.textAr)],
        keywords: r.keywords,
      })),
      synonymMap,
    );
    const value: KnowledgeIndex = {
      matcher,
      intents: new Map(rows.map(({ phrases: _phrases, ...intent }) => [intent.key, intent])),
    };
    this.cache.set(mode, { at: Date.now(), value });
    return value;
  }
}
