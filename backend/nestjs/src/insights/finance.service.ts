import { BadRequestException, Injectable, NotFoundException } from "@nestjs/common";
import { FinancialAlertStatus, Prisma } from "@prisma/client";
import { LoyaltyCalculator } from "../loyalty/loyalty-calculator";
import { PrismaService } from "../prisma/prisma.service";
import { InsightSettingsService } from "./insight-settings.service";

/** Reports use Syria's local calendar (days, weeks and months). */
export const REPORT_TIME_ZONE = "Asia/Damascus";

export interface DateRange {
  from?: Date;
  to?: Date;
}

/** A purchase is "settled" when a SETTLED settlement of its store covers its time. */
const SETTLED_COVER = Prisma.sql`EXISTS (
  SELECT 1 FROM "MerchantSettlement" s
  WHERE s."storeId" = t."storeId" AND s."status" = 'SETTLED'
    AND t."createdAt" >= s."periodStart" AND t."createdAt" < s."periodEnd")`;

function rangeSql(range: DateRange) {
  return Prisma.sql`${range.from ? Prisma.sql`AND t."createdAt" >= ${range.from}` : Prisma.empty}
    ${range.to ? Prisma.sql`AND t."createdAt" < ${range.to}` : Prisma.empty}`;
}

const n = (v: bigint | number | null | undefined) => Number(v ?? 0);

export interface Totals {
  transactionCount: bigint;
  salesSyp: bigint | null;
  commissionSyp: bigint | null;
  customerRewardsSyp: bigint | null;
  platformIncomeSyp: bigint | null;
  pointsIssued: bigint | null;
  settledCommissionSyp: bigint | null;
  outstandingCommissionSyp: bigint | null;
}

function presentTotals(t: Totals) {
  return {
    transactionCount: n(t.transactionCount),
    salesSyp: n(t.salesSyp),
    commissionSyp: n(t.commissionSyp),
    customerRewardsSyp: n(t.customerRewardsSyp),
    platformIncomeSyp: n(t.platformIncomeSyp),
    pointsIssued: n(t.pointsIssued),
    settledCommissionSyp: n(t.settledCommissionSyp),
    outstandingCommissionSyp: n(t.outstandingCommissionSyp),
  };
}

const TOTALS_SQL = Prisma.sql`
  COUNT(t."id") AS "transactionCount",
  SUM(t."amountSyp") AS "salesSyp",
  SUM(t."commissionAmountSyp") AS "commissionSyp",
  SUM(t."customerShareSyp") AS "customerRewardsSyp",
  SUM(t."platformRevenueSyp") AS "platformIncomeSyp",
  SUM(t."customerPointsEarned") AS "pointsIssued",
  SUM(t."commissionAmountSyp") FILTER (WHERE ${SETTLED_COVER}) AS "settledCommissionSyp",
  SUM(t."commissionAmountSyp") FILTER (WHERE NOT ${SETTLED_COVER}) AS "outstandingCommissionSyp"`;

export interface ReconciliationIssue {
  kind: "BALANCE_MISMATCH" | "TRANSACTION_MISMATCH" | "LEDGER_MISMATCH" | "SETTLEMENT_MISMATCH" | "DOUBLE_SETTLED";
  customerId?: string;
  storeId?: string;
  transactionIds?: string[];
  settlementId?: string;
  details: Record<string, unknown>;
}

/**
 * Financial reports, reconciliation and review alerts. Every figure is a sum
 * of stored purchase columns (amount, commission, customer share, platform
 * revenue), never recalculated with today's commission or point value.
 * Reconciliation only CHECKS stored rows against the existing formula using
 * each row's own stored rate; alerts are for review and change nothing.
 */
@Injectable()
export class FinanceService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly settings: InsightSettingsService,
  ) {}

  async summary(range: DateRange) {
    const [row] = await this.prisma.$queryRaw<Totals[]>(Prisma.sql`
      SELECT ${TOTALS_SQL} FROM "LoyaltyTransaction" t WHERE TRUE ${rangeSql(range)}`);
    const settlements = await this.prisma.merchantSettlement.aggregate({
      where: {
        status: "SETTLED",
        settledAt: { ...(range.from ? { gte: range.from } : {}), ...(range.to ? { lt: range.to } : {}) },
      },
      _count: { _all: true },
      _sum: { commissionDueSyp: true, totalSalesSyp: true },
    });
    const [all] = await this.prisma.$queryRaw<{ outstanding: bigint | null }[]>(Prisma.sql`
      SELECT SUM(t."commissionAmountSyp") FILTER (WHERE NOT ${SETTLED_COVER}) AS "outstanding"
      FROM "LoyaltyTransaction" t`);
    return {
      from: range.from?.toISOString() ?? null,
      to: range.to?.toISOString() ?? null,
      ...presentTotals(row),
      settlementsCompletedInRange: {
        count: settlements._count._all,
        commissionSyp: n(settlements._sum.commissionDueSyp),
        salesSyp: n(settlements._sum.totalSalesSyp),
      },
      /** All-time receivable from stores (not limited to the range). */
      outstandingReceivableSyp: n(all.outstanding),
    };
  }

  async timeseries(granularity: "day" | "week", range: DateRange) {
    if (!range.from || !range.to) throw new BadRequestException("from and to are required.");
    const unit = granularity === "week" ? "week" : "day";
    const rows = await this.prisma.$queryRaw<(Totals & { bucket: Date })[]>(Prisma.sql`
      SELECT date_trunc(${unit}, (t."createdAt" AT TIME ZONE 'UTC') AT TIME ZONE ${REPORT_TIME_ZONE}) AS "bucket",
             ${TOTALS_SQL}
      FROM "LoyaltyTransaction" t WHERE TRUE ${rangeSql(range)}
      GROUP BY 1 ORDER BY 1`);
    const byKey = new Map(rows.map((r) => [localKey(r.bucket), presentTotals(r)]));
    const buckets: ({ date: string } & ReturnType<typeof presentTotals>)[] = [];
    for (const key of localBuckets(range.from, range.to, granularity)) {
      buckets.push({ date: key, ...(byKey.get(key) ?? presentTotals({} as Totals)) });
    }
    return { granularity, timeZone: REPORT_TIME_ZONE, items: buckets };
  }

  async stores(range: DateRange) {
    const rows = await this.prisma.$queryRaw<(Totals & { storeId: string; storeName: string; isActive: boolean })[]>(Prisma.sql`
      SELECT st."id" AS "storeId", st."name" AS "storeName", st."isActive", ${TOTALS_SQL}
      FROM "Store" st
      LEFT JOIN "LoyaltyTransaction" t ON t."storeId" = st."id" ${rangeSql(range)}
      GROUP BY st."id" ORDER BY SUM(t."amountSyp") DESC NULLS LAST, st."name"`);
    const outstanding = await this.prisma.$queryRaw<{ storeId: string; outstanding: bigint | null }[]>(Prisma.sql`
      SELECT t."storeId", SUM(t."commissionAmountSyp") AS "outstanding"
      FROM "LoyaltyTransaction" t WHERE NOT ${SETTLED_COVER} GROUP BY t."storeId"`);
    const due = new Map(outstanding.map((o) => [o.storeId, n(o.outstanding)]));
    return {
      items: rows.map((r, i) => ({
        rank: i + 1,
        storeId: r.storeId,
        storeName: r.storeName,
        isActive: r.isActive,
        ...presentTotals(r),
        outstandingReceivableSyp: due.get(r.storeId) ?? 0,
      })),
    };
  }

  async monthly(months: number, now = new Date()) {
    const count = Math.min(Math.max(Math.trunc(months) || 6, 1), 24);
    const keys = recentMonthKeys(now, count);
    const from = monthStartUtc(keys[0]);
    const rows = await this.prisma.$queryRaw<(Totals & { storeId: string; storeName: string; month: string })[]>(Prisma.sql`
      SELECT st."id" AS "storeId", st."name" AS "storeName",
             to_char(date_trunc('month', (t."createdAt" AT TIME ZONE 'UTC') AT TIME ZONE ${REPORT_TIME_ZONE}), 'YYYY-MM') AS "month",
             ${TOTALS_SQL}
      FROM "LoyaltyTransaction" t JOIN "Store" st ON st."id" = t."storeId"
      WHERE t."createdAt" >= ${from}
      GROUP BY st."id", 3`);
    const stores = new Map<string, { storeId: string; storeName: string; months: Record<string, ReturnType<typeof presentTotals>> }>();
    for (const r of rows) {
      const entry = stores.get(r.storeId) ?? { storeId: r.storeId, storeName: r.storeName, months: {} };
      entry.months[r.month] = presentTotals(r);
      stores.set(r.storeId, entry);
    }
    return {
      months: keys,
      timeZone: REPORT_TIME_ZONE,
      items: [...stores.values()].sort(
        (a, b) => n(b.months[keys[keys.length - 1]]?.salesSyp) - n(a.months[keys[keys.length - 1]]?.salesSyp),
      ),
    };
  }

  async settlements(status: "SETTLED" | "OPEN" | undefined, range: DateRange, page = 1, pageSize = 50) {
    const where: Prisma.MerchantSettlementWhereInput = {
      ...(status ? { status } : {}),
      ...(range.from || range.to
        ? { periodEnd: { ...(range.from ? { gte: range.from } : {}), ...(range.to ? { lt: range.to } : {}) } }
        : {}),
    };
    const [total, rows] = await Promise.all([
      this.prisma.merchantSettlement.count({ where }),
      this.prisma.merchantSettlement.findMany({
        where,
        include: { store: { select: { name: true } } },
        orderBy: { periodEnd: "desc" },
        skip: (Math.max(page, 1) - 1) * pageSize,
        take: pageSize,
      }),
    ]);
    const outstanding = await this.stores({});
    return {
      total,
      items: rows.map((s) => ({
        id: s.id,
        storeId: s.storeId,
        storeName: s.store.name,
        kind: s.kind,
        status: s.status,
        periodStart: s.periodStart.toISOString(),
        periodEnd: s.periodEnd.toISOString(),
        transactionCount: s.transactionCount,
        salesSyp: n(s.totalSalesSyp),
        commissionSyp: n(s.commissionDueSyp),
        settledAt: s.settledAt?.toISOString() ?? null,
      })),
      outstandingByStore: outstanding.items
        .filter((s) => s.outstandingReceivableSyp > 0)
        .map((s) => ({ storeId: s.storeId, storeName: s.storeName, outstandingReceivableSyp: s.outstandingReceivableSyp })),
    };
  }

  /** Purchases of a range, for exports. */
  async transactions(range: DateRange, limit = 50_000) {
    const rows = await this.prisma.loyaltyTransaction.findMany({
      where: { createdAt: { ...(range.from ? { gte: range.from } : {}), ...(range.to ? { lt: range.to } : {}) } },
      include: {
        store: { select: { name: true } },
        customer: { select: { name: true } },
        merchantAccount: { select: { displayLabel: true, user: { select: { email: true } } } },
      },
      orderBy: { createdAt: "asc" },
      take: limit,
    });
    return rows;
  }

  // ---- Reconciliation

  async reconciliation(limit = 200) {
    const issues: ReconciliationIssue[] = [];

    // (a) Customer balance vs the sum of their ledger.
    const balances = await this.prisma.$queryRaw<{ customerId: string; balance: bigint; ledger: bigint | null; entries: bigint }[]>(Prisma.sql`
      SELECT cp."userId" AS "customerId", cp."pointsBalance" AS "balance",
             SUM(l."pointsDelta") AS "ledger", COUNT(l."id") AS "entries"
      FROM "CustomerProfile" cp LEFT JOIN "PointsLedgerEntry" l ON l."customerId" = cp."userId"
      GROUP BY cp."userId"
      HAVING cp."pointsBalance" <> COALESCE(SUM(l."pointsDelta"), 0)`);
    for (const b of balances) {
      issues.push({
        kind: "BALANCE_MISMATCH",
        customerId: b.customerId,
        details: { balance: n(b.balance), ledgerSum: n(b.ledger), ledgerEntries: n(b.entries), difference: n(b.balance) - n(b.ledger) },
      });
    }

    // (b) Each purchase against the existing formula, with its OWN stored rate.
    let checked = 0;
    let cursor: string | undefined;
    for (;;) {
      const batch = await this.prisma.loyaltyTransaction.findMany({
        select: {
          id: true, storeId: true, customerId: true, amountSyp: true, commissionRateSnapshot: true,
          commissionAmountSyp: true, customerShareSyp: true, platformRevenueSyp: true,
          customerPointsEarned: true, pointValueSypSnapshot: true,
          pointsLedger: { select: { entryType: true, pointsDelta: true } },
        },
        orderBy: { id: "asc" },
        take: 2000,
        ...(cursor ? { cursor: { id: cursor }, skip: 1 } : {}),
      });
      if (!batch.length) break;
      cursor = batch[batch.length - 1].id;
      for (const t of batch) {
        checked++;
        const expected = expectedSplit(Number(t.amountSyp), Number(t.commissionRateSnapshot));
        const stored = {
          commissionSyp: n(t.commissionAmountSyp),
          customerShareSyp: n(t.customerShareSyp),
          platformRevenueSyp: n(t.platformRevenueSyp),
        };
        if (
          expected.commissionSyp !== stored.commissionSyp ||
          expected.customerShareSyp !== stored.customerShareSyp ||
          expected.platformRevenueSyp !== stored.platformRevenueSyp
        ) {
          issues.push({
            kind: "TRANSACTION_MISMATCH",
            storeId: t.storeId,
            customerId: t.customerId,
            transactionIds: [t.id],
            details: { amountSyp: n(t.amountSyp), rate: Number(t.commissionRateSnapshot), stored, expected },
          });
        }
        // Points can never exceed the customer share (plus a carried remainder
        // smaller than one point), and must match the purchase's ledger entry.
        const maxPoints = Math.floor((stored.customerShareSyp + Number(t.pointValueSypSnapshot)) / Number(t.pointValueSypSnapshot));
        const earn = t.pointsLedger.filter((l) => l.entryType === "INVOICE_EARN");
        const ledgerPoints = earn.reduce((s, l) => s + n(l.pointsDelta), 0);
        if (earn.length !== 1 || ledgerPoints !== n(t.customerPointsEarned) || n(t.customerPointsEarned) > maxPoints) {
          issues.push({
            kind: "LEDGER_MISMATCH",
            storeId: t.storeId,
            customerId: t.customerId,
            transactionIds: [t.id],
            details: { pointsEarned: n(t.customerPointsEarned), ledgerEntries: earn.length, ledgerPoints, maxPoints },
          });
        }
      }
    }

    // (c) Each settlement against the purchases it covers, and purchases
    // covered by more than one settled settlement. Coverage replays the
    // settlement rules in the order settlements were made, per store:
    //  - a CYCLE settlement covers purchases since the previous cycle
    //    settlement, except months already settled monthly before it;
    //  - a MONTHLY settlement covers its calendar month from the later of
    //    the month start and the previous cycle settlement.
    const COVERAGE = Prisma.sql`
      WITH s AS (
        SELECT m."id", m."storeId", m."kind", m."periodStart", m."periodEnd", m."settledAt",
               m."transactionCount", m."totalSalesSyp", m."commissionDueSyp",
               (SELECT MAX(c."settledAt") FROM "MerchantSettlement" c
                 WHERE c."storeId" = m."storeId" AND c."kind" = 'CYCLE' AND c."status" = 'SETTLED'
                   AND c."settledAt" < m."settledAt") AS "previousCycle"
        FROM "MerchantSettlement" m WHERE m."status" = 'SETTLED'
      ),
      cover AS (
        SELECT s."id" AS "settlementId", t."id" AS "transactionId", t."storeId", t."amountSyp", t."commissionAmountSyp"
        FROM s JOIN "LoyaltyTransaction" t ON t."storeId" = s."storeId"
        WHERE (s."kind" = 'MONTHLY'
                AND t."createdAt" >= GREATEST(s."periodStart", COALESCE(s."previousCycle", s."periodStart"))
                AND t."createdAt" < s."periodEnd")
           OR (s."kind" = 'CYCLE'
                AND t."createdAt" < s."periodEnd"
                AND (s."previousCycle" IS NULL OR t."createdAt" >= s."previousCycle")
                AND NOT EXISTS (
                  SELECT 1 FROM "MerchantSettlement" mm
                  WHERE mm."storeId" = s."storeId" AND mm."kind" = 'MONTHLY' AND mm."status" = 'SETTLED'
                    AND mm."settledAt" < s."settledAt"
                    AND t."createdAt" >= mm."periodStart" AND t."createdAt" < mm."periodEnd"))
      )`;
    const settlementRows = await this.prisma.$queryRaw<{ id: string; storeId: string; kind: string; count: number; sales: bigint; commission: bigint; realCount: bigint; realSales: bigint | null; realCommission: bigint | null }[]>(Prisma.sql`
      ${COVERAGE}
      SELECT s."id", s."storeId", s."kind"::text AS "kind", s."transactionCount" AS "count", s."totalSalesSyp" AS "sales",
             s."commissionDueSyp" AS "commission",
             COUNT(c."transactionId") AS "realCount", SUM(c."amountSyp") AS "realSales", SUM(c."commissionAmountSyp") AS "realCommission"
      FROM s LEFT JOIN cover c ON c."settlementId" = s."id"
      GROUP BY s."id", s."storeId", s."kind", s."transactionCount", s."totalSalesSyp", s."commissionDueSyp"`);
    for (const s of settlementRows) {
      if (n(s.count) !== n(s.realCount) || n(s.sales) !== n(s.realSales) || n(s.commission) !== n(s.realCommission)) {
        issues.push({
          kind: "SETTLEMENT_MISMATCH",
          storeId: s.storeId,
          settlementId: s.id,
          details: {
            settlementKind: s.kind,
            stored: { transactionCount: n(s.count), salesSyp: n(s.sales), commissionSyp: n(s.commission) },
            purchasesInPeriod: { transactionCount: n(s.realCount), salesSyp: n(s.realSales), commissionSyp: n(s.realCommission) },
          },
        });
      }
    }
    const doubled = await this.prisma.$queryRaw<{ id: string; storeId: string; covers: bigint }[]>(Prisma.sql`
      ${COVERAGE}
      SELECT c."transactionId" AS "id", c."storeId", COUNT(*) AS "covers"
      FROM cover c GROUP BY c."transactionId", c."storeId" HAVING COUNT(*) > 1`);
    if (doubled.length) {
      const byStore = new Map<string, string[]>();
      for (const d of doubled) byStore.set(d.storeId, [...(byStore.get(d.storeId) ?? []), d.id]);
      for (const [storeId, ids] of byStore) {
        issues.push({ kind: "DOUBLE_SETTLED", storeId, transactionIds: ids.slice(0, 50), details: { transactionCount: ids.length } });
      }
    }

    const count = (kind: ReconciliationIssue["kind"]) => issues.filter((i) => i.kind === kind).length;
    return {
      checkedAt: new Date().toISOString(),
      transactionsChecked: checked,
      customersWithBalanceMismatch: count("BALANCE_MISMATCH"),
      transactionFormulaMismatches: count("TRANSACTION_MISMATCH"),
      transactionLedgerMismatches: count("LEDGER_MISMATCH"),
      settlementMismatches: count("SETTLEMENT_MISMATCH"),
      doubleSettledStores: count("DOUBLE_SETTLED"),
      issues: issues.slice(0, limit),
      truncated: issues.length > limit,
      totalIssues: issues.length,
    };
  }

  // ---- Review alerts (never change data)

  /** Detects findings and records new ones; existing alerts keep their review status. */
  async scanAlerts(now = new Date(), lookbackDays = 30) {
    const t = await this.settings.get();
    const since = new Date(now.getTime() - lookbackDays * 86_400_000);
    const found: Prisma.FinancialAlertCreateManyInput[] = [];

    const duplicates = await this.prisma.$queryRaw<{ a: string; b: string; storeId: string; customerId: string; amount: bigint; minutes: number }[]>(Prisma.sql`
      SELECT x."id" AS "a", y."id" AS "b", x."storeId", x."customerId", x."amountSyp" AS "amount",
             EXTRACT(EPOCH FROM (y."createdAt" - x."createdAt")) / 60 AS "minutes"
      FROM "LoyaltyTransaction" x JOIN "LoyaltyTransaction" y
        ON y."customerId" = x."customerId" AND y."storeId" = x."storeId" AND y."amountSyp" = x."amountSyp"
       AND y."id" <> x."id" AND y."createdAt" >= x."createdAt"
       AND y."createdAt" <= x."createdAt" + make_interval(mins => ${t.duplicateWindowMinutes}::int)
       AND (y."createdAt" > x."createdAt" OR y."id" > x."id")
      WHERE x."createdAt" >= ${since}`);
    for (const d of duplicates) {
      found.push({
        kind: "DUPLICATE_PURCHASE",
        fingerprint: `dup:${d.a}:${d.b}`,
        severity: "warning",
        storeId: d.storeId,
        customerId: d.customerId,
        transactionIds: [d.a, d.b],
        details: { amountSyp: n(d.amount), minutesApart: Math.round(Number(d.minutes) * 10) / 10, windowMinutes: t.duplicateWindowMinutes },
      });
    }

    if (t.largePurchaseSyp !== null) {
      const large = await this.prisma.loyaltyTransaction.findMany({
        where: { createdAt: { gte: since }, amountSyp: { gte: BigInt(t.largePurchaseSyp) } },
        select: { id: true, storeId: true, customerId: true, amountSyp: true },
      });
      for (const l of large) {
        found.push({
          kind: "LARGE_PURCHASE",
          fingerprint: `large:${l.id}`,
          severity: "info",
          storeId: l.storeId,
          customerId: l.customerId,
          transactionIds: [l.id],
          details: { amountSyp: n(l.amountSyp), thresholdSyp: t.largePurchaseSyp },
        });
      }
    }

    const bursts = await this.prisma.$queryRaw<{ id: string; customerId: string; storeId: string; within: bigint }[]>(Prisma.sql`
      SELECT x."id", x."customerId", x."storeId", COUNT(y."id") AS "within"
      FROM "LoyaltyTransaction" x JOIN "LoyaltyTransaction" y
        ON y."customerId" = x."customerId" AND y."createdAt" >= x."createdAt"
       AND y."createdAt" < x."createdAt" + make_interval(mins => ${t.burstWindowMinutes}::int)
      WHERE x."createdAt" >= ${since}
      GROUP BY x."id" HAVING COUNT(y."id") >= ${t.burstCount}::int`);
    // One alert per customer per burst start that is not inside an earlier burst.
    const seenCustomers = new Map<string, number>();
    for (const b of bursts) {
      const prior = seenCustomers.get(b.customerId) ?? 0;
      seenCustomers.set(b.customerId, prior + 1);
      if (prior > 0) continue;
      found.push({
        kind: "PURCHASE_BURST",
        fingerprint: `burst:${b.id}`,
        severity: "warning",
        storeId: b.storeId,
        customerId: b.customerId,
        transactionIds: [b.id],
        details: { purchasesInWindow: n(b.within), windowMinutes: t.burstWindowMinutes, threshold: t.burstCount },
      });
    }

    const recon = await this.reconciliation(1000);
    for (const issue of recon.issues) {
      const key = issue.settlementId ?? issue.transactionIds?.[0] ?? issue.customerId ?? issue.storeId;
      found.push({
        kind: issue.kind,
        fingerprint: `${issue.kind.toLowerCase()}:${key}:${JSON.stringify(issue.details)}`.slice(0, 500),
        severity: issue.kind === "BALANCE_MISMATCH" ? "info" : "high",
        storeId: issue.storeId ?? null,
        customerId: issue.customerId ?? null,
        transactionIds: issue.transactionIds ?? [],
        details: issue.details as Prisma.InputJsonValue,
      });
    }

    const created = found.length
      ? (await this.prisma.financialAlert.createMany({ data: found, skipDuplicates: true })).count
      : 0;
    return { scannedAt: now.toISOString(), findings: found.length, newAlerts: created };
  }

  async alerts(query: { status?: FinancialAlertStatus; kind?: string; page?: number; pageSize?: number }) {
    const where: Prisma.FinancialAlertWhereInput = {
      ...(query.status ? { status: query.status } : {}),
      ...(query.kind ? { kind: query.kind } : {}),
    };
    const pageSize = Math.min(Math.max(query.pageSize ?? 25, 1), 100);
    const page = Math.max(query.page ?? 1, 1);
    const [total, rows, open] = await Promise.all([
      this.prisma.financialAlert.count({ where }),
      this.prisma.financialAlert.findMany({ where, orderBy: { detectedAt: "desc" }, skip: (page - 1) * pageSize, take: pageSize }),
      this.prisma.financialAlert.groupBy({ by: ["kind"], where: { status: "OPEN" }, _count: { _all: true } }),
    ]);
    const names = await this.names(rows.flatMap((r) => [r.storeId, r.customerId]).filter((x): x is string => !!x));
    return {
      total,
      page,
      pageSize,
      openByKind: Object.fromEntries(open.map((o) => [o.kind, o._count._all])),
      items: rows.map((r) => ({
        id: r.id,
        kind: r.kind,
        severity: r.severity,
        status: r.status,
        storeId: r.storeId,
        storeName: r.storeId ? (names.get(r.storeId) ?? null) : null,
        customerId: r.customerId,
        customerName: r.customerId ? (names.get(r.customerId) ?? null) : null,
        transactionIds: r.transactionIds,
        details: r.details,
        detectedAt: r.detectedAt.toISOString(),
        reviewedAt: r.reviewedAt?.toISOString() ?? null,
        reviewNote: r.reviewNote,
      })),
    };
  }

  async reviewAlert(adminUserId: string, id: string, status: "DISMISSED" | "CONFIRMED" | "OPEN", note?: string) {
    const existing = await this.prisma.financialAlert.findUnique({ where: { id } });
    if (!existing) throw new NotFoundException("Alert was not found.");
    const updated = await this.prisma.financialAlert.update({
      where: { id },
      data: {
        status,
        reviewNote: note?.trim() || null,
        reviewedByUserId: status === "OPEN" ? null : adminUserId,
        reviewedAt: status === "OPEN" ? null : new Date(),
      },
    });
    return { before: existing.status, after: updated.status, id };
  }

  private async names(ids: string[]) {
    const unique = [...new Set(ids)];
    const [stores, customers] = await Promise.all([
      this.prisma.store.findMany({ where: { id: { in: unique } }, select: { id: true, name: true } }),
      this.prisma.customerProfile.findMany({ where: { userId: { in: unique } }, select: { userId: true, name: true } }),
    ]);
    return new Map<string, string>([
      ...stores.map((s): [string, string] => [s.id, s.name]),
      ...customers.map((c): [string, string] => [c.userId, c.name]),
    ]);
  }
}

/** The stored split as the existing calculator produces it. */
export function expectedSplit(amountSyp: number, rate: number) {
  try {
    const r = LoyaltyCalculator.calculate({ invoiceAmountSyp: amountSyp, commissionRate: rate, pointValueSyp: 1 });
    return { commissionSyp: r.commissionAmountSyp, customerShareSyp: r.customerShareSyp, platformRevenueSyp: r.platformRevenueSyp };
  } catch {
    // A stored row the calculator would refuse (e.g. a non-positive amount).
    return { commissionSyp: Number.NaN, customerShareSyp: Number.NaN, platformRevenueSyp: Number.NaN };
  }
}

/** "YYYY-MM-DD" of a local (Damascus) timestamp returned by date_trunc. */
function localKey(local: Date): string {
  return local.toISOString().slice(0, 10);
}

/** Local day/week keys between two instants (inclusive start, exclusive end). */
export function localBuckets(from: Date, to: Date, granularity: "day" | "week"): string[] {
  const fmt = new Intl.DateTimeFormat("en-CA", { timeZone: REPORT_TIME_ZONE, year: "numeric", month: "2-digit", day: "2-digit" });
  const startKey = fmt.format(from);
  const endKey = fmt.format(new Date(to.getTime() - 1));
  const cursor = new Date(`${startKey}T00:00:00Z`);
  const end = new Date(`${endKey}T00:00:00Z`);
  if (granularity === "week") {
    // ISO weeks start on Monday, like PostgreSQL date_trunc('week').
    const dow = (cursor.getUTCDay() + 6) % 7;
    cursor.setUTCDate(cursor.getUTCDate() - dow);
  }
  const keys: string[] = [];
  for (let i = 0; cursor <= end && i < 800; i++) {
    keys.push(cursor.toISOString().slice(0, 10));
    cursor.setUTCDate(cursor.getUTCDate() + (granularity === "week" ? 7 : 1));
  }
  return keys;
}

export function recentMonthKeys(now: Date, count: number): string[] {
  const fmt = new Intl.DateTimeFormat("en-CA", { timeZone: REPORT_TIME_ZONE, year: "numeric", month: "2-digit" });
  const [y, m] = fmt.format(now).split("-").map(Number);
  const keys: string[] = [];
  for (let i = count - 1; i >= 0; i--) {
    const d = new Date(Date.UTC(y, m - 1 - i, 1));
    keys.push(d.toISOString().slice(0, 7));
  }
  return keys;
}

/** Start of a local (Damascus) month as a UTC instant (Syria is UTC+3, no DST since 2022). */
function monthStartUtc(key: string): Date {
  const [y, m] = key.split("-").map(Number);
  return new Date(Date.UTC(y, m - 1, 1) - 3 * 3_600_000);
}
