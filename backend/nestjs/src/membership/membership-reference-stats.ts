import { isEligibleAmount } from "./membership-evaluator";
import { MembershipRules } from "./membership-rules";
import { groupByCustomer, simulateRules, SimulationSummary } from "./membership-simulation";

/// Anonymized statistics to help the business choose B (referenceValueSyp).
/// Pure; output is aggregates only: no ids, no minimum/maximum (extremes can
/// identify a customer), and nothing at all below a minimum cohort size.
/// This RECOMMENDS a value; B only changes through draft -> simulate ->
/// explicit approval -> activate.

export const STATS_MIN_CUSTOMERS = 10;
export const STATS_MIN_INVOICES = 30;

export interface StatsPurchase {
  customerId: string;
  amountSyp: bigint;
  createdAt: Date;
}

function percentile(sorted: readonly bigint[], p: number): bigint {
  // Nearest-rank method.
  const rank = Math.max(1, Math.ceil((p / 100) * sorted.length));
  return sorted[Math.min(rank, sorted.length) - 1];
}

function sortBig(values: bigint[]): bigint[] {
  return values.sort((a, b) => (a < b ? -1 : a > b ? 1 : 0));
}

function mean(values: readonly bigint[]): bigint {
  if (values.length === 0) return 0n;
  return values.reduce((s, v) => s + v, 0n) / BigInt(values.length);
}

/// Mean after dropping the lowest and highest 10% (robust to outliers).
function trimmedMean(sorted: readonly bigint[]): bigint {
  const cut = Math.floor(sorted.length * 0.1);
  return mean(sorted.slice(cut, sorted.length - cut));
}

/// Rounds to a "nice" SYP amount so B is easy to communicate.
export function roundReferenceValue(value: bigint): bigint {
  const step = value <= 1_000n ? 50n : value <= 10_000n ? 500n : value <= 100_000n ? 1_000n : 5_000n;
  const rounded = ((value + step / 2n) / step) * step;
  return rounded < step ? step : rounded;
}

export interface ReferenceValueStats {
  windowDays: number;
  eligibleAmountAboveSyp: string;
  insufficientData: boolean;
  customerCount: number;
  eligibleInvoiceCount: number;
  ignoredSmallInvoiceCount: number;
  invoiceAmountSyp?: Record<"p10" | "p25" | "median" | "p75" | "p90" | "mean" | "trimmedMean10", string>;
  perCustomerValueSyp?: Record<"p25" | "median" | "p75" | "p90", string>;
  perCustomerInvoices?: Record<"median" | "p75" | "p90", number>;
  recommendation?: {
    method: string;
    rawMedianSyp: string;
    recommendedReferenceValueSyp: string;
    candidates: { label: string; referenceValueSyp: string; distribution: SimulationSummary["distributionAfter"] }[];
  };
}

export function referenceValueStats(input: {
  purchases: readonly StatsPurchase[];
  rules: MembershipRules;
  now: Date;
}): ReferenceValueStats {
  const { rules, now } = input;
  const eligible = input.purchases.filter((p) => isEligibleAmount(p.amountSyp, rules.eligibleAmountAboveSyp));
  const customers = groupByCustomer(eligible);
  const base: ReferenceValueStats = {
    windowDays: rules.windowDays,
    eligibleAmountAboveSyp: rules.eligibleAmountAboveSyp.toString(),
    insufficientData: customers.length < STATS_MIN_CUSTOMERS || eligible.length < STATS_MIN_INVOICES,
    customerCount: customers.length,
    eligibleInvoiceCount: eligible.length,
    ignoredSmallInvoiceCount: input.purchases.length - eligible.length,
  };
  if (base.insufficientData) return base;

  const amounts = sortBig(eligible.map((p) => p.amountSyp));
  const perCustomerValue = sortBig(customers.map((c) => c.purchases.reduce((s, p) => s + p.amountSyp, 0n)));
  const perCustomerCount = sortBig(customers.map((c) => BigInt(c.purchases.length)));
  const median = percentile(amounts, 50);
  const recommended = roundReferenceValue(median);

  // Coverage of a few candidate B values with the current level targets, over
  // the same 90 days (program start ignored: this is a what-if).
  const candidates = [
    { label: "p25 invoice amount", value: roundReferenceValue(percentile(amounts, 25)) },
    { label: "median invoice amount (recommended)", value: recommended },
    { label: "p75 invoice amount", value: roundReferenceValue(percentile(amounts, 75)) },
  ].map(({ label, value }) => ({
    label,
    referenceValueSyp: value.toString(),
    distribution: simulateRules({
      customers,
      totalCustomers: customers.length,
      before: null,
      after: { ...rules, referenceValueSyp: value },
      now,
    }).distributionAfter,
  }));

  return {
    ...base,
    invoiceAmountSyp: {
      p10: percentile(amounts, 10).toString(),
      p25: percentile(amounts, 25).toString(),
      median: median.toString(),
      p75: percentile(amounts, 75).toString(),
      p90: percentile(amounts, 90).toString(),
      mean: mean(amounts).toString(),
      trimmedMean10: trimmedMean(amounts).toString(),
    },
    perCustomerValueSyp: {
      p25: percentile(perCustomerValue, 25).toString(),
      median: percentile(perCustomerValue, 50).toString(),
      p75: percentile(perCustomerValue, 75).toString(),
      p90: percentile(perCustomerValue, 90).toString(),
    },
    perCustomerInvoices: {
      median: Number(percentile(perCustomerCount, 50)),
      p75: Number(percentile(perCustomerCount, 75)),
      p90: Number(percentile(perCustomerCount, 90)),
    },
    recommendation: {
      method:
        "B = median eligible invoice amount over the last 90 days, rounded to a round SYP step " +
        "(50 up to 1,000; 500 up to 10,000; 1,000 up to 100,000; 5,000 above). With the approved targets " +
        "(4/8/15/25 purchases for 2B/5B/10B/20B) a customer whose purchases are typical meets the value " +
        "requirement when reaching the purchase count, while consistently minimal invoices do not. " +
        "The median resists outliers better than the mean. Compare the candidate distributions before approving.",
      rawMedianSyp: median.toString(),
      recommendedReferenceValueSyp: recommended.toString(),
      candidates,
    },
  };
}
