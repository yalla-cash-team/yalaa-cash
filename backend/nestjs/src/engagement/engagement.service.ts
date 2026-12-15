import {
  BadRequestException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from "@nestjs/common";
import { Prisma } from "@prisma/client";
import { AUDIENCE_SEGMENTS, AudienceSegment, CrmService } from "../insights/crm.service";
import { OFFER_IMAGE_FLAG, OFFER_ORDER, presentPublicOffer } from "../offers/offer-presenter";
import { publiclyVisibleOfferWhere } from "../offers/offers.service";
import { PrismaService } from "../prisma/prisma.service";

/** Flags for features that need a new app version. All start OFF. */
export const FEATURE_FLAGS = ["analytics", "storeRatings", "personalizedOffers", "merchantTeams"] as const;
export type FeatureFlagKey = (typeof FEATURE_FLAGS)[number];

export const APP_EVENT_NAMES = [
  "app_open",
  "screen_view",
  "store_view",
  "offer_view",
  "notification_open",
] as const;
export type AppEventName = (typeof APP_EVENT_NAMES)[number];

export interface AppEventInput {
  eventId: string;
  name: AppEventName;
  screen?: string;
  storeId?: string;
  offerId?: string;
  broadcastId?: string;
  occurredAt: string;
}

const MAX_CLOCK_SKEW_MS = 5 * 60_000;
const MAX_EVENT_AGE_MS = 7 * 86_400_000;

/**
 * Phase 6: feature flags, minimal usage analytics, verified-purchase store
 * ratings and personalised offer ordering. Nothing here changes points,
 * prices, purchases or settlements.
 */
@Injectable()
export class EngagementService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly crm: CrmService,
  ) {}

  // ---- feature flags ----

  async flags(): Promise<Record<FeatureFlagKey, boolean>> {
    const rows = await this.prisma.featureFlag.findMany();
    const out = Object.fromEntries(FEATURE_FLAGS.map((k) => [k, false])) as Record<FeatureFlagKey, boolean>;
    for (const row of rows) {
      if ((FEATURE_FLAGS as readonly string[]).includes(row.key)) out[row.key as FeatureFlagKey] = row.enabled;
    }
    return out;
  }

  async isEnabled(key: FeatureFlagKey): Promise<boolean> {
    const row = await this.prisma.featureFlag.findUnique({ where: { key } });
    return row?.enabled ?? false;
  }

  async setFlags(adminUserId: string, changes: Partial<Record<FeatureFlagKey, boolean>>) {
    for (const [key, enabled] of Object.entries(changes)) {
      if (!(FEATURE_FLAGS as readonly string[]).includes(key) || typeof enabled !== "boolean") continue;
      await this.prisma.featureFlag.upsert({
        where: { key },
        create: { key, enabled, updatedByUserId: adminUserId },
        update: { enabled, updatedByUserId: adminUserId },
      });
    }
    return this.flags();
  }

  // ---- usage analytics ----

  /**
   * Stores a batch of usage events for the signed-in customer. Ignored
   * (accepted: 0) while the "analytics" flag is off. Repeats are dropped:
   * one notification_open per notification, one app_open per session.
   */
  async ingest(
    userId: string,
    batch: { sessionId: string; appVersion?: string; platform?: string; events: AppEventInput[] },
    now = new Date(),
  ) {
    if (!(await this.isEnabled("analytics"))) return { accepted: 0, enabled: false };
    const rows = batch.events.map((e) => {
      const at = new Date(e.occurredAt);
      const valid =
        !Number.isNaN(at.getTime()) &&
        at.getTime() <= now.getTime() + MAX_CLOCK_SKEW_MS &&
        at.getTime() >= now.getTime() - MAX_EVENT_AGE_MS;
      const dedupKey =
        e.name === "notification_open" && e.broadcastId
          ? `notification_open:${userId}:${e.broadcastId}`
          : e.name === "app_open"
            ? `app_open:${userId}:${batch.sessionId}`
            : `event:${userId}:${e.eventId}`;
      return {
        userId,
        sessionId: batch.sessionId,
        name: e.name,
        screen: e.name === "screen_view" ? (e.screen ?? null) : null,
        storeId: e.storeId ?? null,
        offerId: e.offerId ?? null,
        broadcastId: e.broadcastId ?? null,
        appVersion: batch.appVersion ?? null,
        platform: batch.platform ?? null,
        dedupKey,
        occurredAt: valid ? at : now,
      };
    });
    const result = await this.prisma.appEvent.createMany({ data: rows, skipDuplicates: true });
    return { accepted: result.count, enabled: true };
  }

  /**
   * Usage summary for a period. Detailed events cover the last 90 days;
   * older days come from the anonymous daily totals left by the retention
   * job. Distinct customers cannot be added up across days, so when archived
   * days are included `activeCustomers` is a lower bound and
   * `activeCustomersExact` is false.
   */
  async analyticsSummary(range: { from: Date; to: Date }) {
    const where = { occurredAt: { gte: range.from, lt: range.to } };
    const [byName, activeUsers, screens, stores, offers, daily, archived, archivedDaily] = await Promise.all([
      this.prisma.appEvent.groupBy({ by: ["name"], where, _count: { _all: true } }),
      this.prisma.appEvent.findMany({ where: { ...where, name: "app_open" }, distinct: ["userId"], select: { userId: true } }),
      this.prisma.appEvent.groupBy({ by: ["screen"], where: { ...where, name: "screen_view" }, _count: { _all: true } }),
      this.prisma.appEvent.groupBy({
        by: ["storeId"],
        where: { ...where, name: "store_view", storeId: { not: null } },
        _count: { _all: true },
      }),
      this.prisma.appEvent.groupBy({
        by: ["offerId"],
        where: { ...where, name: "offer_view", offerId: { not: null } },
        _count: { _all: true },
      }),
      this.prisma.$queryRaw<{ day: string; opens: bigint; users: bigint }[]>`
        SELECT to_char(date_trunc('day', "occurredAt" AT TIME ZONE 'UTC' AT TIME ZONE 'Asia/Damascus'), 'YYYY-MM-DD') AS "day",
               COUNT(*) AS "opens", COUNT(DISTINCT "userId") AS "users"
        FROM "AppEvent"
        WHERE "name" = 'app_open' AND "occurredAt" >= ${range.from} AND "occurredAt" < ${range.to}
        GROUP BY 1 ORDER BY 1`,
      this.prisma.$queryRaw<{ name: string; dimension: string; ref: string; events: bigint }[]>`
        SELECT "name", "dimension", "ref", SUM("events") AS "events"
        FROM "AppEventDailyStat"
        WHERE "day" >= (${range.from.toISOString()}::timestamptz AT TIME ZONE 'Asia/Damascus')::date
          AND "day" < (${range.to.toISOString()}::timestamptz AT TIME ZONE 'Asia/Damascus')::date
        GROUP BY 1, 2, 3`,
      this.prisma.$queryRaw<{ day: string; opens: number; users: number }[]>`
        SELECT to_char("day", 'YYYY-MM-DD') AS "day", "events" AS "opens", "customers" AS "users"
        FROM "AppEventDailyStat"
        WHERE "name" = 'app_open' AND "dimension" = ''
          AND "day" >= (${range.from.toISOString()}::timestamptz AT TIME ZONE 'Asia/Damascus')::date
          AND "day" < (${range.to.toISOString()}::timestamptz AT TIME ZONE 'Asia/Damascus')::date
        ORDER BY 1`,
    ]);
    const archivedCount = (name: string, dimension = "", ref = "") =>
      Number(archived.find((r) => r.name === name && r.dimension === dimension && r.ref === ref)?.events ?? 0);
    const merged = (name: string, dimension: string, recent: [string | null, number][]) => {
      const totals = new Map<string, number>();
      for (const [key, views] of recent) if (key != null) totals.set(key, (totals.get(key) ?? 0) + views);
      for (const r of archived) {
        if (r.name === name && r.dimension === dimension) totals.set(r.ref, (totals.get(r.ref) ?? 0) + Number(r.events));
      }
      return [...totals.entries()].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0])).slice(0, 10);
    };
    const topScreens = merged("screen_view", "screen", screens.map((s) => [s.screen, s._count._all]));
    const topStores = merged("store_view", "store", stores.map((s) => [s.storeId, s._count._all]));
    const topOffers = merged("offer_view", "offer", offers.map((o) => [o.offerId, o._count._all]));
    const [storeNames, offerTitles] = await Promise.all([
      this.prisma.store.findMany({ where: { id: { in: topStores.map(([id]) => id) } }, select: { id: true, name: true } }),
      this.prisma.storeOffer.findMany({ where: { id: { in: topOffers.map(([id]) => id) } }, select: { id: true, title: true } }),
    ]);
    const count = (name: string) => (byName.find((r) => r.name === name)?._count._all ?? 0) + archivedCount(name);
    const days = new Map<string, { date: string; opens: number; activeCustomers: number }>();
    for (const d of archivedDaily) days.set(d.day, { date: d.day, opens: Number(d.opens), activeCustomers: Number(d.users) });
    for (const d of daily) {
      const prev = days.get(d.day);
      days.set(d.day, {
        date: d.day,
        opens: (prev?.opens ?? 0) + Number(d.opens),
        activeCustomers: Math.max(prev?.activeCustomers ?? 0, Number(d.users)),
      });
    }
    const archivedPeakCustomers = archivedDaily.reduce((max, d) => Math.max(max, Number(d.users)), 0);
    return {
      from: range.from.toISOString(),
      to: range.to.toISOString(),
      appOpens: count("app_open"),
      activeCustomers: Math.max(activeUsers.length, archivedPeakCustomers),
      activeCustomersExact: archived.length === 0,
      screenViews: count("screen_view"),
      storeViews: count("store_view"),
      offerViews: count("offer_view"),
      notificationOpens: count("notification_open"),
      topScreens: topScreens.map(([screen, views]) => ({ screen, views })),
      topStores: topStores.map(([storeId, views]) => ({
        storeId,
        name: storeNames.find((n) => n.id === storeId)?.name ?? "",
        views,
      })),
      topOffers: topOffers.map(([offerId, views]) => ({
        offerId,
        title: offerTitles.find((t) => t.id === offerId)?.title ?? "",
        views,
      })),
      daily: [...days.values()].sort((a, b) => a.date.localeCompare(b.date)),
    };
  }

  // ---- store ratings ----

  private async ratingSummary(storeId: string) {
    const agg = await this.prisma.storeRating.aggregate({
      where: { storeId },
      _avg: { rating: true },
      _count: { _all: true },
    });
    return {
      average: agg._avg.rating === null ? null : Math.round(agg._avg.rating * 10) / 10,
      count: agg._count._all,
    };
  }

  async storeRating(customerId: string, storeId: string) {
    const enabled = await this.isEnabled("storeRatings");
    const [mine, purchased, summary] = await Promise.all([
      this.prisma.storeRating.findUnique({ where: { storeId_customerId: { storeId, customerId } } }),
      this.prisma.loyaltyTransaction.count({ where: { storeId, customerId } }),
      this.ratingSummary(storeId),
    ]);
    return {
      enabled,
      canRate: enabled && purchased > 0,
      myRating: mine?.rating ?? null,
      ...summary,
    };
  }

  /** Only after a recorded purchase at this store; one rating, updatable. */
  async rate(customerId: string, storeId: string, rating: number) {
    if (!(await this.isEnabled("storeRatings"))) {
      throw new ForbiddenException("Store ratings are not available yet.");
    }
    if (!Number.isInteger(rating) || rating < 1 || rating > 5) {
      throw new BadRequestException("Rating must be 1 to 5 stars.");
    }
    const store = await this.prisma.store.findFirst({ where: { id: storeId, isActive: true }, select: { id: true } });
    if (!store) throw new NotFoundException("Store was not found.");
    const purchased = await this.prisma.loyaltyTransaction.count({ where: { storeId, customerId } });
    if (purchased === 0) {
      throw new ForbiddenException("You can rate a store after a purchase there.");
    }
    await this.prisma.storeRating.upsert({
      where: { storeId_customerId: { storeId, customerId } },
      create: { storeId, customerId, rating },
      update: { rating },
    });
    return this.storeRating(customerId, storeId);
  }

  async adminRatings() {
    const rows = await this.prisma.storeRating.groupBy({
      by: ["storeId"],
      _avg: { rating: true },
      _count: { _all: true },
    });
    const stores = await this.prisma.store.findMany({
      where: { id: { in: rows.map((r) => r.storeId) } },
      select: { id: true, name: true },
    });
    return {
      items: rows
        .map((r) => ({
          storeId: r.storeId,
          storeName: stores.find((s) => s.id === r.storeId)?.name ?? "",
          average: Math.round((r._avg.rating ?? 0) * 10) / 10,
          count: r._count._all,
        }))
        .sort((a, b) => b.count - a.count),
    };
  }

  // ---- personalised offers ----

  /**
   * Existing, currently visible offers ordered for this customer: stores
   * they bought from first (most purchases first), then stores in their
   * city, then their governorate. Offers targeted at segments are shown
   * only to customers in one of those segments. Offer content and prices
   * are never changed.
   */
  async forYou(customerId: string, now = new Date(), limit = 20) {
    if (!(await this.isEnabled("personalizedOffers"))) return { enabled: false, items: [] };
    const profile = await this.prisma.customerProfile.findUnique({
      where: { userId: customerId },
      select: { cityId: true, governorateId: true },
    });
    if (!profile) throw new NotFoundException("Customer was not found.");
    const [offers, purchases, mySegments] = await Promise.all([
      this.prisma.storeOffer.findMany({
        where: publiclyVisibleOfferWhere(now),
        include: { ...OFFER_IMAGE_FLAG, store: { select: { name: true, cityId: true, governorateId: true } } },
        orderBy: OFFER_ORDER,
        take: 500,
      }),
      this.prisma.loyaltyTransaction.groupBy({
        by: ["storeId"],
        where: { customerId },
        _count: { _all: true },
      }),
      this.segmentsOf(customerId, now),
    ]);
    const bought = new Map(purchases.map((p) => [p.storeId, p._count._all]));
    const score = (o: (typeof offers)[number]) =>
      (bought.get(o.storeId) ?? 0) * 1000 +
      (profile.cityId && o.store.cityId === profile.cityId ? 100 : 0) +
      (profile.governorateId && o.store.governorateId === profile.governorateId ? 10 : 0);
    const items = offers
      .filter((o) => !o.audienceSegments.length || o.audienceSegments.some((s) => mySegments.includes(s as AudienceSegment)))
      .map((o, index) => ({ o, index, score: score(o) }))
      .sort((a, b) => b.score - a.score || a.index - b.index)
      .slice(0, limit)
      .map(({ o }) => ({
        ...presentPublicOffer(o),
        storeName: o.store.name,
        reason: bought.has(o.storeId) ? "purchased_store" : o.store.cityId === profile.cityId ? "your_city" : o.store.governorateId === profile.governorateId ? "your_governorate" : "popular",
      }));
    return { enabled: true, items };
  }

  async setOfferAudience(offerId: string, segments: string[]) {
    const clean = [...new Set(segments)];
    if (clean.some((s) => !AUDIENCE_SEGMENTS.includes(s as AudienceSegment))) {
      throw new BadRequestException("Unknown segment.");
    }
    const offer = await this.prisma.storeOffer.update({
      where: { id: offerId },
      data: { audienceSegments: clean },
      select: { id: true, audienceSegments: true },
    }).catch((error) => {
      if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === "P2025") {
        throw new NotFoundException("Offer was not found.");
      }
      throw error;
    });
    return offer;
  }

  private async segmentsOf(customerId: string, now: Date): Promise<AudienceSegment[]> {
    const { rows } = await this.crm.activity(now, customerId);
    const row = rows[0];
    if (!row) return [];
    return [row.segment, ...(row.declining ? (["declining"] as const) : [])];
  }
}
