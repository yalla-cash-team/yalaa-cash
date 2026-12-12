import { readFileSync } from "node:fs";
import { join } from "node:path";
import { parseCalendarDate, startOfBusinessDay } from "../src/offers/offer-dates";
import { MembershipAdminService } from "../src/membership/membership-admin.service";
import { MembershipProgramService } from "../src/membership/membership-program.service";
import { MembershipStatusService } from "../src/membership/membership-status.service";
import { MembershipSyncService } from "../src/membership/membership-sync.service";
import { createFakeMembershipPrisma, FakeMembershipPrisma } from "./support/fake-membership-prisma";

const DAY = 86_400_000;
/** 15:00 in Damascus on 2026-12-12. */
const NOW = new Date(startOfBusinessDay(parseCalendarDate("2026-12-12")!).getTime() + 15 * 3_600_000);
const later = (days: number) => new Date(NOW.getTime() + days * DAY);
const daysAgo = (days: number) => later(-days);
const ADMIN = "00000000-0000-4000-8000-00000000000a";
/** Existing customer: a small invoice, then a first eligible one 200 days ago. */
const OLD = "c1c1c1c1-0000-4000-8000-000000000001";
/** Existing customer whose first eligible invoice is recent. */
const RECENT = "c2c2c2c2-0000-4000-8000-000000000002";
/** Only invoices of 100 SYP or less. */
const SMALL = "c3c3c3c3-0000-4000-8000-000000000003";
/** No invoices yet. */
const NEW = "c4c4c4c4-0000-4000-8000-000000000004";

let prisma: FakeMembershipPrisma;
let status: MembershipStatusService;
let admin: MembershipAdminService;
let sync: MembershipSyncService;

beforeEach(() => {
  prisma = createFakeMembershipPrisma({
    customers: [OLD, RECENT, SMALL, NEW].map((userId) => ({ userId })),
    purchases: [
      { customerId: OLD, amountSyp: 80, createdAt: daysAgo(220) },
      { customerId: OLD, amountSyp: 9_000, createdAt: daysAgo(200) },
      ...[1, 2, 8, 9].map((d) => ({ customerId: OLD, amountSyp: 6_000, createdAt: daysAgo(d) })),
      { customerId: RECENT, amountSyp: 60, createdAt: daysAgo(30) },
      { customerId: RECENT, amountSyp: 101, createdAt: daysAgo(20) },
      { customerId: RECENT, amountSyp: 70, createdAt: daysAgo(5) },
      { customerId: SMALL, amountSyp: 100, createdAt: daysAgo(4) },
    ],
  });
  const program = new MembershipProgramService(prisma as any);
  status = new MembershipStatusService(prisma as any, program);
  admin = new MembershipAdminService(prisma as any, program);
  sync = new MembershipSyncService(prisma as any, program, status);
});

async function activate(dto: Record<string, unknown> = {}, now = NOW) {
  const draft = await admin.createDraft(ADMIN, { referenceValueSyp: "10000", ...dto } as any);
  const sim = await admin.simulate(ADMIN, draft.id, now);
  await admin.activate(
    ADMIN,
    draft.id,
    { confirm: true, simulationId: sim.simulationId!, rulesFingerprint: sim.rulesFingerprint },
    now,
  );
  return sim;
}

const startOf = (id: string) => prisma._starts.rows.find((r) => r.customerId === id)?.startedAt ?? null;
const buy = (customerId: string, amountSyp: number, createdAt: Date) =>
  prisma._purchases.push({
    id: `${customerId}-${createdAt.getTime()}-${prisma._purchases.length}`,
    storeId: "s",
    merchantAccountId: "m",
    customerId,
    amountSyp: BigInt(amountSyp),
    createdAt,
  });
const view = async (id: string, now = NOW) => (await status.status(id, now)) as any;

describe("individual membership start date", () => {
  it("existing customers get their earliest eligible invoice, however old", async () => {
    await sync.runOnce(NOW);
    expect(startOf(OLD)).toEqual(daysAgo(200)); // not the 80 SYP invoice before it
    expect(startOf(RECENT)).toEqual(daysAgo(20));
  });

  it("customers without an eligible invoice have none", async () => {
    await sync.runOnce(NOW);
    expect(startOf(SMALL)).toBeNull();
    expect(startOf(NEW)).toBeNull();
    await activate();
    expect((await view(SMALL)).membershipStartDate).toBeNull();
    expect((await view(NEW)).membershipStartDate).toBeNull();
    expect(prisma._starts.rows).toHaveLength(2);
  });

  it("new customers get it after their first eligible purchase, not before", async () => {
    await sync.runOnce(NOW);
    buy(NEW, 100, later(1));
    await sync.runOnce(later(1));
    expect(startOf(NEW)).toBeNull();
    buy(NEW, 101, later(2));
    await sync.runOnce(later(2));
    expect(startOf(NEW)).toEqual(later(2));
    buy(NEW, 5_000, later(3));
    await sync.runOnce(later(3));
    expect(startOf(NEW)).toEqual(later(2));
  });

  it("is stored while the program is off, without computing any level", async () => {
    expect(await sync.runOnce(NOW)).toMatchObject({ live: false, startDates: 2 });
    expect((await admin.config()).program.isEnabled).toBe(false);
    expect(prisma._statuses.rows).toHaveLength(0);
    expect(await sync.runOnce(later(1))).toMatchObject({ startDates: 0 });
  });

  it("the customer's own request stores it without waiting for the worker", async () => {
    await activate();
    expect((await view(RECENT)).membershipStartDate).toBe("2026-11-22");
    expect(startOf(RECENT)).toEqual(daysAgo(20));
  });

  it("never moves: not when the window rolls past it, nor when the threshold changes", async () => {
    await activate();
    await sync.runOnce(NOW);
    expect((await view(RECENT, later(120))).membershipStartDate).toBe("2026-11-22");
    await activate({ eligibleAmountAboveSyp: "1000" }); // 101 SYP no longer eligible
    await sync.runOnce(later(121));
    expect(startOf(RECENT)).toEqual(daysAgo(20));
    expect(prisma.calls.filter((c) => /customerMembershipStart\.(update|delete)/.test(c))).toEqual([]);
  });

  it("invoices before the start never count, even if a lower threshold would make them eligible", async () => {
    await activate();
    expect((await view(RECENT)).metrics).toMatchObject({ purchaseCount: 1, ignoredSmallInvoices: 1 });
    await activate({ eligibleAmountAboveSyp: "50" });
    const after = await view(RECENT);
    // The 70 SYP invoice now counts; the 60 SYP one predates the start.
    expect(after.metrics).toMatchObject({ purchaseCount: 2, purchaseValueSyp: 171, ignoredSmallInvoices: 0 });
    expect(after.membershipStartDate).toBe("2026-11-22");
  });

  it("the simulation uses the stored start dates", async () => {
    await activate();
    await sync.runOnce(NOW);
    const sim = (await admin.createDraft(ADMIN, { eligibleAmountAboveSyp: "50" } as any)).id;
    const result = (await admin.simulate(ADMIN, sim, NOW)) as any;
    // Eligible afterwards: OLD 4 (80 SYP is far before the window), RECENT 2, SMALL 1.
    expect(result.simulationResult.eligibleInvoicesAfter).toBe(7);
  });
});

describe("rolling window and historical records", () => {
  it("levels expire with the 90-day window while the start date and the records stay", async () => {
    await activate();
    await sync.runOnce(NOW);
    expect((await view(OLD)).currentLevel.key).toBe("SILVER");
    const invoices = prisma._purchases.length;

    await sync.runOnce(later(95));
    const after = await view(OLD, later(95));
    expect(after.currentLevel).toBeNull();
    expect(after.metrics).toMatchObject({ purchaseCount: 0, purchaseValueSyp: 0 });
    expect(after.membershipStartDate).toBe("2026-05-26");
    expect(prisma._purchases).toHaveLength(invoices);
    expect(prisma._history.rows.filter((r) => r.customerId === OLD).map((r) => [r.fromLevelKey, r.toLevelKey])).toEqual([
      [null, "SILVER"],
      ["SILVER", null],
    ]);
  });

  it("an old start date does not bring invoices older than 90 days back into the level", async () => {
    await activate();
    const s = await view(OLD);
    expect(s.metrics).toMatchObject({ purchaseCount: 4, purchaseValueSyp: 24_000 });
    expect(s.window.countsFrom).toBe(startOfBusinessDay(parseCalendarDate("2026-09-14")!).toISOString());
  });

  it("admin customer details show the date before it is stored, without storing it", async () => {
    const details = await admin.customerDetails(OLD, NOW);
    expect(details.membershipStartDate).toBe("2026-05-26");
    expect(prisma._starts.rows).toHaveLength(0);
  });
});

describe("membership start migration", () => {
  const sql = readFileSync(
    join(__dirname, "..", "prisma", "migrations", "20261212150000_membership_start", "migration.sql"),
    "utf8",
  )
    .split("\n")
    .filter((line) => !line.trim().startsWith("--"))
    .join("\n");

  it("only creates its own table and foreign key", () => {
    expect([...sql.matchAll(/CREATE TABLE "(\w+)"/g)].map((m) => m[1])).toEqual(["CustomerMembershipStart"]);
    expect([...sql.matchAll(/ALTER TABLE "(\w+)"/g)].map((m) => m[1])).toEqual(["CustomerMembershipStart"]);
    expect(sql).not.toMatch(/\b(DROP|TRUNCATE|RENAME|INSERT)\b|\bDELETE\b(?! CASCADE)|\bUPDATE\b(?! CASCADE)/i);
  });
});
