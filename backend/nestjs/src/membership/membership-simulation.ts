import { computeMetrics, evaluationWindow, levelFor, PurchaseRecord } from "./membership-evaluator";
import { LEVEL_KEYS, LevelKey, MembershipRules } from "./membership-rules";

/// Pure, anonymized what-if comparison of two rule sets over the same
/// purchases. Output contains counts only (no customer ids).

export type LevelBucket = LevelKey | "NONE";

export interface CustomerPurchases {
  customerId: string;
  purchases: readonly PurchaseRecord[];
  /// The customer's stored membership start, if any.
  membershipStartAt?: Date | null;
}

export interface SimulationSummary {
  evaluatedAt: string;
  /// "LIVE_RULES": "before" uses the active rules; "PROGRAM_DISABLED": the
  /// program is not live, so every customer currently has no level.
  beforeBasis: "LIVE_RULES" | "PROGRAM_DISABLED";
  totalCustomers: number;
  /// Customers with no purchase in either window (no level before and after).
  customersWithoutPurchases: number;
  gaining: number;
  losing: number;
  retaining: number;
  /// Customers below SILVER before / after.
  withoutLevelBefore: number;
  withoutLevelAfter: number;
  distributionBefore: Record<LevelBucket, number>;
  distributionAfter: Record<LevelBucket, number>;
  /// "FROM->TO" -> count, only for changes.
  transitions: Record<string, number>;
  /// Eligible invoices / invoices at or below the threshold, after the change.
  eligibleInvoicesAfter: number;
  ignoredSmallInvoicesAfter: number;
}

function emptyDistribution(): Record<LevelBucket, number> {
  return { NONE: 0, SILVER: 0, GOLD: 0, PLATINUM: 0, DIAMOND: 0 };
}

const RANK: Record<LevelBucket, number> = { NONE: 0, SILVER: 1, GOLD: 2, PLATINUM: 3, DIAMOND: 4 };

export function simulateRules(input: {
  customers: readonly CustomerPurchases[];
  /// Customers in the program population (e.g. all customer profiles); the
  /// ones without purchases count as NONE on both sides.
  totalCustomers: number;
  before: MembershipRules | null;
  after: MembershipRules;
  now: Date;
}): SimulationSummary {
  const { customers, before, after, now } = input;
  const distributionBefore = emptyDistribution();
  const distributionAfter = emptyDistribution();
  const transitions: Record<string, number> = {};
  let gaining = 0;
  let losing = 0;
  let retaining = 0;
  let eligibleInvoicesAfter = 0;
  let ignoredSmallInvoicesAfter = 0;

  for (const customer of customers) {
    const metricsUnder = (rules: MembershipRules) =>
      computeMetrics(customer.purchases, rules, evaluationWindow(rules, now, customer.membershipStartAt));
    const from: LevelBucket = before ? levelFor(metricsUnder(before), before)?.key ?? "NONE" : "NONE";
    const afterMetrics = metricsUnder(after);
    eligibleInvoicesAfter += afterMetrics.purchaseCount;
    ignoredSmallInvoicesAfter += afterMetrics.ignoredSmallInvoices;
    const to: LevelBucket = levelFor(afterMetrics, after)?.key ?? "NONE";
    distributionBefore[from]++;
    distributionAfter[to]++;
    if (RANK[to] > RANK[from]) gaining++;
    else if (RANK[to] < RANK[from]) losing++;
    else if (to !== "NONE") retaining++;
    if (from !== to) transitions[`${from}->${to}`] = (transitions[`${from}->${to}`] ?? 0) + 1;
  }

  const customersWithoutPurchases = Math.max(0, input.totalCustomers - customers.length);
  distributionBefore.NONE += customersWithoutPurchases;
  distributionAfter.NONE += customersWithoutPurchases;

  return {
    evaluatedAt: now.toISOString(),
    beforeBasis: before ? "LIVE_RULES" : "PROGRAM_DISABLED",
    totalCustomers: Math.max(input.totalCustomers, customers.length),
    customersWithoutPurchases,
    gaining,
    losing,
    retaining,
    withoutLevelBefore: distributionBefore.NONE,
    withoutLevelAfter: distributionAfter.NONE,
    distributionBefore,
    distributionAfter,
    transitions,
    eligibleInvoicesAfter,
    ignoredSmallInvoicesAfter,
  };
}

/// Groups flat purchase rows by customer.
export function groupByCustomer(
  rows: readonly { customerId: string; amountSyp: bigint; createdAt: Date }[],
): CustomerPurchases[] {
  const map = new Map<string, PurchaseRecord[]>();
  for (const row of rows) {
    const list = map.get(row.customerId) ?? [];
    list.push({ amountSyp: row.amountSyp, createdAt: row.createdAt });
    map.set(row.customerId, list);
  }
  return [...map.entries()].map(([customerId, purchases]) => ({ customerId, purchases }));
}

export const LEVEL_BUCKETS: readonly LevelBucket[] = ["NONE", ...LEVEL_KEYS];
