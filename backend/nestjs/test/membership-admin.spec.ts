import { BadRequestException, ConflictException, NotFoundException } from "@nestjs/common";
import { parseCalendarDate, startOfBusinessDay } from "../src/offers/offer-dates";
import { MembershipAdminService } from "../src/membership/membership-admin.service";
import { detectFraudFlags } from "../src/membership/membership-fraud";
import { MembershipProgramService } from "../src/membership/membership-program.service";
import { referenceValueStats, roundReferenceValue } from "../src/membership/membership-reference-stats";
import { INITIAL_LEVEL_RULES, MembershipRules } from "../src/membership/membership-rules";
import { simulateRules } from "../src/membership/membership-simulation";
import { MembershipStatusService } from "../src/membership/membership-status.service";
import { createFakeMembershipPrisma, FakeMembershipPrisma } from "./support/fake-membership-prisma";

function at(date: string, hh = 12, mm = 0): Date {
  return new Date(startOfBusinessDay(parseCalendarDate(date)!).getTime() + (hh * 60 + mm) * 60_000);
}
function daysAgo(days: number, hh = 12, mm = 0): Date {
  return at(new Date(Date.UTC(2026, 11, 12) - days * 86_400_000).toISOString().slice(0, 10), hh, mm);
}

const NOW = at("2026-12-12", 15);
const ADMIN = "00000000-0000-4000-8000-00000000000a";
const C1 = "c1c1c1c1-0000-4000-8000-000000000001"; // SILVER: 4 x 6,000 over 2 weeks
const C2 = "c2c2c2c2-0000-4000-8000-000000000002"; // one purchase + one before the start date
const C3 = "c3c3c3c3-0000-4000-8000-000000000003"; // only 100 SYP invoices
const C4 = "c4c4c4c4-0000-4000-8000-000000000004"; // SILVER with 130 SYP invoices; loses it at threshold 150
const C5 = "c5c5c5c5-0000-4000-8000-000000000005"; // no purchases

function seed() {
  return createFakeMembershipPrisma({
    customers: [C1, C2, C3, C4, C5].map((userId) => ({ userId })),
    purchases: [
      ...[1, 2, 8, 9].map((d) => ({ customerId: C1, amountSyp: 6_000, createdAt: daysAgo(d) })),
      { customerId: C2, amountSyp: 5_000, createdAt: daysAgo(3) },
      { customerId: C2, amountSyp: 50_000, createdAt: at("2026-09-20") },
      ...[1, 2, 3].map((d) => ({ customerId: C3, amountSyp: 100, createdAt: daysAgo(d) })),
      ...[1, 2, 8].map((d) => ({ customerId: C4, amountSyp: 130, createdAt: daysAgo(d) })),
      { customerId: C4, amountSyp: 25_000, createdAt: daysAgo(9) },
    ],
  });
}

let prisma: FakeMembershipPrisma;
let program: MembershipProgramService;
let status: MembershipStatusService;
let admin: MembershipAdminService;

beforeEach(() => {
  prisma = seed();
  program = new MembershipProgramService(prisma as any);
  status = new MembershipStatusService(prisma as any, program);
  admin = new MembershipAdminService(prisma as any, program);
});

const FULL_DRAFT = { referenceValueSyp: "10000" };

async function activateDraft(dto: Record<string, unknown>, now = NOW) {
  const draft = await admin.createDraft(ADMIN, dto as any);
  const sim = await admin.simulate(ADMIN, draft.id, now);
  await admin.activate(ADMIN, draft.id, { confirm: true, simulationId: sim.simulationId!, rulesFingerprint: sim.rulesFingerprint }, now);
  return sim;
}

describe("initial state (program disabled until approved)", () => {
  it("creates the program OFF with the approved B, thresholds and targets", async () => {
    const config = await admin.config();
    expect(config.program).toMatchObject({ isEnabled: false, referenceValueSyp: "160000", eligibleAmountAboveSyp: "100", windowDays: 90, rulesVersion: 0 });
    expect(config.live).toBe(false);
    expect(config.activationBlockers).toEqual([]);
    expect(config.levels.map((l) => l.minPurchaseValueSyp)).toEqual(["320000", "800000", "1600000", "3200000"]);
    expect(config.levels.map((l) => [l.key, l.nameAr, l.minPurchaseCount, l.minActiveWeeks, l.valueMultiplier])).toEqual([
      ["SILVER", "فضي", 4, 2, 2],
      ["GOLD", "ذهبي", 8, 4, 5],
      ["PLATINUM", "بلاتيني", 15, 8, 10],
      ["DIAMOND", "ماسي", 25, 10, 20],
    ]);
  });

  it("customers see enabled:false and nothing is recorded", async () => {
    expect(await status.rules()).toEqual({ enabled: false });
    expect(await status.status(C1, NOW)).toEqual({ enabled: false });
    expect(await status.history(C1)).toEqual({ enabled: false, items: [] });
    expect(prisma._statuses.rows).toHaveLength(0);
  });

  it("saving or simulating a draft does not switch the program on", async () => {
    const draft = await admin.createDraft(ADMIN, {});
    await admin.simulate(ADMIN, draft.id, NOW);
    expect((await admin.config()).live).toBe(false);
    expect(await status.rules()).toEqual({ enabled: false });
  });

  it("activation publishes the approved thresholds, and B stays editable", async () => {
    const published = async () =>
      ((await status.rules()) as any).levels.map((l: any) => [l.minPurchaseValueSyp, l.minPurchaseCount, l.minActiveWeeks]);
    await activateDraft({});
    expect(await published()).toEqual([
      [320_000, 4, 2],
      [800_000, 8, 4],
      [1_600_000, 15, 8],
      [3_200_000, 25, 10],
    ]);
    await activateDraft({ referenceValueSyp: "200000" });
    expect((await published()).map((l: number[]) => l[0])).toEqual([400_000, 1_000_000, 2_000_000, 4_000_000]);
  });

  it("a program without B can save a draft but not simulate it", async () => {
    await prisma.loyaltyProgram.create({ data: { id: 1, isEnabled: false } });
    const draft = await admin.createDraft(ADMIN, { eligibleAmountAboveSyp: "100" });
    expect(draft.activationBlockers).toEqual(["referenceValueSyp (B) must be approved and set."]);
    await expect(admin.simulate(ADMIN, draft.id, NOW)).rejects.toBeInstanceOf(BadRequestException);
  });

  it("rejects invalid drafts (easier higher level, zero B)", async () => {
    const levels = INITIAL_LEVEL_RULES.map((l) => ({ ...l }));
    levels[2].minPurchaseCount = 5;
    await expect(admin.createDraft(ADMIN, { levels } as any)).rejects.toBeInstanceOf(BadRequestException);
    await expect(admin.createDraft(ADMIN, { referenceValueSyp: "0" })).rejects.toBeInstanceOf(BadRequestException);
    expect(prisma._changes.rows).toHaveLength(0);
  });
});

describe("draft -> simulate -> approve -> activate", () => {
  it("simulation reports gaining/losing/retaining and the before/after distribution", async () => {
    const draft = await admin.createDraft(ADMIN, FULL_DRAFT);
    const sim = await admin.simulate(ADMIN, draft.id, NOW);
    expect(sim.status).toBe("SIMULATED");
    expect(sim.simulationId).toMatch(/^[0-9a-f-]{36}$/);
    expect(sim.simulationExpiresAt).toBe(new Date(NOW.getTime() + 24 * 3_600_000).toISOString());
    expect(sim.simulationResult).toMatchObject({
      beforeBasis: "PROGRAM_DISABLED",
      totalCustomers: 5,
      customersWithoutPurchases: 1,
      gaining: 2,
      losing: 0,
      retaining: 0,
      withoutLevelBefore: 5,
      withoutLevelAfter: 3,
      distributionBefore: { NONE: 5, SILVER: 0, GOLD: 0, PLATINUM: 0, DIAMOND: 0 },
      distributionAfter: { NONE: 3, SILVER: 2, GOLD: 0, PLATINUM: 0, DIAMOND: 0 },
      transitions: { "NONE->SILVER": 2 },
    });
    expect(JSON.stringify(sim.simulationResult)).not.toMatch(/c[1-5]c[1-5]/);
  });

  it.each([
    ["a wrong simulationId", (s: any) => ({ confirm: true, simulationId: "99999999-9999-4999-8999-999999999999", rulesFingerprint: s.rulesFingerprint })],
    ["a wrong fingerprint", (s: any) => ({ confirm: true, simulationId: s.simulationId, rulesFingerprint: "0".repeat(64) })],
  ])("refuses activation with %s", async (_label, body) => {
    const draft = await admin.createDraft(ADMIN, FULL_DRAFT);
    const sim = await admin.simulate(ADMIN, draft.id, NOW);
    await expect(admin.activate(ADMIN, draft.id, body(sim) as any, NOW)).rejects.toBeInstanceOf(ConflictException);
    expect((await admin.config()).program.isEnabled).toBe(false);
  });

  it("refuses activation without confirm, before simulating, and after the simulation expired", async () => {
    const draft = await admin.createDraft(ADMIN, FULL_DRAFT);
    await expect(
      admin.activate(ADMIN, draft.id, { confirm: true, simulationId: "99999999-9999-4999-8999-999999999999", rulesFingerprint: draft.rulesFingerprint }, NOW),
    ).rejects.toBeInstanceOf(ConflictException);
    const sim = await admin.simulate(ADMIN, draft.id, NOW);
    const body = { simulationId: sim.simulationId!, rulesFingerprint: sim.rulesFingerprint };
    await expect(admin.activate(ADMIN, draft.id, { ...body, confirm: false } as any, NOW)).rejects.toBeInstanceOf(BadRequestException);
    const late = new Date(NOW.getTime() + 24 * 3_600_000 + 1);
    await expect(admin.activate(ADMIN, draft.id, { ...body, confirm: true }, late)).rejects.toThrow(/expired/);
    expect((await admin.config()).program.isEnabled).toBe(false);
  });

  it("activates, audits everything, enables the program and refuses a second activation", async () => {
    const sim = await activateDraft(FULL_DRAFT);
    const config = await admin.config();
    expect(config.program).toMatchObject({ isEnabled: true, referenceValueSyp: "10000", rulesVersion: 1, rulesFingerprint: sim.rulesFingerprint });
    expect(config.program).not.toHaveProperty("programStartAt");
    expect(config.live).toBe(true);
    const activation = prisma._audit.rows.find((r) => r.action === "ACTIVATED")!;
    expect(activation.actorUserId).toBe(ADMIN);
    expect(activation.details).toMatchObject({
      changeId: sim.id,
      simulationId: sim.simulationId,
      rulesFingerprint: sim.rulesFingerprint,
      previousRulesVersion: 0,
      newRulesVersion: 1,
      previousEligibleAmountAboveSyp: "100",
      newEligibleAmountAboveSyp: "100",
      activatedAt: NOW.toISOString(),
      simulationResult: expect.objectContaining({ gaining: 2 }),
    });
    expect(prisma._audit.rows.map((r) => r.action)).toEqual(["DRAFT_CREATED", "SIMULATED", "ACTIVATED"]);
    await expect(
      admin.activate(ADMIN, sim.id, { confirm: true, simulationId: sim.simulationId!, rulesFingerprint: sim.rulesFingerprint }, NOW),
    ).rejects.toBeInstanceOf(ConflictException);
  });

  it("a draft based on older live rules can no longer be simulated or activated", async () => {
    const stale = await admin.createDraft(ADMIN, { ...FULL_DRAFT, referenceValueSyp: "20000" });
    const staleSim = await admin.simulate(ADMIN, stale.id, NOW);
    await activateDraft(FULL_DRAFT);
    await expect(
      admin.activate(ADMIN, stale.id, { confirm: true, simulationId: staleSim.simulationId!, rulesFingerprint: staleSim.rulesFingerprint }, NOW),
    ).rejects.toThrow(/live rules changed/);
    await expect(admin.simulate(ADMIN, stale.id, NOW)).rejects.toBeInstanceOf(ConflictException);
  });

  it("discarded drafts cannot be simulated or activated", async () => {
    const draft = await admin.createDraft(ADMIN, FULL_DRAFT);
    await admin.discard(ADMIN, draft.id, NOW);
    await expect(admin.simulate(ADMIN, draft.id, NOW)).rejects.toBeInstanceOf(ConflictException);
    await expect(admin.discard(ADMIN, draft.id, NOW)).rejects.toBeInstanceOf(ConflictException);
    await expect(admin.simulate(ADMIN, "99999999-9999-4999-8999-999999999999", NOW)).rejects.toBeInstanceOf(NotFoundException);
  });

  it("raising the threshold: the simulation shows who loses, activation audits old/new threshold, levels follow", async () => {
    await activateDraft(FULL_DRAFT);
    expect((await status.status(C4, NOW)) as any).toMatchObject({ currentLevel: { key: "SILVER" } });

    const draft = await admin.createDraft(ADMIN, { eligibleAmountAboveSyp: "150" });
    const sim = await admin.simulate(ADMIN, draft.id, NOW);
    expect(sim.simulationResult).toMatchObject({
      beforeBasis: "LIVE_RULES",
      gaining: 0,
      losing: 1,
      retaining: 1,
      transitions: { "SILVER->NONE": 1 },
      distributionBefore: { NONE: 3, SILVER: 2 },
      distributionAfter: { NONE: 4, SILVER: 1 },
    });
    await admin.activate(ADMIN, draft.id, { confirm: true, simulationId: sim.simulationId!, rulesFingerprint: sim.rulesFingerprint }, NOW);
    const audit = prisma._audit.rows.filter((r) => r.action === "ACTIVATED").pop()!;
    expect(audit.details).toMatchObject({ previousEligibleAmountAboveSyp: "100", newEligibleAmountAboveSyp: "150", previousRulesVersion: 1, newRulesVersion: 2 });

    const after = (await status.status(C4, NOW)) as any;
    expect(after.currentLevel).toBeNull();
    expect(after.metrics).toMatchObject({ purchaseCount: 1, ignoredSmallInvoices: 3 });
    const history = (await status.history(C4)).items;
    expect(history[0]).toMatchObject({ fromLevel: { key: "SILVER" }, toLevel: null, direction: "DOWN", reason: "RULES_CHANGE" });
  });

  it("disable switches the program off for customers and is audited", async () => {
    await activateDraft(FULL_DRAFT);
    await admin.disable(ADMIN, { confirm: true, reason: "review" });
    expect(await status.status(C1, NOW)).toEqual({ enabled: false });
    expect(prisma._audit.rows.find((r) => r.action === "DISABLED")!.details).toMatchObject({ wasEnabled: true, reason: "review" });
  });
});

describe("customer status", () => {
  beforeEach(() => activateDraft(FULL_DRAFT));

  it("shows the level, next level, progress, window and ignored small purchases", async () => {
    const s = (await status.status(C1, NOW)) as any;
    expect(s).toMatchObject({
      enabled: true,
      rulesVersion: 1,
      currentLevel: { key: "SILVER", nameAr: "فضي", benefits: [] },
      nextLevel: { key: "GOLD", nameAr: "ذهبي" },
      progress: {
        purchases: { required: 8, current: 4, remaining: 4 },
        valueSyp: { required: 50_000, current: 24_000, remaining: 26_000 },
        activeWeeks: { required: 4, current: 2, remaining: 2 },
      },
      metrics: { purchaseCount: 4, purchaseValueSyp: 24_000, activeWeeks: 2, ignoredSmallInvoices: 0 },
      window: { startDate: "2026-09-14", endDate: "2026-12-12", windowDays: 90, activityBlockCount: 13, countsFrom: daysAgo(9).toISOString() },
      membershipStartDate: "2026-12-03",
      eligibleAmountAboveSyp: 100,
      daysUntilOldestEligibleLeaves: 81,
      levelSince: NOW.toISOString(),
    });
    const c3 = (await status.status(C3, NOW)) as any;
    expect(c3.metrics).toMatchObject({ purchaseCount: 0, ignoredSmallInvoices: 3 });
    expect(c3.currentLevel).toBeNull();
  });

  it("an existing customer counts every eligible invoice in the window from their first one", async () => {
    const s = (await status.status(C2, NOW)) as any;
    expect(s.membershipStartDate).toBe("2026-09-20");
    expect(s.metrics).toMatchObject({ purchaseCount: 2, purchaseValueSyp: 55_000 });
  });

  it("writes the snapshot and history only when the level changes (compare-and-set)", async () => {
    await status.status(C1, NOW);
    await status.status(C1, NOW);
    await status.status(C1, new Date(NOW.getTime() + 3_600_000));
    expect(prisma._history.rows.filter((r) => r.customerId === C1)).toHaveLength(1);
    const writes = prisma.calls.filter((c) => c.startsWith("customerLoyaltyStatus.") && !c.endsWith("findUnique"));
    expect(writes).toEqual(["customerLoyaltyStatus.create"]);
    expect((await status.history(C1)).items).toEqual([
      expect.objectContaining({ fromLevel: null, toLevel: { key: "SILVER", rank: 1, nameAr: "فضي" }, direction: "UP", reason: "EVALUATION" }),
    ]);
  });

  it("a concurrent writer that changed the row first makes the update a no-op", async () => {
    await status.status(C1, NOW);
    // This request read a stale row (no level yet); another request already
    // stored SILVER. The guarded update matches nothing: no duplicate history.
    (prisma.customerLoyaltyStatus.findUnique as unknown as jest.Mock).mockResolvedValueOnce({ ...prisma._statuses.rows[0], levelKey: null });
    await expect(status.status(C1, NOW)).resolves.toMatchObject({ enabled: true, currentLevel: { key: "SILVER" } });
    expect(prisma._history.rows.filter((r) => r.customerId === C1)).toHaveLength(1);
    expect(prisma._statuses.rows[0].levelKey).toBe("SILVER");
  });

  it("customers only see approved (active) benefits", async () => {
    const b = await admin.createBenefit(ADMIN, "SILVER", { textAr: "أولوية في العروض" });
    expect(b.isActive).toBe(false);
    expect(((await status.status(C1, NOW)) as any).currentLevel.benefits).toEqual([]);
    await admin.updateBenefit(ADMIN, b.id, { isActive: true });
    expect(((await status.status(C1, NOW)) as any).currentLevel.benefits).toEqual(["أولوية في العروض"]);
    const rules = (await status.rules()) as any;
    expect(rules.levels[0]).toMatchObject({ key: "SILVER", minPurchaseCount: 4, minActiveWeeks: 2, minPurchaseValueSyp: 20_000, benefits: ["أولوية في العروض"] });
    expect(prisma._audit.rows.map((r) => r.action)).toEqual(expect.arrayContaining(["BENEFIT_CREATED", "BENEFIT_UPDATED"]));
  });

  it("level display names are editable and audited, without changing the rules", async () => {
    await admin.updateLevelDisplay(ADMIN, "GOLD", { nameAr: "الذهبي" });
    expect(((await status.status(C1, NOW)) as any).nextLevel.nameAr).toBe("الذهبي");
    expect((await admin.config()).program.rulesVersion).toBe(1);
    await expect(admin.updateLevelDisplay(ADMIN, "BRONZE", { nameAr: "x" })).rejects.toBeInstanceOf(NotFoundException);
  });

  it("admin customer details mark each invoice COUNTED, BELOW_THRESHOLD or BEFORE_START", async () => {
    // A stored start later than the older invoice.
    prisma._starts.insert({ customerId: C2, startedAt: daysAgo(3), eligibleAmountAboveSyp: 100n });
    const c2 = await admin.customerDetails(C2, NOW);
    expect(c2.membershipStartDate).toBe("2026-12-09");
    expect(c2.invoices.map((i) => [i.amountSyp, i.status])).toEqual([
      [5_000, "COUNTED"],
      [50_000, "BEFORE_START"],
    ]);
    const c3 = await admin.customerDetails(C3, NOW);
    expect(c3.invoices.every((i) => i.status === "BELOW_THRESHOLD")).toBe(true);
    expect((await admin.customerDetails(C1, NOW)).computedLevel).toBe("SILVER");
    await expect(admin.customerDetails("99999999-9999-4999-8999-999999999999", NOW)).rejects.toBeInstanceOf(NotFoundException);
  });
});

describe("fraud monitoring is informational only", () => {
  it("flags never change counts, values or levels; scans are idempotent; reviews are audited", async () => {
    const burst = Array.from({ length: 4 }, (_, i) => ({ customerId: C1, amountSyp: 150, createdAt: new Date(NOW.getTime() - 3_600_000 + i * 60_000) }));
    prisma = createFakeMembershipPrisma({
      customers: [{ userId: C1 }],
      purchases: [...[1, 2, 8, 9].map((d) => ({ customerId: C1, amountSyp: 6_000, createdAt: daysAgo(d) })), ...burst],
    });
    program = new MembershipProgramService(prisma as any);
    status = new MembershipStatusService(prisma as any, program);
    admin = new MembershipAdminService(prisma as any, program);
    await activateDraft(FULL_DRAFT);

    const before = (await status.status(C1, NOW)) as any;
    const scan = await admin.scanFraud(ADMIN, NOW);
    expect(scan.newFlags).toBeGreaterThan(0);
    expect(prisma._flags.rows.map((f) => f.ruleKey)).toContain("SPLIT_PATTERN");
    expect((await admin.scanFraud(ADMIN, NOW)).newFlags).toBe(0);

    const after = (await status.status(C1, NOW)) as any;
    expect(after.metrics).toEqual(before.metrics);
    expect(after.currentLevel).toEqual(before.currentLevel);
    expect(after.metrics.purchaseCount).toBe(8); // the 4 burst invoices still count

    const flag = prisma._flags.rows[0];
    await admin.reviewFraudFlag(ADMIN, flag.id, { status: "REVIEWED_SUSPICIOUS", note: "checked" }, NOW);
    expect(prisma._flags.rows[0]).toMatchObject({ status: "REVIEWED_SUSPICIOUS", reviewedByUserId: ADMIN });
    expect(((await status.status(C1, NOW)) as any).metrics).toEqual(before.metrics);
    expect(prisma._audit.rows.map((r) => r.action)).toEqual(expect.arrayContaining(["FRAUD_SCAN", "FRAUD_FLAG_REVIEWED"]));
  });

  it("detects split bursts, same-store frequency, just-above-threshold and merchant concentration", () => {
    const base = { storeId: "s1", merchantAccountId: "m1" };
    const t0 = NOW.getTime();
    const tx = (customerId: string, amount: number, minutes: number, extra = {}) => ({
      id: `${customerId}-${minutes}`,
      customerId,
      amountSyp: BigInt(amount),
      createdAt: new Date(t0 - minutes * 60_000),
      ...base,
      ...extra,
    });
    const rows = [
      ...[0, 2, 4].map((m) => tx("a", 500, m)), // split burst
      ...Array.from({ length: 8 }, (_, i) => tx("b", 105, 30 + i * 40)), // 8 same day, just above 100
      ...Array.from({ length: 2 }, (_, i) => tx("c", 5_000, 2_000 + i * 1_500)),
    ];
    const keys = detectFraudFlags(rows, 100n).map((f) => `${f.ruleKey}:${f.customerId}`);
    expect(keys).toEqual(
      expect.arrayContaining([
        "SPLIT_PATTERN:a",
        "HIGH_FREQUENCY_SAME_STORE:b",
        "JUST_ABOVE_THRESHOLD:b",
        "MERCHANT_CUSTOMER_CONCENTRATION:b",
      ]),
    );
    expect(keys.filter((k) => k.endsWith(":c"))).toEqual([]);
    expect(detectFraudFlags([tx("d", 500, 0), tx("d", 500, 30)], 100n)).toEqual([]);
  });
});

describe("simulation (pure)", () => {
  const rules = (over: Partial<MembershipRules> = {}): MembershipRules => ({
    windowDays: 90,
    activityBlockDays: 7,
    eligibleAmountAboveSyp: 100n,
    referenceValueSyp: 1_000n,
    simulationValidityHours: 24,
    levels: INITIAL_LEVEL_RULES.map((l) => ({ ...l })),
    ...over,
  });

  it("counts customers that gain, lose and retain levels", () => {
    const silver = [1, 2, 8, 9].map((d) => ({ amountSyp: 1_000n, createdAt: daysAgo(d) }));
    const summary = simulateRules({
      customers: [
        { customerId: "x", purchases: silver },
        { customerId: "y", purchases: silver.map((p) => ({ ...p, amountSyp: 600n })) },
      ],
      totalCustomers: 3,
      before: rules(),
      after: rules({ referenceValueSyp: 1_500n }),
      now: NOW,
    });
    // x: 4,000 >= 2 x 1,500 keeps SILVER; y: 2,400 < 3,000 loses it.
    expect(summary).toMatchObject({ gaining: 0, losing: 1, retaining: 1, withoutLevelBefore: 1, withoutLevelAfter: 2, customersWithoutPurchases: 1 });
  });
});

describe("reference value (B) statistics", () => {
  it("refuses to report below the minimum cohort size", async () => {
    const stats = await admin.referenceStats(NOW);
    expect(stats).toMatchObject({ insufficientData: true, customerCount: 3 });
    expect(stats.invoiceAmountSyp).toBeUndefined();
    expect(stats.recommendation).toBeUndefined();
  });

  it("reports anonymized percentiles and recommends the rounded median with its method", () => {
    const purchases = Array.from({ length: 12 }, (_, c) =>
      [1, 8, 15].map((d, i) => ({ customerId: `customer-${c}`, amountSyp: BigInt(1_000 + c * 250 + i * 100), createdAt: daysAgo(d) })),
    ).flat();
    purchases.push({ customerId: "customer-0", amountSyp: 50n, createdAt: daysAgo(2) });
    const stats = referenceValueStats({
      purchases,
      rules: {
        windowDays: 90,
        activityBlockDays: 7,
        eligibleAmountAboveSyp: 100n,
        referenceValueSyp: null,
            simulationValidityHours: 24,
        levels: INITIAL_LEVEL_RULES.map((l) => ({ ...l })),
      },
      now: NOW,
    });
    expect(stats.insufficientData).toBe(false);
    expect(stats).toMatchObject({ customerCount: 12, eligibleInvoiceCount: 36, ignoredSmallInvoiceCount: 1 });
    expect(stats.recommendation!.recommendedReferenceValueSyp).toBe(roundReferenceValue(BigInt(stats.invoiceAmountSyp!.median)).toString());
    expect(stats.recommendation!.candidates).toHaveLength(3);
    expect(JSON.stringify(stats)).not.toMatch(/customer-/);
  });

  it("rounds B to a communicable step", () => {
    expect(roundReferenceValue(737n)).toBe(750n);
    expect(roundReferenceValue(7_260n)).toBe(7_500n);
    expect(roundReferenceValue(43_400n)).toBe(43_000n);
    expect(roundReferenceValue(10n)).toBe(50n);
  });
});

describe("read-only towards purchases, points, wallet, commissions and settlements", () => {
  it("never writes outside the loyalty tables", async () => {
    await activateDraft(FULL_DRAFT);
    for (const c of [C1, C2, C3, C4, C5]) await status.status(c, NOW);
    await admin.scanFraud(ADMIN, NOW);
    await admin.customerDetails(C1, NOW);
    await admin.referenceStats(NOW);
    await admin.disable(ADMIN, { confirm: true });

    const models = new Set(prisma.calls.map((c) => c.split(".")[0]));
    const writes = prisma.calls.filter((c) => /\.(create|createMany|update|updateMany|delete|upsert)$/.test(c));
    for (const w of writes) {
      expect(w).toMatch(/^(loyaltyProgram|loyaltyLevel|loyaltyBenefit|customerLoyaltyStatus|loyaltyLevelHistory|loyaltyAuditLog|loyaltyFraudFlag|loyaltyRuleChange|customerMembershipStart)\./);
    }
    expect([...models].filter((m) => ["loyaltyTransaction", "customerProfile"].includes(m))).toEqual(
      expect.arrayContaining(["loyaltyTransaction", "customerProfile"]),
    );
    expect(prisma.calls.filter((c) => c.startsWith("loyaltyTransaction.")).every((c) => /\.(findMany|findFirst|groupBy)$/.test(c))).toBe(true);
    expect(prisma.purchasesUnchanged()).toBe(true);
  });
});
