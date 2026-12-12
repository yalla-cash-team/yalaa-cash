import { Injectable, Logger } from "@nestjs/common";
import { CustomerService } from "../customer/customer.service";
import { MembershipStatusService } from "../membership/membership-status.service";
import { businessDateOf } from "../offers/offer-dates";
import { publiclyVisibleOfferWhere } from "../offers/offers.service";
import { PrismaService } from "../prisma/prisma.service";
import { canonicalTokens, DIALECT_SYNONYMS, tokenSimilarity } from "./engine/arabic";

export type AssistantCard =
  | { type: "points"; pointsBalance: number; availablePoints: number }
  | { type: "store"; id: string; name: string; category: string; city: string }
  | { type: "offer"; id: string; storeId: string; storeName: string; title: string; discountLabel: string | null }
  | { type: "membership"; levelName: string | null; nextLevelName: string | null; percent: number | null };

export interface ResolvedData {
  vars: Record<string, string>;
  cards: AssistantCard[];
  showSupport?: boolean;
}

const MAX_CARDS = 5;

/// Business-type words customers often leave out of a store's name
/// ("محل البركة" for "مطعم البركة"). They never identify a store alone.
const STORE_TYPE_WORDS = new Set(
  canonicalTokens(
    "مطعم مطاعم مقهى مقاهي كافيه كافتيريا صيدلية صيدليات مكتبة مكتبات صالون صالونات حلويات سوبرماركت سوبر ماركت ميني مول " +
      "بقالية سمانة مخبز فرن افران ملحمة عيادة مركز معرض شركة مؤسسة",
  ),
);

/// Words that are assistant topics (متجر، عرض، نقاط...), not store names.
const TOPIC_WORDS = new Set(Object.values(DIALECT_SYNONYMS));

function formatNumber(value: number | bigint): string {
  return BigInt(value).toString().replace(/\B(?=(\d{3})+(?!\d))/g, ",");
}

/// Read-only data for dynamic answers. Every resolver reads only the asking
/// customer's own data (id from the JWT) or public data (stores, offers).
/// Returns null when the data is not available: the caller then falls back
/// to human support instead of answering with missing values.
@Injectable()
export class AssistantResolversService {
  private readonly logger = new Logger(AssistantResolversService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly customers: CustomerService,
    private readonly membership: MembershipStatusService,
  ) {}

  async resolve(resolver: string, customerId: string, question: string, now: Date): Promise<ResolvedData | null> {
    try {
      switch (resolver) {
        case "POINTS_BALANCE":
          return await this.points(customerId);
        case "LAST_PURCHASE":
          return await this.lastPurchase(customerId);
        case "ACCOUNT_INFO":
          return await this.account(customerId);
        case "STORES_SEARCH":
          return await this.stores(customerId, question);
        case "OFFERS_CURRENT":
          return await this.offers(customerId, question, now);
        case "MEMBERSHIP_STATUS":
          return await this.membershipStatus(customerId, now);
        case "MEMBERSHIP_RULES":
          return await this.membershipRules();
        case "SUPPORT":
          return { vars: {}, cards: [], showSupport: true };
        default:
          return null;
      }
    } catch (error) {
      // Never leak details to the customer; the caller falls back.
      this.logger.warn(`Resolver ${resolver} failed: ${(error as Error).name}`);
      return null;
    }
  }

  private async points(customerId: string): Promise<ResolvedData> {
    // Points only: the internal point value is never exposed here.
    const points = await this.customers.getPoints(customerId);
    return {
      vars: {
        pointsBalance: formatNumber(points.pointsBalance),
        availablePoints: formatNumber(points.availablePoints),
        heldPoints: formatNumber(points.heldPoints),
      },
      cards: [{ type: "points", pointsBalance: points.pointsBalance, availablePoints: points.availablePoints }],
    };
  }

  private async lastPurchase(customerId: string): Promise<ResolvedData | null> {
    const last = await this.prisma.loyaltyTransaction.findFirst({
      where: { customerId },
      orderBy: { createdAt: "desc" },
      select: { amountSyp: true, createdAt: true, store: { select: { name: true } } },
    });
    if (!last) return null;
    const [y, m, d] = businessDateOf(last.createdAt).split("-");
    return {
      vars: { storeName: last.store.name, amountSyp: formatNumber(last.amountSyp), date: `${d}/${m}/${y}` },
      cards: [],
      // A missing purchase usually needs a person: offer WhatsApp right away.
      showSupport: true,
    };
  }

  private async account(customerId: string): Promise<ResolvedData> {
    const profile = await this.customers.getProfile(customerId);
    return { vars: { name: profile.name, governorate: profile.governorate }, cards: [] };
  }

  /// Active stores in the customer's governorate, in display order.
  private async governorateStores(customerId: string) {
    const profile = await this.prisma.customerProfile.findUnique({
      where: { userId: customerId },
      select: { governorateId: true },
    });
    return this.prisma.store.findMany({
      where: { isActive: true, ...(profile?.governorateId ? { governorateId: profile.governorateId } : {}) },
      orderBy: [{ displayOrder: "asc" }, { name: "asc" }],
      take: 200,
      select: { id: true, name: true, category: true, city: true },
    });
  }

  /// Stores whose name is mentioned in the question (misspellings tolerated).
  /// A full-name mention wins; otherwise the distinctive words are enough, so
  /// "محل البركة" finds "مطعم البركة". Business types, topic words and the
  /// store's own city are not distinctive: "المحلات بحلب" names no store.
  private mentioned<T extends { name: string; city: string }>(stores: T[], question: string): T[] {
    const query = canonicalTokens(question);
    const contains = (words: string[]) =>
      words.length > 0 && words.every((w) => query.some((q) => tokenSimilarity(q, w) > 0));
    const full = stores.filter((s) => contains(canonicalTokens(s.name)));
    if (full.length) return full;
    return stores.filter((s) => {
      const city = new Set(canonicalTokens(s.city));
      return contains(
        canonicalTokens(s.name).filter((w) => !STORE_TYPE_WORDS.has(w) && !TOPIC_WORDS.has(w) && !city.has(w)),
      );
    });
  }

  /// The question with any store name from the customer's governorate replaced
  /// by the topic word "متجر", so "وين صيدلية الشفاء" is matched like
  /// "وين المتجر". Null when no store is named (or stores can't be read).
  async generalizeStoreNames(customerId: string, question: string): Promise<string | null> {
    try {
      const named = this.mentioned(await this.governorateStores(customerId), question);
      if (!named.length) return null;
      const nameWords = named.flatMap((s) => canonicalTokens(s.name)).filter((w) => !TOPIC_WORDS.has(w));
      const rest = canonicalTokens(question).filter((q) => !nameWords.some((w) => tokenSimilarity(q, w) > 0));
      return [...rest, "متجر"].join(" ");
    } catch (error) {
      this.logger.warn(`Store names lookup failed: ${(error as Error).name}`);
      return null;
    }
  }

  private async stores(customerId: string, question: string): Promise<ResolvedData | null> {
    const all = await this.governorateStores(customerId);
    if (!all.length) return null;
    const named = this.mentioned(all, question);
    const shown = (named.length ? named : all).slice(0, MAX_CARDS);
    return {
      vars: { storeCount: formatNumber(all.length) },
      cards: shown.map((s) => ({ type: "store", id: s.id, name: s.name, category: s.category, city: s.city })),
    };
  }

  private async offers(customerId: string, question: string, now: Date): Promise<ResolvedData | null> {
    const stores = await this.governorateStores(customerId);
    const named = this.mentioned(stores, question);
    const storeIds = (named.length ? named : stores).map((s) => s.id);
    const base = publiclyVisibleOfferWhere(now);
    const offers = await this.prisma.storeOffer.findMany({
      where: { ...base, storeId: { in: storeIds } },
      orderBy: [{ displayOrder: "asc" }, { createdAt: "desc" }],
      take: MAX_CARDS,
      select: { id: true, storeId: true, title: true, discountLabel: true, store: { select: { name: true } } },
    });
    if (!offers.length) return null;
    return {
      vars: { offerCount: formatNumber(offers.length) },
      cards: offers.map((o) => ({
        type: "offer",
        id: o.id,
        storeId: o.storeId,
        storeName: o.store.name,
        title: o.title,
        discountLabel: o.discountLabel,
      })),
    };
  }

  private async membershipStatus(customerId: string, now: Date): Promise<ResolvedData | null> {
    const status = await this.membership.status(customerId, now);
    if (!status.enabled) return null;
    return {
      // nextLevelName is absent at the top level, so an answer that needs it
      // falls back instead of showing an empty value.
      vars: {
        levelName: status.currentLevel?.nameAr ?? "لم تصل إلى مستوى بعد",
        ...(status.nextLevel ? { nextLevelName: status.nextLevel.nameAr } : {}),
      },
      cards: [
        {
          type: "membership",
          levelName: status.currentLevel?.nameAr ?? null,
          nextLevelName: status.nextLevel?.nameAr ?? null,
          percent: status.progress?.percent ?? null,
        },
      ],
    };
  }

  private async membershipRules(): Promise<ResolvedData | null> {
    const rules = (await this.membership.rules()) as Record<string, unknown>;
    if (rules.enabled !== true) return null;
    return {
      vars: {
        windowDays: formatNumber(rules.windowDays as number),
        eligibleAmountAboveSyp: formatNumber(rules.eligibleAmountAboveSyp as number),
      },
      cards: [],
    };
  }
}
