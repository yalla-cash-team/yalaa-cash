import { parseCalendarDate, startOfBusinessDay } from "../src/offers/offer-dates";
import {
  computeMetrics,
  evaluateMembership,
  evaluationWindow,
  isEligibleAmount,
  levelFor,
  PurchaseRecord,
} from "../src/membership/membership-evaluator";
import {
  APPROVED_REFERENCE_VALUE_SYP,
  INITIAL_LEVEL_RULES,
  MembershipRules,
  rulesFingerprint,
  validateRules,
} from "../src/membership/membership-rules";

/** An instant at hh:mm Damascus local time on [date] (YYYY-MM-DD). */
function at(date: string, hh = 12, mm = 0): Date {
  const start = startOfBusinessDay(parseCalendarDate(date)!);
  return new Date(start.getTime() + (hh * 60 + mm) * 60_000);
}

/** The Damascus calendar date [days] before 2026-12-12. */
function daysAgo(days: number): string {
  const d = new Date(Date.UTC(2026, 11, 12) - days * 86_400_000);
  return d.toISOString().slice(0, 10);
}

const NOW = at("2026-12-12", 15);
const B = 10_000n;

function rules(overrides: Partial<MembershipRules> = {}): MembershipRules {
  return {
    windowDays: 90,
    activityBlockDays: 7,
    eligibleAmountAboveSyp: 100n,
    referenceValueSyp: B,
    simulationValidityHours: 24,
    levels: INITIAL_LEVEL_RULES.map((l) => ({ ...l })),
    ...overrides,
  };
}

const p = (amount: number | bigint, when: Date): PurchaseRecord => ({
  amountSyp: BigInt(amount),
  createdAt: when,
});

/** [count] purchases of [amount], one per activity block (block i = i weeks ago). */
function spread(count: number, weeks: number, amount: number): PurchaseRecord[] {
  return Array.from({ length: count }, (_, i) => p(amount, at(daysAgo((i % weeks) * 7), 10, i % 60)));
}

describe("approved thresholds (B = 160,000 SYP)", () => {
  const approved = rules({ referenceValueSyp: APPROVED_REFERENCE_VALUE_SYP });
  const metrics = (purchaseCount: number, activeWeeks: number, purchaseValueSyp: bigint) => ({
    purchaseCount,
    activeWeeks,
    purchaseValueSyp,
    ignoredSmallInvoices: 0,
    oldestEligibleDate: null,
  });

  it.each([
    ["SILVER", 4, 2, 320_000n, null],
    ["GOLD", 8, 4, 800_000n, "SILVER"],
    ["PLATINUM", 15, 8, 1_600_000n, "GOLD"],
    ["DIAMOND", 25, 10, 3_200_000n, "PLATINUM"],
  ])("%s needs %i purchases, %i weeks and %s SYP exactly", (key, count, weeks, value, below) => {
    const level = (m: ReturnType<typeof metrics>) => levelFor(m, approved)?.key ?? null;
    expect(level(metrics(count, weeks, value))).toBe(key);
    expect(level(metrics(count, weeks, value - 1n))).toBe(below);
    expect(level(metrics(count - 1, weeks, value))).toBe(below);
    expect(level(metrics(count, weeks - 1, value))).toBe(below);
  });
});

describe("eligible purchase amount (STRICT > threshold)", () => {
  it.each([
    [99n, false],
    [100n, false],
    [101n, true],
    [102n, true],
    [1_000n, true],
    [9_000_000_000_000n, true],
  ])("default threshold 100: %s SYP eligible = %s", (amount, eligible) => {
    expect(isEligibleAmount(amount, 100n)).toBe(eligible);
  });

  it.each([
    [0n, 0n, false],
    [0n, 1n, true],
    [99n, 99n, false],
    [99n, 100n, true],
    [150n, 150n, false],
    [150n, 151n, true],
    [500n, 500n, false],
    [500n, 501n, true],
  ])("threshold %s: an amount of %s is eligible = %s (exactly equal never qualifies)", (threshold, amount, eligible) => {
    expect(isEligibleAmount(amount, threshold)).toBe(eligible);
  });
});

describe("metrics", () => {
  const window = evaluationWindow(rules(), NOW);

  it("50, 100, 101 and 2500 SYP -> 2 purchases worth 2601 (full amounts), 2 ignored", () => {
    const today = at("2026-12-12", 9);
    const m = computeMetrics([p(50, today), p(100, today), p(101, today), p(2500, today)], rules(), window);
    expect(m.purchaseCount).toBe(2);
    expect(m.purchaseValueSyp).toBe(2601n);
    expect(m.ignoredSmallInvoices).toBe(2);
    expect(m.activeWeeks).toBe(1);
  });

  it("99, 100 and 101 SYP: only 101 counts", () => {
    const m = computeMetrics([p(99, NOW), p(100, NOW), p(101, NOW)].map((x) => ({ ...x, createdAt: at("2026-12-12", 8) })), rules(), window);
    expect(m.purchaseCount).toBe(1);
    expect(m.purchaseValueSyp).toBe(101n);
    expect(m.ignoredSmallInvoices).toBe(2);
  });

  it("1,000 SYP counts its full amount", () => {
    const m = computeMetrics([p(1_000, at("2026-12-10"))], rules(), window);
    expect(m.purchaseValueSyp).toBe(1_000n);
  });

  it("a week with only 100 SYP invoices is not active; one 101 SYP invoice makes it active", () => {
    const small = [p(100, at(daysAgo(8))), p(100, at(daysAgo(9)))];
    expect(computeMetrics(small, rules(), window).activeWeeks).toBe(0);
    expect(computeMetrics([...small, p(101, at(daysAgo(10)))], rules(), window).activeWeeks).toBe(1);
  });

  it("active weeks are 7-day blocks anchored to today (90 days = 13 blocks)", () => {
    expect(window.activityBlockCount).toBe(13);
    const m = computeMetrics(
      [p(200, at(daysAgo(0))), p(200, at(daysAgo(6))), p(200, at(daysAgo(7))), p(200, at(daysAgo(89)))],
      rules(),
      window,
    );
    // ages 0 and 6 share block 0; 7 is block 1; 89 is block 12.
    expect(m.activeWeeks).toBe(3);
    expect(m.purchaseCount).toBe(4);
  });

  it("no caps or time gaps: 20 eligible invoices in the same minute all count", () => {
    const burst = Array.from({ length: 20 }, () => p(150, at("2026-12-11", 13, 5)));
    const m = computeMetrics(burst, rules(), window);
    expect(m.purchaseCount).toBe(20);
    expect(m.purchaseValueSyp).toBe(3000n);
  });

  it("rolling window edges in Damascus time: the first day counts from 00:00, the day before never does", () => {
    expect(window.startDate).toBe(daysAgo(89));
    const firstDayMidnight = startOfBusinessDay(parseCalendarDate(daysAgo(89))!);
    const justBefore = new Date(firstDayMidnight.getTime() - 1);
    const m = computeMetrics([p(500, firstDayMidnight), p(500, justBefore), p(500, at(daysAgo(90)))], rules(), window);
    expect(m.purchaseCount).toBe(1);
    expect(m.ignoredSmallInvoices).toBe(0);
  });

  it("purchases before the membership start never count, not even as ignored small invoices", () => {
    const r = rules();
    const w = evaluationWindow(r, NOW, at(daysAgo(10), 0));
    const m = computeMetrics(
      [p(500, at(daysAgo(11))), p(50, at(daysAgo(11))), p(500, at(daysAgo(10), 0)), p(50, at(daysAgo(3)))],
      r,
      w,
    );
    expect(m.purchaseCount).toBe(1);
    expect(m.ignoredSmallInvoices).toBe(1);
  });

  it("purchases after the evaluation instant are ignored", () => {
    const m = computeMetrics([p(500, new Date(NOW.getTime() + 60_000))], rules(), window);
    expect(m.purchaseCount).toBe(0);
  });

  it("ignoredSmallInvoices counts amounts <= the configured threshold, including exactly the threshold", () => {
    const r = rules({ eligibleAmountAboveSyp: 150n });
    const m = computeMetrics(
      [p(120, at(daysAgo(1))), p(150, at(daysAgo(2))), p(151, at(daysAgo(3)))],
      r,
      evaluationWindow(r, NOW),
    );
    expect(m.ignoredSmallInvoices).toBe(2);
    expect(m.purchaseCount).toBe(1);
  });
});

describe("levels (initial targets: 4/2/2B, 8/4/5B, 15/8/10B, 25/10/20B; B = 10,000)", () => {
  it.each([
    ["SILVER", 4, 2, 20_000],
    ["GOLD", 8, 4, 50_000],
    ["PLATINUM", 15, 8, 100_000],
    ["DIAMOND", 25, 10, 200_000],
  ])("%s is reached exactly at its targets", (key, count, weeks, value) => {
    const amount = Math.floor(value / count);
    const purchases = spread(count, weeks, amount);
    purchases[0] = p(amount + (value - amount * count), purchases[0].createdAt);
    const e = evaluateMembership(purchases, rules(), NOW);
    expect(e.metrics.purchaseCount).toBe(count);
    expect(e.metrics.activeWeeks).toBe(weeks);
    expect(e.metrics.purchaseValueSyp).toBe(BigInt(value));
    expect(e.currentLevel?.key).toBe(key);
  });

  it.each([
    ["one purchase short", 3, 2, 30_000],
    ["one active week short", 4, 1, 30_000],
    ["1 SYP of value short", 4, 2, 19_999],
  ])("SILVER is not reached when %s", (_label, count, weeks, value) => {
    const purchases = spread(count, weeks, 1_000);
    purchases[0] = p(value - 1_000 * (count - 1), purchases[0].createdAt);
    expect(evaluateMembership(purchases, rules(), NOW).currentLevel).toBeNull();
  });

  it("no purchases: no level, next is SILVER with the full targets remaining", () => {
    const e = evaluateMembership([], rules(), NOW);
    expect(e.currentLevel).toBeNull();
    expect(e.nextLevel?.key).toBe("SILVER");
    expect(e.progress).toMatchObject({
      purchases: { required: 4, current: 0, remaining: 4, percent: 0 },
      valueSyp: { required: 20_000, current: 0, remaining: 20_000 },
      activeWeeks: { required: 2, current: 0, remaining: 2 },
      percent: 0,
    });
    expect(e.oldestEligibleLeavesAt).toBeNull();
  });

  it("progress shows what remains for the next level and the limiting measure", () => {
    // SILVER reached (4 purchases, 2 weeks, 40,000): next is GOLD (8 / 4 / 50,000).
    const e = evaluateMembership(spread(4, 2, 10_000), rules(), NOW);
    expect(e.currentLevel?.key).toBe("SILVER");
    expect(e.nextLevel?.key).toBe("GOLD");
    expect(e.progress).toMatchObject({
      purchases: { required: 8, current: 4, remaining: 4, percent: 50 },
      valueSyp: { required: 50_000, current: 40_000, remaining: 10_000, percent: 80 },
      activeWeeks: { required: 4, current: 2, remaining: 2, percent: 50 },
      percent: 50,
    });
  });

  it("DIAMOND is the top: no next level, no progress", () => {
    const e = evaluateMembership(spread(30, 12, 10_000), rules(), NOW);
    expect(e.currentLevel?.key).toBe("DIAMOND");
    expect(e.nextLevel).toBeNull();
    expect(e.progress).toBeNull();
  });

  it("rolling: the level drops when old purchases leave the 90-day window", () => {
    const old = Array.from({ length: 4 }, (_, i) => p(10_000, at(daysAgo(80 + i))));
    const recent = [p(10_000, at(daysAgo(1)))];
    expect(evaluateMembership([...old, ...recent], rules(), NOW).currentLevel?.key).toBe("SILVER");
    const later = at("2027-01-01", 12); // 20 days later: the old ones are > 89 days old
    expect(evaluateMembership([...old, ...recent], rules(), later).currentLevel).toBeNull();
  });

  it("reports when the oldest eligible purchase leaves the window", () => {
    const e = evaluateMembership([p(500, at(daysAgo(80))), p(500, at(daysAgo(2)))], rules(), NOW);
    expect(e.metrics.oldestEligibleDate).toBe(daysAgo(80));
    expect(e.daysUntilOldestEligibleLeaves).toBe(10);
    expect(e.oldestEligibleLeavesAt).toEqual(startOfBusinessDay(parseCalendarDate(daysAgo(-10))!));
  });

  it("raising the threshold re-evaluates purchases already in the window", () => {
    const purchases = spread(4, 2, 5_000).map((x) => ({ ...x, amountSyp: 120n }));
    expect(evaluateMembership(purchases, rules(), NOW).metrics.purchaseCount).toBe(4);
    const raised = evaluateMembership(purchases, rules({ eligibleAmountAboveSyp: 150n }), NOW);
    expect(raised.metrics.purchaseCount).toBe(0);
    expect(raised.metrics.ignoredSmallInvoices).toBe(4);
  });

  it("refuses to evaluate without B; levelFor returns null without B", () => {
    expect(() => evaluateMembership([], rules({ referenceValueSyp: null }), NOW)).toThrow();
    expect(levelFor({ purchaseCount: 99, purchaseValueSyp: 10n ** 12n, activeWeeks: 13, ignoredSmallInvoices: 0, oldestEligibleDate: null }, rules({ referenceValueSyp: null }))).toBeNull();
  });

  it("every invoice is one purchase event: ten 100 SYP invoices are never merged into one 1,000 SYP purchase", () => {
    const tenSmall = Array.from({ length: 10 }, () => p(100, at("2026-12-11", 14, 0)));
    const m = computeMetrics(tenSmall, rules(), evaluationWindow(rules(), NOW));
    expect(m.purchaseCount).toBe(0);
    expect(m.purchaseValueSyp).toBe(0n);
    expect(m.ignoredSmallInvoices).toBe(10);
  });
});

describe("rules validation and fingerprint", () => {
  it("the initial rules are valid but not complete until B is approved", () => {
    const initial = rules({ referenceValueSyp: null });
    expect(validateRules(initial, { requireComplete: false })).toEqual([]);
    expect(validateRules(initial, { requireComplete: true })).toEqual(["referenceValueSyp (B) must be approved and set."]);
  });

  it("rejects a higher level that is easier than a lower one", () => {
    const r = rules();
    r.levels[1] = { ...r.levels[1], minActiveWeeks: 1 };
    expect(validateRules(r, { requireComplete: true }).join(" ")).toMatch(/GOLD must be at least as demanding as SILVER/);
  });

  it("rejects missing levels, more active weeks than the window has, and bad numbers", () => {
    expect(validateRules(rules({ levels: rules().levels.slice(0, 3) }), { requireComplete: false }).join(" ")).toMatch(/exactly SILVER/);
    const r = rules();
    r.levels[3] = { ...r.levels[3], minActiveWeeks: 14 };
    expect(validateRules(r, { requireComplete: false }).join(" ")).toMatch(/DIAMOND.minActiveWeeks/);
    expect(validateRules(rules({ eligibleAmountAboveSyp: -1n }), { requireComplete: false }).length).toBeGreaterThan(0);
    expect(validateRules(rules({ referenceValueSyp: 0n }), { requireComplete: false }).length).toBeGreaterThan(0);
    expect(validateRules(rules({ windowDays: 3 }), { requireComplete: false }).length).toBeGreaterThan(0);
  });

  it("the fingerprint is stable and changes with any rule (e.g. the threshold)", () => {
    expect(rulesFingerprint(rules())).toBe(rulesFingerprint(rules()));
    expect(rulesFingerprint(rules())).toMatch(/^[0-9a-f]{64}$/);
    expect(rulesFingerprint(rules({ eligibleAmountAboveSyp: 101n }))).not.toBe(rulesFingerprint(rules()));
  });
});
