import { BadRequestException, NotFoundException } from "@nestjs/common";
import { ConfigService } from "@nestjs/config";
import { JwtService } from "@nestjs/jwt";
import { PrismaClient } from "@prisma/client";
import { AdminService } from "../../src/admin/admin.service";
import { CustomerHistoryService } from "../../src/admin/customer-history.service";
import { MerchantService } from "../../src/merchant/merchant.service";

/**
 * The Admin customer profile against REAL PostgreSQL. Purchases and points
 * are made through the real merchant and admin flows, then read back.
 *
 * Skipped unless INTEGRATION_DB_NAME is set and DATABASE_URL points at that
 * disposable database on 127.0.0.1:55433 (see membership.pg.spec.ts for how
 * to start it). THE TABLES USED HERE ARE EMPTIED.
 */
function isolatedDatabase(): boolean {
  const name = process.env.INTEGRATION_DB_NAME;
  const raw = process.env.DATABASE_URL;
  if (!name || !raw || !/^yallacash_loyalty_it/.test(name)) return false;
  const url = new URL(raw);
  const ok =
    url.hostname === "127.0.0.1" &&
    url.port === "55433" &&
    url.pathname.slice(1) === name;
  if (!ok) {
    throw new Error("Refusing to run: DATABASE_URL is not the disposable test database.");
  }
  return true;
}

const describePg = isolatedDatabase() ? describe : describe.skip;
jest.setTimeout(120_000);
const QR_SECRET = "it-qr-secret-not-real-0123456789abcdef";

describePg("admin customer profile against real PostgreSQL", () => {
  const prisma = new PrismaClient();
  const jwt = new JwtService();
  const config = { getOrThrow: () => QR_SECRET, get: () => undefined } as unknown as ConfigService;
  const merchants = new MerchantService(prisma as never, jwt, config);
  const fcm = { sendToUser: jest.fn(async () => undefined) };
  const admin = new AdminService(prisma as never, {} as never, fcm as never);
  const history = new CustomerHistoryService(prisma as never);
  const merchantIds: string[] = [];
  const storeIds: string[] = [];
  let adminId: string;
  let governorateId: string;
  let cityId: string;
  let key = 0;

  const qr = (customerId: string) =>
    `yallacash://customer?token=${jwt.sign(
      { sub: customerId },
      { secret: QR_SECRET, audience: "merchant-scan", expiresIn: 120 },
    )}`;
  const invoice = (store: number, customerId: string, amountSyp: number) =>
    merchants.registerInvoice(merchantIds[store], {
      customerQrPayload: qr(customerId),
      amountSyp,
      idempotencyKey: `00000000-0000-4000-8000-${String(++key).padStart(12, "0")}`,
    } as never);

  async function customer(phone = "+963991234567") {
    const user = await prisma.user.create({
      data: {
        role: "CUSTOMER",
        phone,
        email: `${phone.slice(-4)}@example.com`,
        authMethod: "PHONE",
        passwordHash: "secret-hash",
        customer: { create: { name: "سارة", governorate: "إدلب", governorateId, cityId } },
      },
    });
    return user.id;
  }

  async function snapshot() {
    const [customers, transactions, ledger, cash, products, users] = await Promise.all([
      prisma.customerProfile.findMany({ orderBy: { userId: "asc" } }),
      prisma.loyaltyTransaction.findMany({ orderBy: { id: "asc" } }),
      prisma.pointsLedgerEntry.findMany({ orderBy: { id: "asc" } }),
      prisma.cashRedemptionRequest.findMany({ orderBy: { id: "asc" } }),
      prisma.productRedemption.findMany({ orderBy: { id: "asc" } }),
      prisma.user.findMany({ orderBy: { id: "asc" } }),
    ]);
    return { customers, transactions, ledger, cash, products, users };
  }

  beforeAll(async () => {
    const [{ db }] = await prisma.$queryRaw<{ db: string }[]>`SELECT current_database() AS db`;
    if (db !== process.env.INTEGRATION_DB_NAME) throw new Error(`connected to ${db}`);
  });
  afterAll(() => prisma.$disconnect());
  beforeEach(async () => {
    await prisma.$executeRawUnsafe(
      'TRUNCATE "User", "Governorate", "Store", "PlatformSettings", "DigitalProduct", "AccountDeletionRequest" CASCADE',
    );
    merchantIds.length = 0;
    storeIds.length = 0;
    await prisma.platformSettings.create({ data: { id: 1, pointValueSyp: "100.0000" } });
    governorateId = (await prisma.governorate.create({ data: { nameAr: "إدلب", isActive: true } })).id;
    cityId = (await prisma.city.create({ data: { nameAr: "سرمدا", governorateId, isActive: true } })).id;
    for (const [i, name] of ["متجر أ", "متجر ب"].entries()) {
      const store = await prisma.store.create({
        data: { name, category: `c${i}`, city: "x", commissionRate: 10, governorateId, cityId },
      });
      storeIds.push(store.id);
      merchantIds.push(
        (
          await prisma.user.create({
            data: {
              role: "MERCHANT",
              email: `m${i}@it.local`,
              merchantAccount: { create: { storeId: store.id } },
            },
          })
        ).id,
      );
    }
    adminId = (await prisma.user.create({ data: { role: "ADMIN", email: "a@it.local" } })).id;
  });

  it("summarises the stored records without changing any of them", async () => {
    const id = await customer();
    const other = await customer("+963990000000");
    await invoice(0, id, 100_000);
    await invoice(0, id, 50_000);
    await invoice(1, id, 30_000);
    await invoice(1, other, 999_000);
    await admin.grantPoints(adminId, id, { points: 20, note: "تعويض" } as never);
    await admin.deductPoints(adminId, id, { points: 5, note: "تصحيح" } as never);
    const cash = await prisma.cashRedemptionRequest.create({
      data: { customerId: id, pointsRequested: 10n, pointValueSypSnapshot: "100", cashValueSyp: 1000n },
    });
    await admin.resolveCashRequest(adminId, cash.id, { approve: true } as never);
    await prisma.cashRedemptionRequest.create({
      data: { customerId: id, pointsRequested: 3n, pointValueSypSnapshot: "100", cashValueSyp: 300n },
    });
    await prisma.refreshToken.create({
      data: { userId: id, tokenHash: "h1", expiresAt: new Date(Date.now() + 1e9) },
    });
    await prisma.accountDeletionRequest.create({ data: { userId: id, source: "IN_APP" } });

    const before = await snapshot();
    const profile = await history.profile(id);
    expect(await snapshot()).toEqual(before);

    const transactions = before.transactions.filter((t) => t.customerId === id);
    const earned = transactions.reduce((s, t) => s + Number(t.customerPointsEarned), 0);
    const balance = Number(before.customers.find((c) => c.userId === id)!.pointsBalance);
    expect(earned).toBeGreaterThan(0);
    expect(balance).toBe(earned + 20 - 5 - 10);

    expect(profile.customer).toEqual(
      expect.objectContaining({
        id,
        name: "سارة",
        phone: "+963991234567",
        email: "4567@example.com",
        authMethod: "phone",
        isActive: true,
        deletedAt: null,
        governorateName: "إدلب",
        cityName: "سرمدا",
      }),
    );
    expect(JSON.stringify(profile)).not.toMatch(/secret-hash|tokenHash|"h1"/);
    expect(profile.balance).toEqual(
      expect.objectContaining({ points: balance, cashValueSyp: balance * 100, pointValueSyp: 100 }),
    );
    expect(profile.purchases).toEqual(
      expect.objectContaining({ count: 3, totalAmountSyp: 180_000, totalPointsEarned: earned }),
    );
    expect(profile.points).toEqual(
      expect.objectContaining({
        earnedFromPurchases: earned,
        adminGranted: 20,
        adminGrantCount: 1,
        adminDeducted: 5,
        adminDeductCount: 1,
        redeemedCash: 10,
        redeemedProducts: 0,
        ledgerNet: balance,
        ledgerMatchesBalance: true,
      }),
    );
    expect(profile.stores.map((s) => [s.storeName, s.transactionCount, s.totalAmountSyp])).toEqual([
      ["متجر أ", 2, 150_000],
      ["متجر ب", 1, 30_000],
    ]);
    expect(profile.cashRequests).toEqual({ pending: 1, settled: 1, rejected: 0, settledCashSyp: 1000 });
    expect(profile.deletionRequests).toEqual([
      expect.objectContaining({ status: "REQUESTED", source: "IN_APP", completedAt: null }),
    ]);
    expect(profile.lastActivity).not.toBeNull();
  });

  it("pages purchases and points by date, newest first, with no gaps", async () => {
    const id = await customer();
    for (let i = 0; i < 5; i++) await invoice(i % 2, id, 10_000 * (i + 1));
    await admin.grantPoints(adminId, id, { points: 7, note: "هدية" } as never);

    const seen: number[] = [];
    let cursor: string | undefined;
    do {
      const page = await history.transactions(id, { limit: 2, cursor });
      seen.push(...page.items.map((t) => t.amountSyp));
      cursor = page.nextCursor ?? undefined;
    } while (cursor);
    expect(seen).toEqual([50_000, 40_000, 30_000, 20_000, 10_000]);

    const storeOnly = await history.transactions(id, { storeId: storeIds[1] });
    expect(storeOnly.items.map((t) => t.amountSyp)).toEqual([40_000, 20_000]);

    const future = new Date(Date.now() + 86_400_000).toISOString();
    expect((await history.transactions(id, { from: future })).items).toEqual([]);
    expect((await history.transactions(id, { to: future })).items).toHaveLength(5);
    await expect(history.transactions(id, { from: future, to: future })).rejects.toBeInstanceOf(
      BadRequestException,
    );
    await expect(history.transactions(id, { cursor: "garbage" })).rejects.toBeInstanceOf(
      BadRequestException,
    );

    const adminOnly = await history.pointsLedger(id, { type: "ADMIN_GRANT,ADMIN_DEDUCT" });
    expect(adminOnly.items).toEqual([
      expect.objectContaining({ type: "ADMIN_GRANT", pointsDelta: 7, note: "هدية" }),
    ]);
    const all = await history.pointsLedger(id, { limit: 100 });
    expect(all.items).toHaveLength(6);
    const earn = all.items.find((e) => e.type === "INVOICE_EARN")!;
    expect(earn.storeName).toMatch(/متجر/);
    expect(earn.note).toBeNull();
    await expect(history.pointsLedger(id, { type: "NOPE" })).rejects.toBeInstanceOf(
      BadRequestException,
    );
  });

  it("says plainly when a customer does not exist", async () => {
    const missing = "99999999-9999-4999-8999-999999999999";
    await expect(history.profile(missing)).rejects.toBeInstanceOf(NotFoundException);
    await expect(history.transactions(missing, {})).rejects.toBeInstanceOf(NotFoundException);
    await expect(history.pointsLedger(missing, {})).rejects.toBeInstanceOf(NotFoundException);
  });

  it("reports an empty history as zeros and nulls, not invented values", async () => {
    const id = await customer();
    const profile = await history.profile(id);
    expect(profile.purchases).toEqual({
      count: 0,
      totalAmountSyp: 0,
      totalPointsEarned: 0,
      firstAt: null,
      lastAt: null,
    });
    expect(profile.stores).toEqual([]);
    expect(profile.lastActivity).toBeNull();
    expect(profile.deletionRequests).toEqual([]);
  });
});
