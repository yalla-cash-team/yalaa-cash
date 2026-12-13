import { ConfigService } from "@nestjs/config";
import { JwtService } from "@nestjs/jwt";
import { PrismaClient } from "@prisma/client";
import { randomUUID } from "node:crypto";
import { MerchantService } from "../../src/merchant/merchant.service";

/**
 * A merchant's QR scan against REAL PostgreSQL: the answer carries only what
 * the scan screen needs, the sale flow behind it still works, and a deleted
 * customer is still refused.
 *
 * Skipped unless INTEGRATION_DB_NAME is set and DATABASE_URL points at that
 * disposable database on 127.0.0.1:55433. EVERY TABLE IN IT IS EMPTIED (see
 * membership.pg.spec.ts for starting the database).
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

const QR_SECRET = "it-qr-secret-not-real-0123456789abcdef";

describePg("merchant QR scan against real PostgreSQL", () => {
  const prisma = new PrismaClient();
  const jwt = new JwtService();
  const config = { getOrThrow: () => QR_SECRET, get: () => undefined } as unknown as ConfigService;
  const service = new MerchantService(prisma as never, jwt, config);
  let merchant: string;
  let customerId: string;

  const qr = (id: string) =>
    `yallacash://customer?token=${jwt.sign({ sub: id }, { secret: QR_SECRET, audience: "merchant-scan", expiresIn: 120 })}`;

  beforeAll(async () => {
    const [{ db }] = await prisma.$queryRaw<{ db: string }[]>`SELECT current_database() AS db`;
    if (db !== process.env.INTEGRATION_DB_NAME) throw new Error(`connected to ${db}`);
  });
  afterAll(() => prisma.$disconnect());

  beforeEach(async () => {
    await prisma.$executeRawUnsafe('TRUNCATE "User", "Governorate", "Store", "PlatformSettings" CASCADE');
    await prisma.platformSettings.create({ data: { id: 1, pointValueSyp: "3.5000" } });
    const governorate = await prisma.governorate.create({ data: { nameAr: "دمشق", isActive: true } });
    const store = await prisma.store.create({
      data: { name: "متجر", category: "c", city: "x", commissionRate: 7, governorateId: governorate.id },
    });
    merchant = (
      await prisma.user.create({
        data: { role: "MERCHANT", email: "m@it.local", merchantAccount: { create: { storeId: store.id } } },
      })
    ).id;
    // Every sensitive field filled, so a leak cannot hide behind empty columns.
    const user = await prisma.user.create({
      data: {
        role: "CUSTOMER",
        email: "secret@example.com",
        phone: "+963900000001",
        passwordHash: "HASH-SECRET",
        authMethod: "GOOGLE",
        oauthProvider: "GOOGLE",
        oauthSubject: "firebase-uid-secret",
        customer: {
          create: { name: "سارة", governorate: "دمشق", governorateId: governorate.id, pointsBalance: 4321n },
        },
        deviceTokens: { create: { token: "FCM-TOKEN-SECRET" } },
      },
    });
    customerId = user.id;
  });

  it("answers with only the scan fields, and the sale still works", async () => {
    const answer = await service.resolveCustomerQr(merchant, { payload: qr(customerId) });
    expect(Object.keys(answer).sort()).toEqual(["createdAt", "governorate", "id", "name", "pointsBalance"]);
    expect(answer).toEqual({
      id: customerId,
      name: "سارة",
      governorate: "دمشق",
      pointsBalance: 0,
      createdAt: "1970-01-01T00:00:00.000Z",
    });
    const text = JSON.stringify(answer);
    for (const secret of [
      "+963900000001",
      "secret@example.com",
      "HASH-SECRET",
      "firebase-uid-secret",
      "FCM-TOKEN-SECRET",
      "4321",
      "google",
      "GOOGLE",
    ]) {
      expect(text).not.toContain(secret);
    }

    // The sale behind the scan is unchanged: invoice, points and ledger.
    const invoice = await service.registerInvoice(merchant, {
      customerQrPayload: qr(customerId),
      amountSyp: 100_000,
      idempotencyKey: randomUUID(),
    });
    expect(invoice.customerId).toBe(customerId);
    expect(invoice.amountSyp).toBe(100_000);
    const profile = await prisma.customerProfile.findUniqueOrThrow({ where: { userId: customerId } });
    expect(profile.pointsBalance).toBe(4321n + BigInt(invoice.customerPointsEarned));
    expect(await prisma.pointsLedgerEntry.count({ where: { customerId } })).toBe(1);
  });

  it("still refuses a deleted customer", async () => {
    await prisma.user.update({ where: { id: customerId }, data: { isActive: false } });
    await expect(service.resolveCustomerQr(merchant, { payload: qr(customerId) })).rejects.toMatchObject({
      status: 404,
    });
  });
});
