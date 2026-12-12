import { ConfigService } from "@nestjs/config";
import { JwtService } from "@nestjs/jwt";
import { PrismaClient } from "@prisma/client";
import { randomUUID } from "node:crypto";
import { MembershipAdminService } from "../../src/membership/membership-admin.service";
import { MembershipProgramService } from "../../src/membership/membership-program.service";
import { MembershipStatusService } from "../../src/membership/membership-status.service";
import { MembershipSyncService } from "../../src/membership/membership-sync.service";
import { MerchantService } from "../../src/merchant/merchant.service";

/**
 * Membership levels against REAL PostgreSQL.
 *
 * Skipped unless INTEGRATION_DB_NAME is set and DATABASE_URL points at that
 * disposable database on 127.0.0.1:55433. EVERY TABLE IN IT IS EMPTIED.
 *
 *   docker compose -f docker-compose.loyalty-it.yml up -d --wait
 *   export INTEGRATION_DB_NAME=yallacash_loyalty_it
 *   (set DATABASE_URL to user loyalty_it, no password, on 127.0.0.1:55433,
 *    database yallacash_loyalty_it)
 *   npx prisma migrate deploy
 *   npx jest test/integration/membership.pg.spec.ts
 */
function isolatedDatabase(): boolean {
  const name = process.env.INTEGRATION_DB_NAME;
  const raw = process.env.DATABASE_URL;
  if (!name || !raw || !/^yallacash_loyalty_it/.test(name)) return false;
  const url = new URL(raw);
  const ok = url.hostname === "127.0.0.1" && url.port === "55433" && url.pathname.slice(1) === name;
  if (!ok) throw new Error("Refusing to run: DATABASE_URL is not the disposable test database.");
  return true;
}

const describePg = isolatedDatabase() ? describe : describe.skip;
jest.setTimeout(120_000);

const DAY = 86_400_000;
const B = 10_000;
const QR_SECRET = "it-qr-secret-not-real-0123456789abcdef";

describePg("membership levels against real PostgreSQL", () => {
  const prisma = new PrismaClient();
  /** A second client stands in for a second API instance. */
  const prisma2 = new PrismaClient();
  const jwt = new JwtService();
  const config = { getOrThrow: () => QR_SECRET, get: () => undefined } as unknown as ConfigService;
  const merchants = new MerchantService(prisma as never, jwt, config);

  const build = (client: unknown) => {
    const program = new MembershipProgramService(client as never);
    const status = new MembershipStatusService(client as never, program);
    return {
      program,
      status,
      admin: new MembershipAdminService(client as never, program),
      sync: new MembershipSyncService(client as never, program, status),
    };
  };
  let api: ReturnType<typeof build>;
  let adminId: string;
  let storeId: string;
  let merchantUserId: string;
  let merchantAccountId: string;

  const ago = (days: number) => new Date(Date.now() - days * DAY);
  const inDays = (days: number) => new Date(Date.now() + days * DAY);

  async function customer(name = "c"): Promise<string> {
    const user = await prisma.user.create({
      data: {
        role: "CUSTOMER",
        phone: `+9639${Math.floor(10_000_000 + Math.random() * 89_999_999)}`,
        customer: { create: { name, governorate: "x" } },
      },
    });
    return user.id;
  }

  async function buy(customerId: string, daysAgo: number[], amountSyp: number) {
    await prisma.loyaltyTransaction.createMany({
      data: daysAgo.map((d) => ({
        storeId,
        customerId,
        merchantAccountId,
        amountSyp: BigInt(amountSyp),
        commissionRateSnapshot: 10,
        commissionAmountSyp: 0n,
        platformRevenueSyp: 0n,
        customerShareSyp: 0n,
        pointValueSypSnapshot: 1,
        customerPointsEarned: 0n,
        idempotencyKey: randomUUID(),
        createdAt: ago(d),
      })),
    });
  }

  /** [count] days-ago values covering [weeks] separate activity blocks. */
  const spread = (count: number, weeks: number) => Array.from({ length: count }, (_, i) => (i % weeks) * 7 + 1);

  const levelOf = async (id: string) =>
    (await prisma.customerLoyaltyStatus.findUnique({ where: { customerId: id } }))?.levelKey ?? null;
  const historyOf = async (id: string) =>
    (await prisma.loyaltyLevelHistory.findMany({ where: { customerId: id }, orderBy: { createdAt: "asc" } })).map(
      (h) => `${h.fromLevelKey ?? "-"}>${h.toLevelKey ?? "-"}:${h.reason}`,
    );

  async function draftAndSimulate(referenceValueSyp: number) {
    const draft = await api.admin.createDraft(adminId, {
      referenceValueSyp: String(referenceValueSyp),
    } as never);
    const sim = await api.admin.simulate(adminId, draft.id);
    const dto = { confirm: true, simulationId: sim.simulationId!, rulesFingerprint: sim.rulesFingerprint };
    return { id: draft.id, sim, dto };
  }

  async function activate(referenceValueSyp = B) {
    const { id, dto } = await draftAndSimulate(referenceValueSyp);
    await api.admin.activate(adminId, id, dto);
  }

  beforeAll(async () => {
    const [{ db }] = await prisma.$queryRaw<{ db: string }[]>`SELECT current_database() AS db`;
    if (db !== process.env.INTEGRATION_DB_NAME) throw new Error(`connected to ${db}`);
  });
  afterAll(async () => {
    await prisma.$disconnect();
    await prisma2.$disconnect();
  });

  beforeEach(async () => {
    await prisma.$executeRawUnsafe(
      'TRUNCATE "User", "Governorate", "PlatformSettings", "LoyaltyProgram", "LoyaltyLevel", ' +
        '"LoyaltyAuditLog", "LoyaltyRuleChange", "LoyaltySyncState" CASCADE',
    );
    api = build(prisma);
    await prisma.platformSettings.create({ data: { id: 1, pointValueSyp: 1 } });
    const governorate = await prisma.governorate.create({ data: { nameAr: "محافظة اختبار", isActive: true } });
    storeId = (
      await prisma.store.create({
        data: { name: "متجر", category: "c", city: "x", commissionRate: 10, governorateId: governorate.id },
      })
    ).id;
    const merchant = await prisma.user.create({
      data: { role: "MERCHANT", email: "m@it.local", merchantAccount: { create: { storeId } } },
      include: { merchantAccount: true },
    });
    merchantUserId = merchant.id;
    merchantAccountId = merchant.merchantAccount!.id;
    adminId = (await prisma.user.create({ data: { role: "ADMIN", email: "a@it.local" } })).id;
  });

  const invoice = (customerId: string, amountSyp: number, idempotencyKey: string = randomUUID()) =>
    merchants.registerInvoice(merchantUserId, {
      customerQrPayload: `yallacash://customer?token=${jwt.sign(
        { sub: customerId },
        { secret: QR_SECRET, audience: "merchant-scan", expiresIn: 120 },
      )}`,
      amountSyp,
      idempotencyKey,
    });

  it("a new program row is off and already holds the approved thresholds", async () => {
    const config = await api.admin.config();
    expect(config.program).toMatchObject({ isEnabled: false, referenceValueSyp: "160000" });
    expect(config.live).toBe(false);
    expect(config.levels.map((l) => l.minPurchaseValueSyp)).toEqual(["320000", "800000", "1600000", "3200000"]);
    expect((await prisma.loyaltyProgram.findUniqueOrThrow({ where: { id: 1 } })).referenceValueSyp).toBe(160_000n);
  });

  it("starts switched off and records nothing until an admin activates", async () => {
    const id = await customer();
    await buy(id, spread(4, 2), 6_000);
    expect(await api.sync.runOnce()).toMatchObject({ live: false });
    expect(await api.status.status(id)).toEqual({ enabled: false });
    expect(await prisma.customerLoyaltyStatus.count()).toBe(0);
  });

  const startOf = async (id: string) =>
    (await prisma.customerMembershipStart.findUnique({ where: { customerId: id } }))?.startedAt ?? null;
  const earliestEligible = async (id: string) =>
    (
      await prisma.loyaltyTransaction.findFirst({
        where: { customerId: id, amountSyp: { gt: 100n } },
        orderBy: { createdAt: "asc" },
      })
    )?.createdAt ?? null;

  it("backfills existing customers from their earliest eligible invoice, with the program off", async () => {
    const existing = await customer();
    await buy(existing, [220], 100);
    await buy(existing, [200, 3], 6_000);
    const smallOnly = await customer();
    await buy(smallOnly, [5], 100);
    await customer(); // never bought
    expect(await api.sync.runOnce()).toMatchObject({ live: false, startDates: 1 });
    expect(await startOf(existing)).toEqual(await earliestEligible(existing));
    expect(await prisma.customerMembershipStart.count()).toBe(1);
    expect(await prisma.customerLoyaltyStatus.count()).toBe(0);
    expect(await api.sync.runOnce()).toMatchObject({ startDates: 0 });
  });

  it("starts a new customer at their first eligible merchant invoice and never moves it", async () => {
    const id = await customer();
    await invoice(id, 100);
    await api.sync.runOnce();
    expect(await startOf(id)).toBeNull();
    await invoice(id, 101);
    await api.sync.runOnce();
    const first = await startOf(id);
    expect(first).toEqual(await earliestEligible(id));
    await invoice(id, 9_000);
    await activate();
    await api.sync.runOnce(inDays(95)); // every invoice has left the window
    expect(await startOf(id)).toEqual(first);
    expect(((await api.status.status(id, inDays(95))) as any).metrics.purchaseCount).toBe(0);
  });

  it("stores one start date when several requests arrive together", async () => {
    const ids: string[] = [];
    for (let i = 0; i < 5; i++) {
      ids.push(await customer());
      await buy(ids[i], [30, 2], 6_000);
    }
    await activate();
    const other = build(prisma2);
    const results = await Promise.all(
      ids.flatMap((id) => [api.status.status(id), other.status.status(id), api.status.status(id)]),
    );
    await Promise.all([api.sync.runOnce(), other.sync.runOnce()]);
    expect(await prisma.customerMembershipStart.count()).toBe(5);
    expect(new Set(results.map((r: any) => r.membershipStartDate)).size).toBe(1);
    for (const id of ids) expect(await startOf(id)).toEqual(await earliestEligible(id));
  });

  it("calculates all four levels at their exact targets", async () => {
    const targets = [
      ["SILVER", 4, 2, 2],
      ["GOLD", 8, 4, 5],
      ["PLATINUM", 15, 8, 10],
      ["DIAMOND", 25, 10, 20],
    ] as const;
    const ids: string[] = [];
    for (const [key, count, weeks, multiplier] of targets) {
      const id = await customer(key);
      await buy(id, spread(count, weeks), Math.ceil((multiplier * B) / count));
      await buy(id, [1], 100); // never eligible
      ids.push(id);
    }
    await activate();
    for (let i = 0; i < targets.length; i++) {
      const status = (await api.status.status(ids[i])) as any;
      expect(status.currentLevel.key).toBe(targets[i][0]);
      expect(status.metrics).toMatchObject({ purchaseCount: targets[i][1], activeWeeks: targets[i][2], ignoredSmallInvoices: 1 });
    }
  });

  it("simulates and activates exactly once, even when two admins click together", async () => {
    const id = await customer();
    await buy(id, spread(4, 2), 6_000);
    const { id: changeId, sim, dto } = await draftAndSimulate(B);
    expect(sim).toMatchObject({ status: "SIMULATED" });
    expect((sim as any).simulationResult).toMatchObject({ gaining: 1, losing: 0, distributionAfter: { SILVER: 1 } });
    const other = build(prisma2);
    const results = await Promise.allSettled([
      api.admin.activate(adminId, changeId, dto),
      other.admin.activate(adminId, changeId, dto),
    ]);
    expect(results.filter((r) => r.status === "fulfilled")).toHaveLength(1);
    expect((await prisma.loyaltyProgram.findUniqueOrThrow({ where: { id: 1 } })).rulesVersion).toBe(1);
  });

  it("records every customer in resumable batches, without anyone opening the screen", async () => {
    const ids: string[] = [];
    for (let i = 0; i < 7; i++) {
      ids.push(await customer());
      if (i % 2 === 0) await buy(ids[i], spread(4, 2), 6_000);
    }
    await activate();
    const first = await api.sync.runOnce(new Date(), { batchSize: 2, maxBatches: 1 });
    expect(first).toMatchObject({ swept: 2, sweepCompleted: false, failures: 0 });
    const restarted = build(prisma2);
    const second = await restarted.sync.runOnce(new Date(), { batchSize: 2 });
    expect(second).toMatchObject({ swept: 5, sweepCompleted: true, failures: 0 });
    expect(await prisma.customerLoyaltyStatus.count()).toBe(7);
    expect(await prisma.customerLoyaltyStatus.count({ where: { levelKey: "SILVER" } })).toBe(4);
    expect(await prisma.loyaltyLevelHistory.count()).toBe(4);
  });

  it("writes each level change once under concurrent calls from two instances", async () => {
    const ids: string[] = [];
    for (let i = 0; i < 5; i++) {
      ids.push(await customer());
      // Their first purchase (47 days ago) predates everything added below.
      await buy(ids[i], [47, 40, 8, 1], 6_000);
    }
    await activate();
    const other = build(prisma2);
    await Promise.all([
      api.sync.runOnce(),
      other.sync.runOnce(),
      ...ids.flatMap((id) => [api.status.status(id), other.status.status(id), api.status.status(id)]),
    ]);
    for (const id of ids) expect(await historyOf(id)).toEqual(["->SILVER:EVALUATION"]);

    // The same again for an upgrade of an existing row.
    for (const id of ids) await buy(id, [1, 8, 15, 22], 7_000);
    await Promise.all(ids.flatMap((id) => [api.status.status(id), other.status.status(id), api.status.status(id)]));
    for (const id of ids) expect(await historyOf(id)).toEqual(["->SILVER:EVALUATION", "SILVER>GOLD:EVALUATION"]);
  });

  it("baseline: simultaneous invoices for one customer with no membership activity", async () => {
    const id = await customer();
    const settled = await Promise.allSettled(Array.from({ length: 6 }, () => invoice(id, 6_000)));
    const rejected = settled.filter((r): r is PromiseRejectedResult => r.status === "rejected");
    console.log(
      `baseline (program off): ${6 - rejected.length} accepted, ${rejected.length} rejected, codes ` +
        [...new Set(rejected.map((r) => r.reason?.code ?? r.reason?.name))].join(","),
    );
    expect(await prisma.loyaltyTransaction.count()).toBe(6 - rejected.length);
  });

  it("concurrent purchases through the real merchant service are all reflected once", async () => {
    const id = await customer();
    await activate();
    await api.sync.runOnce();
    const keys = Array.from({ length: 6 }, () => randomUUID());
    const [settled] = await Promise.all([
      Promise.allSettled(keys.map((key) => invoice(id, 6_000, key))),
      api.sync.runOnce(),
      build(prisma2).status.status(id),
    ]);
    const accepted = settled.filter((r) => r.status === "fulfilled").length;
    // The merchant flow runs Serializable: simultaneous invoices for one
    // customer can be rejected. The merchant app shows an error and reuses the
    // same key when the merchant confirms again.
    console.log(`concurrent invoices: ${accepted} accepted, ${keys.length - accepted} rejected on the first attempt`);
    for (const [i, result] of settled.entries()) if (result.status === "rejected") await invoice(id, 6_000, keys[i]);

    expect(await prisma.loyaltyTransaction.count({ where: { customerId: id } })).toBe(6);
    await api.sync.runOnce();
    const stored = await prisma.customerLoyaltyStatus.findUniqueOrThrow({ where: { customerId: id } });
    const status = (await api.status.status(id)) as any;
    expect(status.metrics.purchaseCount).toBe(6);
    expect(stored.levelKey).toBeNull(); // all on one day: a single active week
    const profile = await prisma.customerProfile.findUniqueOrThrow({ where: { userId: id } });
    const ledger = await prisma.pointsLedgerEntry.aggregate({ where: { customerId: id }, _sum: { pointsDelta: true } });
    expect(profile.pointsBalance).toBe(ledger._sum.pointsDelta);
  });

  it("a replayed invoice is one purchase, and the sync picks up real invoices by itself", async () => {
    const id = await customer();
    await buy(id, [8, 9, 10], 6_000);
    await activate();
    await api.sync.runOnce();
    expect(await levelOf(id)).toBeNull();
    const key = randomUUID();
    await invoice(id, 6_000, key);
    await invoice(id, 6_000, key);
    await Promise.allSettled([invoice(id, 6_000, key), invoice(id, 6_000, key)]);
    expect(await prisma.loyaltyTransaction.count({ where: { customerId: id } })).toBe(4);
    expect(await api.sync.runOnce()).toMatchObject({ fromPurchases: 1, sweepCompleted: true });
    expect(await levelOf(id)).toBe("SILVER");
    expect(await historyOf(id)).toEqual(["->SILVER:EVALUATION"]);
  });

  it("upgrades, then downgrades as purchases leave the 90-day window", async () => {
    const id = await customer();
    await buy(id, [40, 47, 54, 61], 6_000);
    await activate();
    await api.sync.runOnce();
    // Back-dated rows cannot come from the merchant flow (it stamps "now"), so
    // they are picked up by the next day's sweep.
    await buy(id, [1, 8, 15, 22], 7_000);
    await api.sync.runOnce(inDays(1));
    expect(await levelOf(id)).toBe("GOLD");
    await api.sync.runOnce(inDays(35)); // the four older purchases have left
    expect(await levelOf(id)).toBe("SILVER");
    await api.sync.runOnce(inDays(95)); // all have left
    expect(await levelOf(id)).toBeNull();
    expect(await historyOf(id)).toEqual([
      "->SILVER:EVALUATION",
      "SILVER>GOLD:EVALUATION",
      "GOLD>SILVER:EVALUATION",
      "SILVER>-:EVALUATION",
    ]);
    const history = await api.status.history(id);
    expect(history.items.map((h: any) => h.direction)).toEqual(["DOWN", "DOWN", "UP", "UP"]);
  });

  it("re-levels everyone after a rules change and audits it", async () => {
    const id = await customer();
    await buy(id, spread(4, 2), 6_000);
    await activate();
    await api.sync.runOnce();
    await activate(100_000);
    expect(await api.sync.runOnce()).toMatchObject({ swept: 1, sweepCompleted: true });
    expect(await historyOf(id)).toEqual(["->SILVER:EVALUATION", "SILVER>-:RULES_CHANGE"]);
    expect(await prisma.loyaltyAuditLog.count()).toBeGreaterThanOrEqual(6);
  });

  it("a request holding older purchases cannot undo a newer result", async () => {
    const id = await customer();
    await buy(id, [8, 9, 10], 6_000);
    await activate();
    await api.sync.runOnce();
    let release!: () => void;
    let reached!: () => void;
    const gate = new Promise<void>((resolve) => (release = resolve));
    const read = new Promise<void>((resolve) => (reached = resolve));
    const stale = build({
      loyaltyProgram: prisma2.loyaltyProgram,
      loyaltyLevel: prisma2.loyaltyLevel,
      loyaltyBenefit: prisma2.loyaltyBenefit,
      customerLoyaltyStatus: prisma2.customerLoyaltyStatus,
      customerMembershipStart: prisma2.customerMembershipStart,
      $transaction: prisma2.$transaction.bind(prisma2),
      loyaltyTransaction: {
        findFirst: (args: any) => prisma2.loyaltyTransaction.findFirst(args),
        findMany: async (args: any) => {
          const rows = await prisma2.loyaltyTransaction.findMany(args);
          reached();
          await gate;
          return rows;
        },
      },
    });
    const slow = stale.status.status(id);
    await read;
    await invoice(id, 6_000);
    await api.sync.runOnce();
    release();
    await slow;
    expect(await levelOf(id)).toBe("SILVER");
    expect(await historyOf(id)).toEqual(["->SILVER:EVALUATION"]);
  });
});
