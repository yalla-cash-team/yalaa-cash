import {
  BadRequestException,
  Injectable,
  NotFoundException,
} from "@nestjs/common";
import {
  CashRequestStatus,
  PointsEntryType,
  RedemptionStatus,
} from "@prisma/client";
import { presentAuthMethod, toNumber } from "../common/presenters";
import { LoyaltyCalculator } from "../loyalty/loyalty-calculator";
import { PrismaService } from "../prisma/prisma.service";

/** Page size bounds for the history lists. */
export const HISTORY_DEFAULT_LIMIT = 25;
export const HISTORY_MAX_LIMIT = 100;

export interface HistoryQuery {
  limit?: number;
  cursor?: string;
  from?: string;
  to?: string;
}

/**
 * Read-only views of one customer for the Admin profile page.
 *
 * Everything here READS existing rows (profile, purchases, points ledger,
 * cash and product requests, sign-in sessions, deletion requests). Nothing is
 * written, no new data is collected, and no balance or financial figure is
 * recalculated: the totals are plain sums of the stored records.
 *
 * Never returned: password hash, OAuth subject, token hashes, OTP data, the
 * device push tokens or any location coordinates.
 */
@Injectable()
export class CustomerHistoryService {
  constructor(private readonly prisma: PrismaService) {}

  async profile(customerId: string) {
    const customer = await this.prisma.customerProfile.findUnique({
      where: { userId: customerId },
      include: {
        user: {
          select: {
            email: true,
            phone: true,
            authMethod: true,
            isActive: true,
            deletedAt: true,
            createdAt: true,
          },
        },
        governorateRecord: { select: { nameAr: true } },
        cityRecord: { select: { nameAr: true } },
      },
    });
    if (!customer) throw new NotFoundException("Customer was not found.");

    const where = { customerId };
    const [
      purchases,
      firstPurchase,
      byStore,
      ledgerByType,
      cashByStatus,
      productsByStatus,
      deletionRequests,
      settings,
      latest,
    ] = await Promise.all([
      this.prisma.loyaltyTransaction.aggregate({
        where,
        _count: { _all: true },
        _sum: { amountSyp: true, customerPointsEarned: true },
        _max: { createdAt: true },
      }),
      this.prisma.loyaltyTransaction.findFirst({
        where,
        orderBy: { createdAt: "asc" },
        select: { createdAt: true },
      }),
      this.prisma.loyaltyTransaction.groupBy({
        by: ["storeId"],
        where,
        _count: { _all: true },
        _sum: { amountSyp: true, customerPointsEarned: true },
        _max: { createdAt: true },
      }),
      this.prisma.pointsLedgerEntry.groupBy({
        by: ["entryType"],
        where,
        _count: { _all: true },
        _sum: { pointsDelta: true },
      }),
      this.prisma.cashRedemptionRequest.groupBy({
        by: ["status"],
        where,
        _count: { _all: true },
        _sum: { pointsRequested: true, cashValueSyp: true },
      }),
      this.prisma.productRedemption.groupBy({
        by: ["status"],
        where,
        _count: { _all: true },
        _sum: { pointsCostSnapshot: true },
      }),
      this.prisma.accountDeletionRequest.findMany({
        where: { userId: customerId },
        orderBy: { requestedAt: "desc" },
        select: {
          id: true,
          status: true,
          source: true,
          requestedAt: true,
          completedAt: true,
        },
      }),
      this.prisma.platformSettings.findUnique({
        where: { id: 1 },
        select: { pointValueSyp: true },
      }),
      this.latestActivity(customerId),
    ]);

    const stores = byStore.length
      ? await this.prisma.store.findMany({
          where: { id: { in: byStore.map((row) => row.storeId) } },
          select: { id: true, name: true },
        })
      : [];
    const storeName = new Map(stores.map((s) => [s.id, s.name]));

    const ledger = new Map(
      ledgerByType.map((row) => [
        row.entryType,
        {
          count: row._count._all,
          points: toNumber(row._sum.pointsDelta ?? 0n),
        },
      ]),
    );
    const sumOf = (type: PointsEntryType) => ledger.get(type)?.points ?? 0;
    const countOf = (type: PointsEntryType) => ledger.get(type)?.count ?? 0;
    // Spent points are stored as negative deltas; report them as positive
    // amounts (and a plain 0, never -0).
    const spentOf = (type: PointsEntryType) => 0 - sumOf(type) || 0;

    const balance = toNumber(customer.pointsBalance);
    const ledgerNet = [...ledger.values()].reduce((s, e) => s + e.points, 0);

    const cash = (status: CashRequestStatus) =>
      cashByStatus.find((row) => row.status === status);
    const product = (status: RedemptionStatus) =>
      productsByStatus.find((row) => row.status === status);

    return {
      customer: {
        id: customer.userId,
        name: customer.name,
        phone: customer.user.phone,
        contactPhone: customer.contactPhone,
        email: customer.user.email,
        authMethod: presentAuthMethod(customer.user.authMethod),
        isActive: customer.user.isActive,
        deletedAt: customer.user.deletedAt?.toISOString() ?? null,
        governorate: customer.governorate,
        governorateId: customer.governorateId,
        governorateName: customer.governorateRecord?.nameAr ?? null,
        cityId: customer.cityId,
        cityName: customer.cityRecord?.nameAr ?? null,
        createdAt: customer.createdAt.toISOString(),
      },
      balance: {
        points: balance,
        // What the balance is worth at today's point value, the same
        // calculation a cash request uses. Null when settings are missing.
        cashValueSyp: settings
          ? LoyaltyCalculator.cashValueFor(balance, settings.pointValueSyp)
          : null,
        pointValueSyp: settings ? Number(settings.pointValueSyp) : null,
        // Earned SYP not yet converted into a whole point.
        pointRemainderSyp: Number(customer.pointRemainderSyp),
      },
      lastActivity: latest,
      purchases: {
        count: purchases._count._all,
        totalAmountSyp: toNumber(purchases._sum.amountSyp ?? 0n),
        totalPointsEarned: toNumber(purchases._sum.customerPointsEarned ?? 0n),
        firstAt: firstPurchase?.createdAt.toISOString() ?? null,
        lastAt: purchases._max.createdAt?.toISOString() ?? null,
      },
      points: {
        earnedFromPurchases: sumOf(PointsEntryType.INVOICE_EARN),
        shareReward: sumOf(PointsEntryType.SHARE_REWARD),
        adminGranted: sumOf(PointsEntryType.ADMIN_GRANT),
        adminGrantCount: countOf(PointsEntryType.ADMIN_GRANT),
        adminDeducted: spentOf(PointsEntryType.ADMIN_DEDUCT),
        adminDeductCount: countOf(PointsEntryType.ADMIN_DEDUCT),
        redeemedCash: spentOf(PointsEntryType.CASH_SETTLE),
        redeemedProducts: spentOf(PointsEntryType.PRODUCT_REDEEM),
        pointValueChanges: sumOf(PointsEntryType.POINT_CONVERSION),
        ledgerEntries: [...ledger.values()].reduce((s, e) => s + e.count, 0),
        ledgerNet,
        // False when the ledger does not add up to the balance (for example
        // balances that predate the ledger); the page then says so.
        ledgerMatchesBalance: ledgerNet === balance,
      },
      stores: byStore
        .map((row) => ({
          storeId: row.storeId,
          storeName: storeName.get(row.storeId) ?? "",
          transactionCount: row._count._all,
          totalAmountSyp: toNumber(row._sum.amountSyp ?? 0n),
          pointsEarned: toNumber(row._sum.customerPointsEarned ?? 0n),
          lastPurchaseAt: row._max.createdAt?.toISOString() ?? null,
        }))
        .sort((a, b) => b.totalAmountSyp - a.totalAmountSyp),
      cashRequests: {
        pending: cash(CashRequestStatus.PENDING)?._count._all ?? 0,
        settled: cash(CashRequestStatus.SETTLED)?._count._all ?? 0,
        rejected: cash(CashRequestStatus.REJECTED)?._count._all ?? 0,
        settledCashSyp: toNumber(
          cash(CashRequestStatus.SETTLED)?._sum.cashValueSyp ?? 0n,
        ),
      },
      productRedemptions: {
        pending: product(RedemptionStatus.PENDING)?._count._all ?? 0,
        fulfilled: product(RedemptionStatus.FULFILLED)?._count._all ?? 0,
        rejected: product(RedemptionStatus.REJECTED)?._count._all ?? 0,
      },
      deletionRequests: deletionRequests.map((r) => ({
        id: r.id,
        status: r.status,
        source: r.source,
        requestedAt: r.requestedAt.toISOString(),
        completedAt: r.completedAt?.toISOString() ?? null,
      })),
    };
  }

  /** Purchases, newest first, one page at a time. */
  async transactions(
    customerId: string,
    query: HistoryQuery & { storeId?: string },
  ) {
    await this.assertCustomer(customerId);
    const take = pageSize(query.limit);
    const rows = await this.prisma.loyaltyTransaction.findMany({
      where: {
        customerId,
        ...(query.storeId ? { storeId: query.storeId } : {}),
        ...dateRange(query),
        ...after(query.cursor),
      },
      include: { store: { select: { name: true } } },
      orderBy: [{ createdAt: "desc" }, { id: "desc" }],
      take: take + 1,
    });
    const page = rows.slice(0, take);
    return {
      items: page.map((t) => ({
        id: t.id,
        storeId: t.storeId,
        storeName: t.store?.name ?? "",
        amountSyp: toNumber(t.amountSyp),
        customerPointsEarned: toNumber(t.customerPointsEarned),
        customerShareSyp: toNumber(t.customerShareSyp),
        pointValueSypSnapshot: Number(t.pointValueSypSnapshot),
        createdAt: t.createdAt.toISOString(),
      })),
      nextCursor: rows.length > take ? cursorOf(page[page.length - 1]) : null,
    };
  }

  /** Every points movement, newest first, one page at a time. */
  async pointsLedger(
    customerId: string,
    query: HistoryQuery & { type?: string },
  ) {
    await this.assertCustomer(customerId);
    const take = pageSize(query.limit);
    const types = parseTypes(query.type);
    const rows = await this.prisma.pointsLedgerEntry.findMany({
      where: {
        customerId,
        ...(types ? { entryType: { in: types } } : {}),
        ...dateRange(query),
        ...after(query.cursor),
      },
      include: {
        transaction: { select: { store: { select: { name: true } } } },
      },
      orderBy: [{ createdAt: "desc" }, { id: "desc" }],
      take: take + 1,
    });
    const page = rows.slice(0, take);
    return {
      items: page.map((e) => ({
        id: e.id,
        type: e.entryType,
        pointsDelta: toNumber(e.pointsDelta),
        balanceAfter: toNumber(e.balanceAfter),
        // Only an administrator's own note is shown; the other entries
        // carry fixed system text that the type already explains.
        note:
          e.entryType === PointsEntryType.ADMIN_GRANT ||
          e.entryType === PointsEntryType.ADMIN_DEDUCT
            ? e.note
            : null,
        transactionId: e.transactionId,
        referenceId: e.referenceId,
        storeName: e.transaction?.store?.name ?? null,
        createdAt: e.createdAt.toISOString(),
      })),
      nextCursor: rows.length > take ? cursorOf(page[page.length - 1]) : null,
    };
  }

  /**
   * The newest recorded action: a purchase, a points movement, a cash or
   * product request, or a sign-in / session renewal (refresh token issued).
   * Uses existing rows only; null when there is none.
   */
  private async latestActivity(customerId: string) {
    const [purchase, ledger, cash, product, session] = await Promise.all([
      this.prisma.loyaltyTransaction.findFirst({
        where: { customerId },
        orderBy: { createdAt: "desc" },
        select: { createdAt: true },
      }),
      this.prisma.pointsLedgerEntry.findFirst({
        where: { customerId },
        orderBy: { createdAt: "desc" },
        select: { createdAt: true },
      }),
      this.prisma.cashRedemptionRequest.findFirst({
        where: { customerId },
        orderBy: { createdAt: "desc" },
        select: { createdAt: true },
      }),
      this.prisma.productRedemption.findFirst({
        where: { customerId },
        orderBy: { createdAt: "desc" },
        select: { createdAt: true },
      }),
      this.prisma.refreshToken.findFirst({
        where: { userId: customerId },
        orderBy: { createdAt: "desc" },
        select: { createdAt: true },
      }),
    ]);
    const candidates = [
      { source: "purchase", at: purchase?.createdAt },
      { source: "points", at: ledger?.createdAt },
      { source: "cash_request", at: cash?.createdAt },
      { source: "product_request", at: product?.createdAt },
      { source: "session", at: session?.createdAt },
    ].filter((c): c is { source: string; at: Date } => c.at != null);
    if (!candidates.length) return null;
    const newest = candidates.reduce((a, b) => (b.at > a.at ? b : a));
    return { at: newest.at.toISOString(), source: newest.source };
  }

  private async assertCustomer(customerId: string) {
    const found = await this.prisma.customerProfile.findUnique({
      where: { userId: customerId },
      select: { userId: true },
    });
    if (!found) throw new NotFoundException("Customer was not found.");
  }
}

function pageSize(limit?: number) {
  const value = Math.trunc(limit ?? HISTORY_DEFAULT_LIMIT);
  return Math.min(Math.max(value || HISTORY_DEFAULT_LIMIT, 1), HISTORY_MAX_LIMIT);
}

/** `from` is inclusive, `to` exclusive. */
function dateRange(query: HistoryQuery) {
  const from = query.from ? new Date(query.from) : undefined;
  const to = query.to ? new Date(query.to) : undefined;
  if (from && to && from >= to) {
    throw new BadRequestException("from must be before to.");
  }
  if (!from && !to) return {};
  return {
    createdAt: {
      ...(from ? { gte: from } : {}),
      ...(to ? { lt: to } : {}),
    },
  };
}

/** Opaque keyset cursor: the last row's time and id. */
function cursorOf(row: { createdAt: Date; id: string }) {
  return Buffer.from(`${row.createdAt.toISOString()}|${row.id}`).toString(
    "base64url",
  );
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

type KeysetWhere = {
  AND?: {
    OR: ({ createdAt: { lt: Date } } | { createdAt: Date; id: { lt: string } })[];
  }[];
};

function after(cursor?: string): KeysetWhere {
  if (!cursor) return {};
  const [iso, id] = Buffer.from(cursor, "base64url").toString("utf8").split("|");
  const at = new Date(iso ?? "");
  if (!id || !UUID.test(id) || Number.isNaN(at.getTime())) {
    throw new BadRequestException("Invalid cursor.");
  }
  return {
    AND: [
      {
        OR: [{ createdAt: { lt: at } }, { createdAt: at, id: { lt: id } }],
      },
    ],
  };
}

function parseTypes(raw?: string): PointsEntryType[] | undefined {
  if (!raw) return undefined;
  const values = raw.split(",").map((v) => v.trim().toUpperCase());
  const known = new Set<string>(Object.values(PointsEntryType));
  if (!values.length || values.some((v) => !known.has(v))) {
    throw new BadRequestException("Unknown points entry type.");
  }
  return values as PointsEntryType[];
}
