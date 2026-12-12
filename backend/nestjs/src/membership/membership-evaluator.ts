import {
  businessDateOf,
  CalendarDate,
  formatCalendarDate,
  parseCalendarDate,
  startOfBusinessDay,
} from "../offers/offer-dates";
import {
  activityBlockCount,
  LevelKey,
  LevelRule,
  MembershipRules,
  requiredValueSyp,
} from "./membership-rules";

/// Pure membership evaluation. Reads purchases only; no I/O, no clock of its
/// own (callers pass `now`), so every result is reproducible.
///
/// Evaluation order for one customer's invoices:
///  1. inside the evaluation window (the last `windowDays` Asia/Damascus
///     calendar days, today included) and on/after the customer's membership start;
///  2. eligible only when amountSyp > eligibleAmountAboveSyp (STRICT);
///     amounts <= the threshold are counted in `ignoredSmallInvoices` only;
///  3. metrics from eligible purchases: count, full value, active weeks.
/// There are no caps, no time gaps and no exclusions: every eligible invoice
/// counts.
///
/// Each invoice is one purchase event. Invoices are never grouped: the data
/// model has no verified purchase/session identifier (see docs).

export interface PurchaseRecord {
  amountSyp: bigint;
  createdAt: Date;
}

const DAY_MS = 24 * 60 * 60 * 1000;

/// The single place the eligibility comparison exists: STRICTLY greater.
export function isEligibleAmount(amountSyp: bigint, eligibleAmountAboveSyp: bigint): boolean {
  return amountSyp > eligibleAmountAboveSyp;
}

function dayNumber(date: CalendarDate): number {
  return Math.round(Date.UTC(date.year, date.month - 1, date.day) / DAY_MS);
}

function calendarOf(dayNum: number): CalendarDate {
  const d = new Date(dayNum * DAY_MS);
  return { year: d.getUTCFullYear(), month: d.getUTCMonth() + 1, day: d.getUTCDate() };
}

function businessDayNumber(instant: Date): number {
  return dayNumber(parseCalendarDate(businessDateOf(instant))!);
}

export interface EvaluationWindow {
  /// First and last Damascus calendar days of the window (YYYY-MM-DD).
  startDate: string;
  endDate: string;
  windowDays: number;
  /// First instant of startDate in Damascus.
  windowStartAt: Date;
  /// max(windowStartAt, the customer's membership start): purchases before
  /// this never count.
  effectiveStartAt: Date;
  /// The evaluation instant (purchases after it are ignored).
  evaluatedAt: Date;
  activityBlockCount: number;
}

export function evaluationWindow(
  rules: MembershipRules,
  now: Date,
  membershipStartAt: Date | null = null,
): EvaluationWindow {
  const today = businessDayNumber(now);
  const first = today - (rules.windowDays - 1);
  const windowStartAt = startOfBusinessDay(calendarOf(first));
  const effectiveStartAt =
    membershipStartAt && membershipStartAt > windowStartAt ? membershipStartAt : windowStartAt;
  return {
    startDate: formatCalendarDate(calendarOf(first)),
    endDate: formatCalendarDate(calendarOf(today)),
    windowDays: rules.windowDays,
    windowStartAt,
    effectiveStartAt,
    evaluatedAt: now,
    activityBlockCount: activityBlockCount(rules),
  };
}

export interface MembershipMetrics {
  /// Eligible purchases (amount > threshold) in the window.
  purchaseCount: number;
  /// Sum of the FULL amounts of the eligible purchases.
  purchaseValueSyp: bigint;
  /// Activity blocks (anchored to today) with at least one eligible purchase.
  activeWeeks: number;
  /// The customer's own invoices in the window with amount <= threshold.
  ignoredSmallInvoices: number;
  /// Damascus date of the oldest eligible purchase in the window.
  oldestEligibleDate: string | null;
}

export function computeMetrics(
  purchases: readonly PurchaseRecord[],
  rules: MembershipRules,
  window: EvaluationWindow,
): MembershipMetrics {
  const today = businessDayNumber(window.evaluatedAt);
  const blocks = new Set<number>();
  let purchaseCount = 0;
  let purchaseValueSyp = 0n;
  let ignoredSmallInvoices = 0;
  let oldestDay: number | null = null;

  for (const purchase of purchases) {
    if (purchase.createdAt < window.effectiveStartAt || purchase.createdAt > window.evaluatedAt) continue;
    if (!isEligibleAmount(purchase.amountSyp, rules.eligibleAmountAboveSyp)) {
      ignoredSmallInvoices++;
      continue;
    }
    purchaseCount++;
    purchaseValueSyp += purchase.amountSyp;
    const day = businessDayNumber(purchase.createdAt);
    blocks.add(Math.floor((today - day) / rules.activityBlockDays));
    if (oldestDay === null || day < oldestDay) oldestDay = day;
  }

  return {
    purchaseCount,
    purchaseValueSyp,
    activeWeeks: blocks.size,
    ignoredSmallInvoices,
    oldestEligibleDate: oldestDay === null ? null : formatCalendarDate(calendarOf(oldestDay)),
  };
}

export function meetsLevel(metrics: MembershipMetrics, level: LevelRule, referenceValueSyp: bigint): boolean {
  return (
    metrics.purchaseCount >= level.minPurchaseCount &&
    metrics.activeWeeks >= level.minActiveWeeks &&
    metrics.purchaseValueSyp >= requiredValueSyp(level, referenceValueSyp)
  );
}

/// The highest level whose three requirements are all met; null below SILVER.
export function levelFor(metrics: MembershipMetrics, rules: MembershipRules): LevelRule | null {
  if (rules.referenceValueSyp === null) return null;
  let best: LevelRule | null = null;
  for (const level of [...rules.levels].sort((a, b) => a.rank - b.rank)) {
    if (meetsLevel(metrics, level, rules.referenceValueSyp)) best = level;
  }
  return best;
}

export interface MeasureProgress {
  required: number;
  current: number;
  remaining: number;
  /// 0..100, rounded down.
  percent: number;
}

export interface LevelProgress {
  levelKey: LevelKey;
  purchases: MeasureProgress;
  valueSyp: MeasureProgress;
  activeWeeks: MeasureProgress;
  /// The weakest of the three (what is holding the customer back).
  percent: number;
  limitingMeasure: "purchases" | "valueSyp" | "activeWeeks";
}

function measure(required: bigint | number, current: bigint | number): MeasureProgress {
  const req = BigInt(required);
  const cur = BigInt(current);
  const remaining = cur >= req ? 0n : req - cur;
  const percent = req === 0n ? 100 : Number(cur >= req ? 100n : (cur * 100n) / req);
  return { required: Number(req), current: Number(cur), remaining: Number(remaining), percent };
}

export function progressTo(level: LevelRule, metrics: MembershipMetrics, referenceValueSyp: bigint): LevelProgress {
  const purchases = measure(level.minPurchaseCount, metrics.purchaseCount);
  const valueSyp = measure(requiredValueSyp(level, referenceValueSyp), metrics.purchaseValueSyp);
  const activeWeeks = measure(level.minActiveWeeks, metrics.activeWeeks);
  const parts = [
    ["purchases", purchases],
    ["valueSyp", valueSyp],
    ["activeWeeks", activeWeeks],
  ] as const;
  const weakest = parts.reduce((a, b) => (b[1].percent < a[1].percent ? b : a));
  return {
    levelKey: level.key,
    purchases,
    valueSyp,
    activeWeeks,
    percent: weakest[1].percent,
    limitingMeasure: weakest[0],
  };
}

export interface MembershipEvaluation {
  window: EvaluationWindow;
  metrics: MembershipMetrics;
  currentLevel: LevelRule | null;
  nextLevel: LevelRule | null;
  /// Progress towards nextLevel; null at the top level.
  progress: LevelProgress | null;
  /// When the oldest eligible purchase leaves the rolling window, and how many
  /// days are left until then (the window "remaining time").
  oldestEligibleLeavesAt: Date | null;
  daysUntilOldestEligibleLeaves: number | null;
}

export function evaluateMembership(
  purchases: readonly PurchaseRecord[],
  rules: MembershipRules,
  now: Date,
  membershipStartAt: Date | null = null,
): MembershipEvaluation {
  if (rules.referenceValueSyp === null) {
    throw new Error("referenceValueSyp (B) is required to evaluate membership.");
  }
  const window = evaluationWindow(rules, now, membershipStartAt);
  const metrics = computeMetrics(purchases, rules, window);
  const ordered = [...rules.levels].sort((a, b) => a.rank - b.rank);
  const currentLevel = levelFor(metrics, rules);
  const nextLevel = currentLevel === null ? ordered[0] : ordered.find((l) => l.rank === currentLevel.rank + 1) ?? null;

  let oldestEligibleLeavesAt: Date | null = null;
  let daysUntilOldestEligibleLeaves: number | null = null;
  if (metrics.oldestEligibleDate !== null) {
    const leaveDay = dayNumber(parseCalendarDate(metrics.oldestEligibleDate)!) + rules.windowDays;
    oldestEligibleLeavesAt = startOfBusinessDay(calendarOf(leaveDay));
    daysUntilOldestEligibleLeaves = leaveDay - businessDayNumber(now);
  }

  return {
    window,
    metrics,
    currentLevel,
    nextLevel,
    progress: nextLevel ? progressTo(nextLevel, metrics, rules.referenceValueSyp) : null,
    oldestEligibleLeavesAt,
    daysUntilOldestEligibleLeaves,
  };
}
