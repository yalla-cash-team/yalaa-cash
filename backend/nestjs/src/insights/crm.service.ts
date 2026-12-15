import { Injectable, NotFoundException } from "@nestjs/common";
import { Prisma } from "@prisma/client";
import { presentAuthMethod } from "../common/presenters";
import { PrismaService } from "../prisma/prisma.service";
import { InsightSettingsService, InsightThresholds } from "./insight-settings.service";

export type SegmentKey = "never" | "low" | "high";
export const SEGMENT_KEYS: SegmentKey[] = ["never", "low", "high"];
/** "declining" overlaps the purchasing segments (a flag, not a fourth group). */
export type AudienceSegment = SegmentKey | "declining";
export const AUDIENCE_SEGMENTS: AudienceSegment[] = ["never", "low", "high", "declining"];

export interface CustomerActivityRow {
  id: string;
  name: string;
  phone: string | null;
  authMethod: string;
  governorate: string;
  governorateId: string | null;
  cityId: string | null;
  createdAt: Date;
  pointsBalance: number;
  totalCount: number;
  totalAmountSyp: number;
  currentCount: number;
  currentAmountSyp: number;
  previousCount: number;
  lastPurchaseAt: Date | null;
  segment: SegmentKey;
  declining: boolean;
}

export interface CrmCustomerQuery {
  segment?: AudienceSegment;
  q?: string;
  governorateId?: string;
  cityId?: string;
  authMethod?: string;
  sort?: "name" | "createdAt" | "lastPurchaseAt" | "totalAmountSyp" | "totalCount" | "pointsBalance";
  order?: "asc" | "desc";
  page?: number;
  pageSize?: number;
}

interface RawRow {
  id: string;
  name: string;
  phone: string | null;
  authMethod: string | null;
  governorate: string;
  governorateId: string | null;
  cityId: string | null;
  createdAt: Date;
  pointsBalance: bigint;
  totalCount: bigint;
  totalAmount: bigint | null;
  currentCount: bigint;
  currentAmount: bigint | null;
  previousCount: bigint;
  lastPurchaseAt: Date | null;
}

/** Classifies one customer. Only recorded purchases count (never GPS). */
export function classify(
  counts: { totalCount: number; currentCount: number; previousCount: number },
  t: Pick<InsightThresholds, "highFrequencyMinPurchases" | "declineMinPreviousPurchases" | "declineDropPercent">,
): { segment: SegmentKey; declining: boolean } {
  const segment: SegmentKey =
    counts.totalCount === 0
      ? "never"
      : counts.currentCount >= t.highFrequencyMinPurchases
        ? "high"
        : "low";
  const declining =
    counts.previousCount >= t.declineMinPreviousPurchases &&
    counts.currentCount * 100 <= counts.previousCount * (100 - t.declineDropPercent);
  return { segment, declining };
}

/** Letters that are often typed differently in Arabic names. */
export function normaliseName(name: string): string {
  return name
    .normalize("NFKC")
    .replace(/[ً-ْـ]/g, "") // diacritics, tatweel
    .replace(/[إأآٱ]/g, "ا")
    .replace(/ى/g, "ي")
    .replace(/ة/g, "ه")
    .replace(/\s+/g, " ")
    .trim()
    .toLowerCase();
}

/**
 * Customer segmentation, the CRM list, duplicate candidates and notes.
 * Everything is computed from stored purchases on each request, so it is
 * always current; nothing is written except notes.
 */
@Injectable()
export class CrmService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly settings: InsightSettingsService,
  ) {}

  /** Every active (not deleted) customer with purchase counts. */
  async activity(now = new Date(), onlyCustomerId?: string): Promise<{ rows: CustomerActivityRow[]; thresholds: InsightThresholds; currentFrom: Date; previousFrom: Date }> {
    const thresholds = await this.settings.get();
    const day = 86_400_000;
    const currentFrom = new Date(now.getTime() - thresholds.evaluationDays * day);
    const previousFrom = new Date(now.getTime() - 2 * thresholds.evaluationDays * day);
    const raw = await this.prisma.$queryRaw<RawRow[]>(Prisma.sql`
      SELECT cp."userId" AS "id", cp."name", u."phone", u."authMethod"::text AS "authMethod",
             cp."governorate", cp."governorateId", cp."cityId", cp."createdAt", cp."pointsBalance",
             COUNT(t."id") AS "totalCount",
             SUM(t."amountSyp") AS "totalAmount",
             COUNT(t."id") FILTER (WHERE t."createdAt" >= ${currentFrom}) AS "currentCount",
             SUM(t."amountSyp") FILTER (WHERE t."createdAt" >= ${currentFrom}) AS "currentAmount",
             COUNT(t."id") FILTER (WHERE t."createdAt" >= ${previousFrom} AND t."createdAt" < ${currentFrom}) AS "previousCount",
             MAX(t."createdAt") AS "lastPurchaseAt"
      FROM "CustomerProfile" cp
      JOIN "User" u ON u."id" = cp."userId"
      LEFT JOIN "LoyaltyTransaction" t ON t."customerId" = cp."userId" AND t."createdAt" <= ${now}
      WHERE u."deletedAt" IS NULL AND u."isActive" = true
        ${onlyCustomerId ? Prisma.sql`AND cp."userId" = ${onlyCustomerId}::uuid` : Prisma.empty}
      GROUP BY cp."userId", u."id"
    `);
    const rows = raw.map((r) => {
      const counts = {
        totalCount: Number(r.totalCount),
        currentCount: Number(r.currentCount),
        previousCount: Number(r.previousCount),
      };
      return {
        id: r.id,
        name: r.name,
        phone: r.phone,
        authMethod: presentAuthMethod(r.authMethod as never),
        governorate: r.governorate,
        governorateId: r.governorateId,
        cityId: r.cityId,
        createdAt: r.createdAt,
        pointsBalance: Number(r.pointsBalance),
        ...counts,
        totalAmountSyp: Number(r.totalAmount ?? 0n),
        currentAmountSyp: Number(r.currentAmount ?? 0n),
        lastPurchaseAt: r.lastPurchaseAt,
        ...classify(counts, thresholds),
      };
    });
    return { rows, thresholds, currentFrom, previousFrom };
  }

  async segments(now = new Date()) {
    const { rows, thresholds, currentFrom } = await this.activity(now);
    const summarise = (members: CustomerActivityRow[]) => ({
      count: members.length,
      purchaseCount: members.reduce((s, r) => s + r.currentCount, 0),
      purchaseAmountSyp: members.reduce((s, r) => s + r.currentAmountSyp, 0),
      lifetimePurchaseCount: members.reduce((s, r) => s + r.totalCount, 0),
      lifetimeAmountSyp: members.reduce((s, r) => s + r.totalAmountSyp, 0),
    });
    return {
      thresholds,
      period: { from: currentFrom.toISOString(), to: now.toISOString() },
      totalCustomers: rows.length,
      segments: SEGMENT_KEYS.map((key) => ({
        key,
        ...summarise(rows.filter((r) => r.segment === key)),
      })),
      declining: summarise(rows.filter((r) => r.declining)),
    };
  }

  async customers(query: CrmCustomerQuery, now = new Date()) {
    const { rows } = await this.activity(now);
    const q = query.q?.trim();
    const digits = q?.replace(/\D/g, "");
    const needle = q ? normaliseName(q) : "";
    let list = rows.filter((r) => {
      if (query.segment === "declining" ? !r.declining : query.segment && r.segment !== query.segment) return false;
      if (query.governorateId && r.governorateId !== query.governorateId) return false;
      if (query.cityId && r.cityId !== query.cityId) return false;
      if (query.authMethod && r.authMethod !== query.authMethod) return false;
      if (!q) return true;
      return (
        normaliseName(r.name).includes(needle) ||
        r.id.startsWith(q.toLowerCase()) ||
        (!!digits && digits.length >= 3 && (r.phone ?? "").replace(/\D/g, "").includes(digits))
      );
    });
    const sort = query.sort ?? "createdAt";
    const dir = query.order === "asc" ? 1 : -1;
    const value = (r: CustomerActivityRow): number | string =>
      sort === "name"
        ? normaliseName(r.name)
        : sort === "createdAt"
          ? r.createdAt.getTime()
          : sort === "lastPurchaseAt"
            ? (r.lastPurchaseAt?.getTime() ?? 0)
            : r[sort];
    list = [...list].sort((a, b) => {
      const x = value(a);
      const y = value(b);
      return (x < y ? -1 : x > y ? 1 : a.id.localeCompare(b.id)) * dir;
    });
    const pageSize = Math.min(Math.max(query.pageSize ?? 25, 1), 100);
    const page = Math.max(query.page ?? 1, 1);
    return {
      total: list.length,
      page,
      pageSize,
      items: list.slice((page - 1) * pageSize, page * pageSize).map((r) => ({
        ...r,
        createdAt: r.createdAt.toISOString(),
        lastPurchaseAt: r.lastPurchaseAt?.toISOString() ?? null,
      })),
    };
  }

  /** Customer ids of the given segments (union, de-duplicated). */
  async segmentMembers(segments: AudienceSegment[], now = new Date()): Promise<string[]> {
    if (!segments.length) return [];
    const { rows } = await this.activity(now);
    return rows
      .filter((r) => segments.some((s) => (s === "declining" ? r.declining : r.segment === s)))
      .map((r) => r.id);
  }

  /**
   * Possible duplicate accounts, for a person to check. Nothing is merged or
   * deleted. Signals: the same normalised name in the same governorate, or
   * the same last nine phone digits stored in different formats.
   */
  async duplicates() {
    const customers = await this.prisma.customerProfile.findMany({
      where: { user: { deletedAt: null } },
      select: {
        userId: true,
        name: true,
        governorate: true,
        governorateId: true,
        createdAt: true,
        pointsBalance: true,
        user: { select: { phone: true, email: true, authMethod: true } },
        _count: { select: { transactions: true } },
      },
    });
    const groups = new Map<string, { reason: string; members: typeof customers }>();
    const add = (key: string, reason: string, c: (typeof customers)[number]) => {
      const group = groups.get(key) ?? { reason, members: [] };
      group.members.push(c);
      groups.set(key, group);
    };
    for (const c of customers) {
      const name = normaliseName(c.name);
      if (name.length >= 3) add(`name:${name}|${c.governorateId ?? c.governorate}`, "same_name_governorate", c);
      const digits = (c.user.phone ?? "").replace(/\D/g, "");
      if (digits.length >= 9) add(`phone:${digits.slice(-9)}`, "same_phone_digits", c);
    }
    return {
      items: [...groups.values()]
        .filter((g) => g.members.length > 1)
        .map((g) => ({
          reason: g.reason,
          customers: g.members.map((c) => ({
            id: c.userId,
            name: c.name,
            phone: c.user.phone,
            email: c.user.email,
            authMethod: presentAuthMethod(c.user.authMethod),
            governorate: c.governorate,
            createdAt: c.createdAt.toISOString(),
            pointsBalance: Number(c.pointsBalance),
            purchaseCount: c._count.transactions,
          })),
        }))
        .sort((a, b) => b.customers.length - a.customers.length),
    };
  }

  async notes(customerId: string) {
    await this.assertCustomer(customerId);
    const notes = await this.prisma.customerNote.findMany({
      where: { customerId },
      orderBy: { createdAt: "desc" },
    });
    return { items: notes.map(presentNote) };
  }

  async addNote(authorUserId: string, customerId: string, body: string) {
    await this.assertCustomer(customerId);
    const author = await this.prisma.user.findUnique({
      where: { id: authorUserId },
      select: { email: true, adminProfile: { select: { displayName: true } } },
    });
    const note = await this.prisma.customerNote.create({
      data: {
        customerId,
        authorUserId,
        authorName: author?.adminProfile?.displayName || author?.email || "مسؤول",
        body: body.trim(),
      },
    });
    return presentNote(note);
  }

  async deleteNote(customerId: string, noteId: string) {
    const { count } = await this.prisma.customerNote.deleteMany({ where: { id: noteId, customerId } });
    if (!count) throw new NotFoundException("Note was not found.");
    return { deleted: true };
  }

  private async assertCustomer(customerId: string) {
    const found = await this.prisma.customerProfile.findUnique({
      where: { userId: customerId },
      select: { userId: true },
    });
    if (!found) throw new NotFoundException("Customer was not found.");
  }
}

function presentNote(note: { id: string; authorUserId: string | null; authorName: string; body: string; createdAt: Date }) {
  return {
    id: note.id,
    authorUserId: note.authorUserId,
    authorName: note.authorName,
    body: note.body,
    createdAt: note.createdAt.toISOString(),
  };
}
