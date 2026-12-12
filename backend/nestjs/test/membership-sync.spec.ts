import { readFileSync } from "node:fs";
import { join } from "node:path";
import { parseCalendarDate, startOfBusinessDay } from "../src/offers/offer-dates";
import { MembershipAdminService } from "../src/membership/membership-admin.service";
import { MembershipProgramService } from "../src/membership/membership-program.service";
import { MembershipStatusService } from "../src/membership/membership-status.service";
import { MembershipSyncService } from "../src/membership/membership-sync.service";
import { createFakeMembershipPrisma, FakeMembershipPrisma } from "./support/fake-membership-prisma";

const DAY = 86_400_000;
const NOW = new Date(startOfBusinessDay(parseCalendarDate("2026-12-12")!).getTime() + 15 * 3_600_000);
const later = (ms: number) => new Date(NOW.getTime() + ms);
const daysAgo = (days: number) => later(-days * DAY);
const ADMIN = "00000000-0000-4000-8000-00000000000a";
const C1 = "c1c1c1c1-0000-4000-8000-000000000001"; // SILVER
const C2 = "c2c2c2c2-0000-4000-8000-000000000002"; // one purchase
const C3 = "c3c3c3c3-0000-4000-8000-000000000003"; // no purchases

let prisma: FakeMembershipPrisma;
let status: MembershipStatusService;
let admin: MembershipAdminService;
let sync: MembershipSyncService;

beforeEach(() => {
  prisma = createFakeMembershipPrisma({
    customers: [C1, C2, C3].map((userId) => ({ userId })),
    purchases: [
      ...[1, 2, 8, 9].map((d) => ({ customerId: C1, amountSyp: 6_000, createdAt: daysAgo(d) })),
      { customerId: C2, amountSyp: 5_000, createdAt: daysAgo(10) },
    ],
  });
  const program = new MembershipProgramService(prisma as any);
  status = new MembershipStatusService(prisma as any, program);
  admin = new MembershipAdminService(prisma as any, program);
  sync = new MembershipSyncService(prisma as any, program, status);
});

async function activate(referenceValueSyp: string, now = NOW) {
  const draft = await admin.createDraft(ADMIN, { referenceValueSyp } as any);
  const sim = await admin.simulate(ADMIN, draft.id, now);
  await admin.activate(
    ADMIN,
    draft.id,
    { confirm: true, simulationId: sim.simulationId!, rulesFingerprint: sim.rulesFingerprint },
    now,
  );
}

const levelOf = (id: string) => prisma._statuses.rows.find((r) => r.customerId === id)?.levelKey;
const historyOf = (id: string) => prisma._history.rows.filter((r) => r.customerId === id);
const addPurchases = (customerId: string, count: number, createdAt: Date) => {
  for (let i = 0; i < count; i++) {
    prisma._purchases.push({ id: `${customerId}-${createdAt.getTime()}-${i}`, storeId: "s", merchantAccountId: "m", customerId, amountSyp: 6_000n, createdAt });
  }
};

describe("membership synchronization", () => {
  it("does nothing while the program is off", async () => {
    expect(await sync.runOnce(NOW)).toMatchObject({ live: false, swept: 0 });
    expect(prisma._statuses.rows).toHaveLength(0);
    expect(prisma._syncState.rows).toHaveLength(0);
  });

  it("records every customer without anyone opening the screen", async () => {
    await activate("10000");
    expect(await sync.runOnce(NOW)).toMatchObject({ live: true, swept: 3, sweepCompleted: true, failures: 0 });
    expect([C1, C2, C3].map(levelOf)).toEqual(["SILVER", null, null]);
    expect(historyOf(C1)).toHaveLength(1);
    expect(prisma._history.rows).toHaveLength(1);
  });

  it("repeating and overlapping runs never duplicate history", async () => {
    await activate("10000");
    await Promise.all([sync.runOnce(NOW), sync.runOnce(NOW), status.status(C1, NOW)]);
    await sync.runOnce(later(60_000));
    await status.status(C1, later(120_000));
    expect(historyOf(C1)).toHaveLength(1);
    expect(prisma._statuses.rows).toHaveLength(3);
  });

  it("is resumable: a new instance continues the sweep from the stored cursor", async () => {
    await activate("10000");
    expect(await sync.runOnce(NOW, { batchSize: 1, maxBatches: 1 })).toMatchObject({ swept: 1, sweepCompleted: false });
    expect(prisma._syncState.rows[0].sweepAfterCustomerId).toBe(C1);

    const program = new MembershipProgramService(prisma as any);
    const restarted = new MembershipSyncService(prisma as any, program, new MembershipStatusService(prisma as any, program));
    expect(await restarted.runOnce(later(60_000), { batchSize: 1 })).toMatchObject({ swept: 2, sweepCompleted: true });
    expect(prisma._statuses.rows.map((r) => r.customerId).sort()).toEqual([C1, C2, C3]);
  });

  it("picks up new purchases after the day's sweep is complete", async () => {
    await activate("10000");
    await sync.runOnce(NOW);
    addPurchases(C2, 3, later(30_000));
    const report = await sync.runOnce(later(60_000));
    expect(report).toMatchObject({ fromPurchases: expect.any(Number), swept: 0, sweepCompleted: true });
    expect(levelOf(C2)).toBe("SILVER");
    expect(historyOf(C2)).toEqual([expect.objectContaining({ fromLevelKey: null, toLevelKey: "SILVER" })]);
  });

  it("catches up on purchases made while the API was stopped", async () => {
    await activate("10000");
    await sync.runOnce(NOW);
    addPurchases(C2, 3, later(60_000));
    // Three hours later, same day: far beyond the overlap, found via the cursor.
    await sync.runOnce(later(3 * 3_600_000));
    expect(levelOf(C2)).toBe("SILVER");
  });

  it("records the downgrade when purchases leave the 90-day window", async () => {
    await activate("10000");
    await sync.runOnce(NOW);
    await sync.runOnce(later(85 * DAY));
    expect(levelOf(C1)).toBeNull();
    expect(historyOf(C1).map((h) => [h.fromLevelKey, h.toLevelKey])).toEqual([
      [null, "SILVER"],
      ["SILVER", null],
    ]);
  });

  it("sweeps again after a rules change", async () => {
    await activate("10000");
    await sync.runOnce(NOW);
    await activate("100000", later(60_000));
    expect(await sync.runOnce(later(120_000))).toMatchObject({ swept: 3, sweepCompleted: true });
    expect(levelOf(C1)).toBeNull();
    expect(historyOf(C1)[1]).toMatchObject({ fromLevelKey: "SILVER", toLevelKey: null, reason: "RULES_CHANGE" });
  });

  it("an older rules version or an earlier instant never overwrites a newer record", async () => {
    await activate("10000");
    await sync.runOnce(later(60_000));
    const stored = prisma._statuses.rows.find((r) => r.customerId === C1)!;
    // An evaluation "from the past" that would find no level.
    await status.status(C1, daysAgo(60));
    expect(stored.levelKey).toBe("SILVER");
    expect(historyOf(C1)).toHaveLength(1);
  });

  it("an evaluation made from older purchases cannot undo a newer result", async () => {
    await activate("10000");
    await sync.runOnce(NOW);
    const find = prisma.loyaltyTransaction.findMany as unknown as jest.Mock;
    const real = find.getMockImplementation()!;
    let release!: () => void;
    const gate = new Promise<void>((resolve) => (release = resolve));
    // Request A reads C2's purchases, then stalls.
    find.mockImplementationOnce(async (args: unknown) => {
      const rows = await real(args);
      await gate;
      return rows;
    });
    const slow = status.status(C2, later(60_000));
    await new Promise((resolve) => setImmediate(resolve));
    addPurchases(C2, 3, later(30_000));
    await sync.runOnce(later(60_000));
    release();
    await slow;
    expect(levelOf(C2)).toBe("SILVER");
    expect(historyOf(C2)).toHaveLength(1);
  });

  it("a failing customer is retried and does not block the others", async () => {
    await activate("10000");
    const real = status.sync.bind(status);
    const spy = jest.spyOn(status, "sync").mockImplementation(async (id, snapshot, now) => {
      if (id === C1) throw new Error("boom");
      return real(id, snapshot, now);
    });
    expect(await sync.runOnce(NOW)).toMatchObject({ sweepCompleted: false, swept: 2 });
    expect(levelOf(C2)).toBeNull();
    spy.mockRestore();
    expect(await sync.runOnce(later(60_000))).toMatchObject({ sweepCompleted: true, swept: 3, failures: 0 });
    expect(levelOf(C1)).toBe("SILVER");
  });

  it("never writes purchase data or fraud flags", async () => {
    await activate("10000");
    await sync.runOnce(NOW);
    expect(prisma.purchasesUnchanged()).toBe(true);
    expect(prisma.calls.filter((c) => c.startsWith("loyaltyFraudFlag."))).toEqual([]);
  });
});

describe("synchronization schedule", () => {
  const MINUTE = 60_000;
  const at = (minutes: number) => NOW.getTime() + minutes * MINUTE;
  let program: MembershipProgramService;
  let runs: jest.SpyInstance;

  beforeEach(() => {
    jest.useFakeTimers({ now: NOW });
    program = new MembershipProgramService(prisma as any);
    admin = new MembershipAdminService(prisma as any, program);
    sync = new MembershipSyncService(prisma as any, program, new MembershipStatusService(prisma as any, program));
    runs = jest.spyOn(sync, "runOnce");
  });

  afterEach(() => {
    sync.onModuleDestroy();
    jest.useRealTimers();
  });

  const minutes = (n: number) => jest.advanceTimersByTimeAsync(n * MINUTE);

  it("runs one minute after startup, then hourly while the program is off", async () => {
    sync.onApplicationBootstrap();
    await minutes(1);
    expect(runs).toHaveBeenCalledTimes(1);
    await minutes(59);
    expect(runs).toHaveBeenCalledTimes(1);
    await minutes(1);
    expect(runs).toHaveBeenCalledTimes(2);
    await minutes(60);
    expect(runs).toHaveBeenCalledTimes(3);
  });

  it("notices activation within a minute, then runs every 15 minutes", async () => {
    sync.onApplicationBootstrap();
    await minutes(10);
    await activate("10000", new Date());
    await minutes(1);
    expect(runs).toHaveBeenCalledTimes(2);
    expect(historyOf(C1)).toHaveLength(1);
    await minutes(14);
    expect(runs).toHaveBeenCalledTimes(2);
    await minutes(1);
    expect(runs).toHaveBeenCalledTimes(3);
  });

  it("an admin change during a run is not lost", async () => {
    runs.mockImplementationOnce(async () => {
      program.invalidate();
      return { live: false } as any;
    });
    program.onChange(() => ((sync as any).nextRunAt = 0));
    await sync.tick(at(0));
    await sync.tick(at(1));
    expect(runs).toHaveBeenCalledTimes(2);
  });

  it("retries a failed run after 15 minutes, not every minute", async () => {
    runs.mockRejectedValueOnce(new Error("database unreachable"));
    jest.spyOn((sync as any).logger, "warn").mockImplementation(() => undefined);
    await sync.tick(at(0));
    await sync.tick(at(1));
    await sync.tick(at(14));
    expect(runs).toHaveBeenCalledTimes(1);
    await sync.tick(at(15));
    expect(runs).toHaveBeenCalledTimes(2);
  });
});

describe("sync state migration", () => {
  const sql = readFileSync(
    join(__dirname, "..", "prisma", "migrations", "20261212140000_loyalty_sync_state", "migration.sql"),
    "utf8",
  )
    .split("\n")
    .filter((line) => !line.trim().startsWith("--"))
    .join("\n");

  it("only creates the one new table", () => {
    expect([...sql.matchAll(/CREATE TABLE "(\w+)"/g)].map((m) => m[1])).toEqual(["LoyaltySyncState"]);
    expect(sql).not.toMatch(/\b(DROP|ALTER|DELETE|UPDATE|TRUNCATE|RENAME|INSERT)\b/i);
  });
});
