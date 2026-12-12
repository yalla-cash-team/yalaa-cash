import { businessDateOf } from "../offers/offer-dates";
import { isEligibleAmount } from "./membership-evaluator";

/// Informational fraud monitoring. Pure: produces flags for admin review only.
/// Flags NEVER exclude invoices, change points, purchase counts, values or
/// levels; nothing reads them during evaluation.
///
/// The thresholds below are initial MONITORING heuristics (not business
/// rules): they only decide when an admin is asked to take a look.

export const FRAUD_HEURISTICS = {
  /// >= splitMinInvoices invoices by one customer at one store within
  /// splitWindowMinutes: possibly one purchase split into several invoices.
  splitMinInvoices: 3,
  splitWindowMinutes: 10,
  /// >= sameStoreDailyMin invoices by one customer at one store on one day.
  sameStoreDailyMin: 8,
  /// >= justAboveMinInvoices eligible invoices just above the threshold
  /// (<= threshold + max(justAboveMinMarginSyp, justAboveMarginPercent%)),
  /// making up >= justAboveMinShare of the customer's eligible invoices.
  justAboveMinInvoices: 5,
  justAboveMinMarginSyp: 10n,
  justAboveMarginPercent: 10n,
  justAboveMinShare: 0.8,
  /// One customer making >= concentrationMinShare of a merchant's eligible
  /// invoices, when the merchant has >= concentrationMinInvoices of them.
  concentrationMinInvoices: 10,
  concentrationMinShare: 0.5,
} as const;

export type FraudRuleKey =
  | "SPLIT_PATTERN"
  | "HIGH_FREQUENCY_SAME_STORE"
  | "JUST_ABOVE_THRESHOLD"
  | "MERCHANT_CUSTOMER_CONCENTRATION";

export interface ScanTransaction {
  id: string;
  customerId: string;
  storeId: string;
  merchantAccountId: string;
  amountSyp: bigint;
  createdAt: Date;
}

export interface FraudFlagCandidate {
  ruleKey: FraudRuleKey;
  dedupeKey: string;
  customerId: string | null;
  storeId: string | null;
  merchantAccountId: string | null;
  details: Record<string, unknown>;
}

function groupBy<T>(items: readonly T[], key: (item: T) => string): Map<string, T[]> {
  const map = new Map<string, T[]>();
  for (const item of items) {
    const k = key(item);
    const list = map.get(k);
    if (list) list.push(item);
    else map.set(k, [item]);
  }
  return map;
}

export function detectFraudFlags(
  transactions: readonly ScanTransaction[],
  eligibleAmountAboveSyp: bigint,
  h: typeof FRAUD_HEURISTICS = FRAUD_HEURISTICS,
): FraudFlagCandidate[] {
  const flags: FraudFlagCandidate[] = [];
  const sorted = [...transactions].sort((a, b) => a.createdAt.getTime() - b.createdAt.getTime());

  // Same customer + same store.
  for (const list of groupBy(sorted, (t) => `${t.customerId}|${t.storeId}`).values()) {
    const { customerId, storeId, merchantAccountId } = list[0];

    // SPLIT_PATTERN: one flag per customer/store/day for the largest burst.
    const windowMs = h.splitWindowMinutes * 60_000;
    const bursts = new Map<string, ScanTransaction[]>();
    let start = 0;
    for (let end = 0; end < list.length; end++) {
      while (list[end].createdAt.getTime() - list[start].createdAt.getTime() > windowMs) start++;
      const size = end - start + 1;
      if (size >= h.splitMinInvoices) {
        const day = businessDateOf(list[start].createdAt);
        if ((bursts.get(day)?.length ?? 0) < size) bursts.set(day, list.slice(start, end + 1));
      }
    }
    for (const [day, burst] of bursts) {
      flags.push({
        ruleKey: "SPLIT_PATTERN",
        dedupeKey: `SPLIT_PATTERN:${customerId}:${storeId}:${day}`,
        customerId,
        storeId,
        merchantAccountId,
        details: {
          date: day,
          invoiceCount: burst.length,
          windowMinutes: h.splitWindowMinutes,
          amountsSyp: burst.map((t) => t.amountSyp.toString()),
          transactionIds: burst.map((t) => t.id),
        },
      });
    }

    // HIGH_FREQUENCY_SAME_STORE.
    for (const [day, dayList] of groupBy(list, (t) => businessDateOf(t.createdAt))) {
      if (dayList.length >= h.sameStoreDailyMin) {
        flags.push({
          ruleKey: "HIGH_FREQUENCY_SAME_STORE",
          dedupeKey: `HIGH_FREQUENCY_SAME_STORE:${customerId}:${storeId}:${day}`,
          customerId,
          storeId,
          merchantAccountId,
          details: { date: day, invoiceCount: dayList.length },
        });
      }
    }
  }

  // JUST_ABOVE_THRESHOLD (per customer, over the whole scan).
  const pct = (eligibleAmountAboveSyp * h.justAboveMarginPercent) / 100n;
  const margin = pct > h.justAboveMinMarginSyp ? pct : h.justAboveMinMarginSyp;
  const ceiling = eligibleAmountAboveSyp + margin;
  const eligible = sorted.filter((t) => isEligibleAmount(t.amountSyp, eligibleAmountAboveSyp));
  for (const [customerId, list] of groupBy(eligible, (t) => t.customerId)) {
    const near = list.filter((t) => t.amountSyp <= ceiling);
    if (near.length >= h.justAboveMinInvoices && near.length / list.length >= h.justAboveMinShare) {
      const first = businessDateOf(list[0].createdAt);
      const last = businessDateOf(list[list.length - 1].createdAt);
      flags.push({
        ruleKey: "JUST_ABOVE_THRESHOLD",
        dedupeKey: `JUST_ABOVE_THRESHOLD:${customerId}:${last}`,
        customerId,
        storeId: null,
        merchantAccountId: null,
        details: {
          from: first,
          to: last,
          nearThresholdInvoices: near.length,
          eligibleInvoices: list.length,
          thresholdSyp: eligibleAmountAboveSyp.toString(),
          ceilingSyp: ceiling.toString(),
        },
      });
    }
  }

  // MERCHANT_CUSTOMER_CONCENTRATION.
  for (const [merchantAccountId, list] of groupBy(eligible, (t) => t.merchantAccountId)) {
    if (list.length < h.concentrationMinInvoices) continue;
    for (const [customerId, own] of groupBy(list, (t) => t.customerId)) {
      const share = own.length / list.length;
      if (share >= h.concentrationMinShare) {
        const last = businessDateOf(list[list.length - 1].createdAt);
        flags.push({
          ruleKey: "MERCHANT_CUSTOMER_CONCENTRATION",
          dedupeKey: `MERCHANT_CUSTOMER_CONCENTRATION:${merchantAccountId}:${customerId}:${last}`,
          customerId,
          storeId: own[0].storeId,
          merchantAccountId,
          details: {
            to: last,
            merchantEligibleInvoices: list.length,
            customerInvoices: own.length,
            sharePercent: Math.round(share * 100),
          },
        });
      }
    }
  }

  return flags;
}
