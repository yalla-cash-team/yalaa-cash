import { ConflictException } from "@nestjs/common";
import { ConfigService } from "@nestjs/config";
import { JwtService } from "@nestjs/jwt";
import { PrismaClient } from "@prisma/client";
import { randomUUID } from "node:crypto";
import { LoyaltyCalculator } from "../../src/loyalty/loyalty-calculator";
import { invoiceContention, MerchantController } from "../../src/merchant/merchant.controller";
import { MerchantService } from "../../src/merchant/merchant.service";

/**
 * Simultaneous invoices against REAL PostgreSQL, through the merchant
 * controller (with its retry) and the unchanged service. Small tables, which
 * is the worst case for serialization conflicts.
 *
 * Skipped unless INTEGRATION_DB_NAME is set and DATABASE_URL points at that
 * disposable database on 127.0.0.1:55433. EVERY TABLE IN IT IS EMPTIED. Both
 * suites share the database, so run them one at a time:
 *
 *   npx jest --runInBand test/integration
 *
 * (see membership.pg.spec.ts for starting the database).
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

const failureCodes = (results: PromiseSettledResult<unknown>[]) => {
  const codes = results.flatMap((r) => (r.status === "rejected" ? [r.reason?.code ?? r.reason?.name] : []));
  return codes.length ? `, failed with ${[...new Set(codes)]}` : "";
};
const QR_SECRET = "it-qr-secret-not-real-0123456789abcdef";
const POINT_VALUE = "3.5000";
const RATE = 7;
const BURSTS = [6, 20, 50];

describePg("simultaneous invoices against real PostgreSQL", () => {
  const prisma = new PrismaClient();
  const jwt = new JwtService();
  const config = { getOrThrow: () => QR_SECRET, get: () => undefined } as unknown as ConfigService;
  const service = new MerchantService(prisma as never, jwt, config);
  let serviceCalls = 0;
  const controller = new MerchantController({
    registerInvoice: (userId: string, dto: any) => {
      serviceCalls++;
      return service.registerInvoice(userId, dto);
    },
  } as unknown as MerchantService);

  let merchants: string[];
  let phone = 0;

  beforeAll(async () => {
    const [{ db }] = await prisma.$queryRaw<{ db: string }[]>`SELECT current_database() AS db`;
    if (db !== process.env.INTEGRATION_DB_NAME) throw new Error(`connected to ${db}`);
  });
  afterAll(() => prisma.$disconnect());

  beforeEach(async () => {
    await prisma.$executeRawUnsafe('TRUNCATE "User", "Governorate", "Store", "PlatformSettings" CASCADE');
    serviceCalls = 0;
    await prisma.platformSettings.create({ data: { id: 1, pointValueSyp: POINT_VALUE } });
    const governorate = await prisma.governorate.create({ data: { nameAr: "محافظة اختبار", isActive: true } });
    merchants = [];
    for (let i = 0; i < 4; i++) {
      const store = await prisma.store.create({
        data: { name: `s${i}`, category: `c${i}`, city: "x", commissionRate: RATE, governorateId: governorate.id },
      });
      const user = await prisma.user.create({
        data: { role: "MERCHANT", email: `m${i}@it.local`, merchantAccount: { create: { storeId: store.id } } },
      });
      merchants.push(user.id);
    }
  });

  async function customer(): Promise<string> {
    const user = await prisma.user.create({
      data: {
        role: "CUSTOMER",
        phone: `+9639${10_000_000 + phone++}`,
        customer: { create: { name: "c", governorate: "x" } },
      },
    });
    return user.id;
  }

  const submit = (customerId: string, amountSyp: number, idempotencyKey: string, merchant = merchants[0]) =>
    controller.registerInvoice({ id: merchant, role: "MERCHANT" } as never, {
      customerQrPayload: `yallacash://customer?token=${jwt.sign(
        { sub: customerId },
        { secret: QR_SECRET, audience: "merchant-scan", expiresIn: 120 },
      )}`,
      amountSyp,
      idempotencyKey,
    });

  /** What registering these amounts one after another would give. */
  function sequential(amounts: number[]) {
    let points = 0;
    let remainder: any = 0;
    for (const amountSyp of amounts) {
      const c = LoyaltyCalculator.calculate({
        invoiceAmountSyp: amountSyp,
        commissionRate: RATE,
        pointValueSyp: POINT_VALUE as never,
        carriedRemainderSyp: remainder,
      });
      points += c.customerPoints;
      remainder = c.customerRemainderSyp;
    }
    return { points: BigInt(points), remainder: String(remainder) };
  }

  /** One row per accepted invoice, one ledger entry per row, balance = ledger. */
  async function expectBooks(customerId: string, amounts: number[]) {
    const rows = await prisma.loyaltyTransaction.findMany({ where: { customerId }, include: { pointsLedger: true } });
    expect(rows.map((r) => Number(r.amountSyp)).sort((a, b) => a - b)).toEqual([...amounts].sort((a, b) => a - b));
    expect(rows.every((r) => r.pointsLedger.length === 1)).toBe(true);
    const ledger = await prisma.pointsLedgerEntry.findMany({ where: { customerId } });
    const profile = await prisma.customerProfile.findUniqueOrThrow({ where: { userId: customerId } });
    expect(ledger).toHaveLength(amounts.length);
    expect(ledger.reduce((sum, e) => sum + e.pointsDelta, 0n)).toBe(profile.pointsBalance);
    // Equal amounts, so the order of acceptance cannot change the totals.
    const expected = sequential(amounts);
    expect(profile.pointsBalance).toBe(expected.points);
    expect(Number(profile.pointRemainderSyp)).toBeCloseTo(Number(expected.remainder), 4);
  }

  it.each(BURSTS)("%i invoices at once for ONE customer are each recorded and rewarded once", async (size) => {
    const id = await customer();
    const results = await Promise.allSettled(Array.from({ length: size }, () => submit(id, 6_000, randomUUID())));
    console.log(`one customer x${size}: ${results.filter((r) => r.status === "fulfilled").length} accepted, ${serviceCalls} attempts${failureCodes(results)}`);
    expect(results.filter((r) => r.status === "rejected")).toEqual([]);
    await expectBooks(id, Array(size).fill(6_000));
  });

  it.each(BURSTS)("%i customers at once, across four stores", async (size) => {
    const ids: string[] = [];
    for (let i = 0; i < size; i++) ids.push(await customer());
    const results = await Promise.allSettled(ids.map((id, i) => submit(id, 6_000, randomUUID(), merchants[i % 4])));
    console.log(`different customers x${size}: ${results.filter((r) => r.status === "fulfilled").length} accepted, ${serviceCalls} attempts${failureCodes(results)}`);
    expect(results.filter((r) => r.status === "rejected")).toEqual([]);
    for (const id of ids) await expectBooks(id, [6_000]);
  });

  it("several customers each sending several invoices at once", async () => {
    const ids: string[] = [];
    for (let i = 0; i < 5; i++) ids.push(await customer());
    const results = await Promise.allSettled(
      ids.flatMap((id, i) => Array.from({ length: 5 }, () => submit(id, 6_000, randomUUID(), merchants[i % 4]))),
    );
    expect(results.filter((r) => r.status === "rejected")).toEqual([]);
    for (const id of ids) await expectBooks(id, Array(5).fill(6_000));
  });

  it("repeated taps: every copy returns the same invoice and points are awarded once", async () => {
    const invoices: { id: string; key: string }[] = [];
    for (let i = 0; i < 10; i++) invoices.push({ id: await customer(), key: randomUUID() });
    const results = await Promise.all(
      invoices.flatMap((inv) => Array.from({ length: 5 }, () => submit(inv.id, 6_000, inv.key))),
    );
    for (let i = 0; i < invoices.length; i++) {
      expect(new Set(results.slice(i * 5, i * 5 + 5).map((r) => r.id)).size).toBe(1);
      await expectBooks(invoices[i].id, [6_000]);
    }
    expect(await prisma.loyaltyTransaction.count()).toBe(10);
  });

  it("20 copies of one invoice at once make one purchase", async () => {
    const id = await customer();
    const key = randomUUID();
    const results = await Promise.all(Array.from({ length: 20 }, () => submit(id, 6_000, key)));
    expect(new Set(results.map((r) => r.id)).size).toBe(1);
    await expectBooks(id, [6_000]);
  });

  it("one key used at once for two different invoices records only one of them", async () => {
    const first = await customer();
    const second = await customer();
    const key = randomUUID();
    const [a, b] = await Promise.allSettled([submit(first, 6_000, key), submit(second, 9_000, key)]);
    expect(await prisma.loyaltyTransaction.count()).toBe(1);
    const rejected = [a, b].filter((r): r is PromiseRejectedResult => r.status === "rejected");
    expect(rejected).toHaveLength(1);
    expect(rejected[0].reason).toBeInstanceOf(ConflictException);
  });

  it("after an invoice, only an identical repeat of its key is accepted", async () => {
    const first = await customer();
    const second = await customer();
    const key = randomUUID();
    const original = await submit(first, 6_000, key);
    await expect(submit(first, 6_000, key)).resolves.toEqual(original);
    for (const attempt of [
      () => submit(first, 6_001, key),
      () => submit(second, 6_000, key),
      () => submit(first, 6_000, key, merchants[1]),
    ]) {
      await expect(attempt()).rejects.toBeInstanceOf(ConflictException);
    }
    expect(await prisma.loyaltyTransaction.count()).toBe(1);
    await expectBooks(first, [6_000]);
    await expectBooks(second, []);
  });

  it.each(["amount", "customer", "store"])(
    "identical and different-%s copies at once: one purchase, the other version refused",
    async (difference) => {
      const first = await customer();
      const second = await customer();
      const key = randomUUID();
      const versions = [
        { id: first, amountSyp: 6_000, merchant: merchants[0] },
        {
          id: difference === "customer" ? second : first,
          amountSyp: difference === "amount" ? 9_000 : 6_000,
          merchant: merchants[difference === "store" ? 1 : 0],
        },
      ];
      const sent = Array.from({ length: 20 }, (_, i) => versions[i % 2]);
      const results = await Promise.allSettled(sent.map((v) => submit(v.id, v.amountSyp, key, v.merchant)));

      const rows = await prisma.loyaltyTransaction.findMany();
      expect(rows).toHaveLength(1);
      const accepted = results.flatMap((r, i) => (r.status === "fulfilled" ? [{ invoice: r.value, sent: sent[i] }] : []));
      const refused = results.flatMap((r) => (r.status === "rejected" ? [r.reason] : []));
      expect(accepted).toHaveLength(10);
      expect(new Set(accepted.map((a) => a.sent)).size).toBe(1);
      expect(accepted.every((a) => a.invoice.id === rows[0].id)).toBe(true);
      expect(refused.every((e) => e instanceof ConflictException)).toBe(true);
      const winner = accepted[0].sent;
      await expectBooks(winner.id, [winner.amountSyp]);
      if (difference === "customer") await expectBooks(winner.id === first ? second : first, []);
    },
  );

  it("PostgreSQL reports a duplicate key in the form the retry recognises", async () => {
    const id = await customer();
    const key = randomUUID();
    await submit(id, 6_000, key);
    const row = await prisma.loyaltyTransaction.findUniqueOrThrow({ where: { idempotencyKey: key } });
    const { id: _id, ...copy } = row;
    const error = await prisma.loyaltyTransaction.create({ data: copy }).catch((e) => e);
    expect(error.code).toBe("P2002");
    expect(invoiceContention(error)).toBe("same-key");
  });
});
