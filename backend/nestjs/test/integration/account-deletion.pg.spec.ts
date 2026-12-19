import { ConflictException, NotFoundException } from "@nestjs/common";
import { ConfigService } from "@nestjs/config";
import { JwtService } from "@nestjs/jwt";
import { PrismaClient } from "@prisma/client";
import {
  AccountDeletionService,
  DELETED_CUSTOMER_NAME,
} from "../../src/account-deletion/account-deletion.service";
import { MerchantService } from "../../src/merchant/merchant.service";

/**
 * Account deletion against REAL PostgreSQL (foreign keys, cascades).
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

describePg("account deletion against real PostgreSQL", () => {
  const prisma = new PrismaClient();
  const jwt = new JwtService();
  const config = { getOrThrow: () => QR_SECRET, get: () => undefined } as unknown as ConfigService;
  const merchantService = new MerchantService(prisma as never, jwt, config);
  const firebase = { deleteAuthUser: jest.fn(async () => "DELETED" as const) };
  const deletion = new AccountDeletionService(prisma as never, firebase as never);
  let adminId: string;
  let merchantId: string;
  let governorateId: string;
  let key = 0;

  const qr = (customerId: string) =>
    `yallacash://customer?token=${jwt.sign(
      { sub: customerId },
      { secret: QR_SECRET, audience: "merchant-scan", expiresIn: 120 },
    )}`;
  const invoice = (customerId: string, amountSyp: number) =>
    merchantService.registerInvoice(merchantId, {
      customerQrPayload: qr(customerId),
      amountSyp,
      idempotencyKey: `00000000-0000-4000-8000-${String(++key).padStart(12, "0")}`,
    } as never);

  async function customer(extra: Record<string, unknown> = {}) {
    const user = await prisma.user.create({
      data: {
        role: "CUSTOMER",
        phone: "+963991234567",
        authMethod: "PHONE",
        ...extra,
        customer: {
          create: { name: "سارة", governorate: "إدلب", governorateId, contactPhone: "+963944555666" },
        },
      },
    });
    return user.id;
  }

  async function personalData(customerId: string) {
    await prisma.refreshToken.create({
      data: { userId: customerId, tokenHash: `hash-${customerId}`, expiresAt: new Date(Date.now() + 1e9) },
    });
    await prisma.deviceToken.create({ data: { userId: customerId, token: `fcm-${customerId}` } });
    await prisma.customerNotification.create({ data: { userId: customerId, title: "t", body: "b" } });
    await prisma.otpChallenge.create({
      data: { phone: "+963991234567", codeHash: "x", expiresAt: new Date(Date.now() + 1e6) },
    });
    await prisma.assistantQueryLog.create({
      data: { customerId, maskedText: "كيف أستبدل نقاطي", outcome: "ANSWER", confidence: 0.9 },
    });
  }

  async function countsFor(customerId: string) {
    const [refresh, device, inbox, otp, assistant] = await Promise.all([
      prisma.refreshToken.count({ where: { userId: customerId } }),
      prisma.deviceToken.count({ where: { userId: customerId } }),
      prisma.customerNotification.count({ where: { userId: customerId } }),
      prisma.otpChallenge.count({ where: { phone: "+963991234567" } }),
      prisma.assistantQueryLog.count({ where: { customerId } }),
    ]);
    return { refresh, device, inbox, otp, assistant };
  }
  const none = { refresh: 0, device: 0, inbox: 0, otp: 0, assistant: 0 };

  beforeAll(async () => {
    const [{ db }] = await prisma.$queryRaw<{ db: string }[]>`SELECT current_database() AS db`;
    if (db !== process.env.INTEGRATION_DB_NAME) throw new Error(`connected to ${db}`);
  });
  afterAll(() => prisma.$disconnect());
  beforeEach(async () => {
    firebase.deleteAuthUser.mockClear();
    await prisma.$executeRawUnsafe(
      'TRUNCATE "User", "Governorate", "Store", "PlatformSettings", "DigitalProduct", "AssistantQueryLog", "OtpChallenge", "AccountDeletionRequest", "NotificationBroadcast" CASCADE',
    );
    await prisma.platformSettings.create({ data: { id: 1, pointValueSyp: "3.5000" } });
    governorateId = (await prisma.governorate.create({ data: { nameAr: "إدلب", isActive: true } })).id;
    const store = await prisma.store.create({
      data: { name: "متجر", category: "c", city: "x", commissionRate: 7, governorateId },
    });
    merchantId = (
      await prisma.user.create({
        data: { role: "MERCHANT", email: "m@it.local", merchantAccount: { create: { storeId: store.id } } },
      })
    ).id;
    adminId = (await prisma.user.create({ data: { role: "ADMIN", email: "a@it.local" } })).id;
  });

  it("records an in-app request once and lists it for the admin", async () => {
    const id = await customer();
    expect((await deletion.status(id)).status).toBe("NONE");
    const first = await deletion.request(id);
    const again = await deletion.request(id);
    expect(again.requestedAt).toBe(first.requestedAt);
    expect(await prisma.accountDeletionRequest.count()).toBe(1);
    expect((await deletion.status(id)).status).toBe("REQUESTED");
    const { items } = await deletion.listOpen();
    expect(items).toEqual([
      expect.objectContaining({
        customerId: id,
        name: "سارة",
        phone: "+963991234567",
        pointsBalance: 0,
        pendingCashRequests: 0,
        pendingProductRedemptions: 0,
      }),
    ]);
  });

  it("erases an account that has nothing to keep", async () => {
    const id = await customer();
    await personalData(id);
    await deletion.request(id);

    const result = await deletion.deleteCustomer(adminId, id, false);

    expect(result).toEqual({
      customerId: id,
      mode: "ERASED",
      pointsBalanceAtDeletion: 0,
      firebaseAuth: "NOT_APPLICABLE",
    });
    expect(await prisma.user.findUnique({ where: { id } })).toBeNull();
    expect(await prisma.customerProfile.findUnique({ where: { userId: id } })).toBeNull();
    expect(await countsFor(id)).toEqual(none);
    const record = await prisma.accountDeletionRequest.findFirstOrThrow();
    expect(record).toEqual(
      expect.objectContaining({
        userId: null,
        status: "COMPLETED",
        source: "IN_APP",
        mode: "ERASED",
        completedByUserId: adminId,
        pointsBalanceAtDeletion: 0n,
      }),
    );
  });

  it("removes the name from a campaign sent to that customer alone", async () => {
    const id = await customer();
    const other = await customer({ phone: "+963991234568" });
    const campaign = (customerId: string, label: string) =>
      prisma.notificationBroadcast.create({
        data: {
          idempotencyKey: `it-campaign-${customerId}`,
          title: "عرض",
          body: "نص",
          status: "SENT",
          createdByUserId: adminId,
          audience: { kind: "CUSTOMER", customerId },
          audienceLabel: label,
        },
      });
    const mine = await campaign(id, "عميل واحد: سارة");
    const theirs = await campaign(other, "عميل واحد: ليلى");

    await deletion.deleteCustomer(adminId, id, false);

    const after = await prisma.notificationBroadcast.findUniqueOrThrow({ where: { id: mine.id } });
    expect(after.audienceLabel).toBe(`عميل واحد: ${DELETED_CUSTOMER_NAME}`);
    expect(after.title).toBe("عرض");
    expect(after.status).toBe("SENT");
    const untouched = await prisma.notificationBroadcast.findUniqueOrThrow({ where: { id: theirs.id } });
    expect(untouched.audienceLabel).toBe("عميل واحد: ليلى");
  });

  it("anonymises an account with purchases and keeps every financial record intact", async () => {
    const id = await customer({ oauthProvider: "GOOGLE", oauthSubject: "firebase-uid-1", email: "s@example.com" });
    await personalData(id);
    await invoice(id, 100_000);
    await invoice(id, 40_000);
    const product = await prisma.digitalProduct.create({
      data: { name: "رصيد", costInPoints: 1n, requiresPhoneNumber: true },
    });
    await prisma.productRedemption.create({
      data: { customerId: id, productId: product.id, pointsCostSnapshot: 1n, phoneNumber: "+963988000111", status: "FULFILLED" },
    });
    const before = {
      transactions: await prisma.loyaltyTransaction.findMany({ where: { customerId: id }, orderBy: { amountSyp: "asc" } }),
      ledger: await prisma.pointsLedgerEntry.findMany({ where: { customerId: id }, orderBy: { createdAt: "asc" } }),
      balance: (await prisma.customerProfile.findUniqueOrThrow({ where: { userId: id } })).pointsBalance,
    };
    expect(before.balance).toBeGreaterThan(0n);

    await expect(deletion.deleteCustomer(adminId, id, false)).rejects.toBeInstanceOf(ConflictException);
    expect((await prisma.user.findUniqueOrThrow({ where: { id } })).phone).toBe("+963991234567");

    const result = await deletion.deleteCustomer(adminId, id, true);

    expect(result).toEqual({
      customerId: id,
      mode: "ANONYMISED",
      pointsBalanceAtDeletion: Number(before.balance),
      firebaseAuth: "DELETED",
    });
    expect(firebase.deleteAuthUser).toHaveBeenCalledWith("firebase-uid-1");
    const user = await prisma.user.findUniqueOrThrow({ where: { id }, include: { customer: true } });
    expect(user).toEqual(
      expect.objectContaining({
        email: null,
        phone: null,
        passwordHash: null,
        authMethod: null,
        oauthProvider: null,
        oauthSubject: null,
        isActive: false,
      }),
    );
    expect(user.deletedAt).toBeInstanceOf(Date);
    expect(user.customer).toEqual(
      expect.objectContaining({
        name: DELETED_CUSTOMER_NAME,
        governorate: "",
        governorateId: null,
        cityId: null,
        contactPhone: null,
        pointsBalance: before.balance,
      }),
    );
    expect(await countsFor(id)).toEqual(none);
    expect(
      await prisma.loyaltyTransaction.findMany({ where: { customerId: id }, orderBy: { amountSyp: "asc" } }),
    ).toEqual(before.transactions);
    expect(
      await prisma.pointsLedgerEntry.findMany({ where: { customerId: id }, orderBy: { createdAt: "asc" } }),
    ).toEqual(before.ledger);
    const redemption = await prisma.productRedemption.findFirstOrThrow({ where: { customerId: id } });
    expect(redemption.phoneNumber).toBeNull();
    expect(redemption.status).toBe("FULFILLED");
    expect(await prisma.accountDeletionRequest.findFirstOrThrow()).toEqual(
      expect.objectContaining({
        userId: id,
        source: "ADMIN",
        mode: "ANONYMISED",
        pointsBalanceAtDeletion: before.balance,
      }),
    );

    // Gone from the customer list, unreachable by merchants, not deletable twice.
    expect((await deletion.listOpen()).items).toEqual([]);
    await expect(merchantService.resolveCustomerQr(merchantId, { payload: qr(id) } as never)).rejects.toBeInstanceOf(
      NotFoundException,
    );
    await expect(invoice(id, 10_000)).rejects.toBeInstanceOf(NotFoundException);
    await expect(deletion.deleteCustomer(adminId, id, true)).rejects.toBeInstanceOf(NotFoundException);

    // The same phone, e-mail and Google account can register again.
    const again = await prisma.user.create({
      data: {
        role: "CUSTOMER",
        phone: "+963991234567",
        email: "s@example.com",
        oauthProvider: "GOOGLE",
        oauthSubject: "firebase-uid-1",
        customer: { create: { name: "جديد", governorate: "إدلب" } },
      },
    });
    expect(again.id).not.toBe(id);
  });

  it("refuses while a cash or product request is pending", async () => {
    const id = await customer();
    await invoice(id, 100_000);
    const product = await prisma.digitalProduct.create({ data: { name: "p", costInPoints: 1n } });
    await prisma.productRedemption.create({
      data: { customerId: id, productId: product.id, pointsCostSnapshot: 1n, status: "PENDING" },
    });

    await expect(deletion.deleteCustomer(adminId, id, true)).rejects.toThrow(/digital products: 1/);
    expect((await prisma.user.findUniqueOrThrow({ where: { id } })).isActive).toBe(true);
    expect(await prisma.accountDeletionRequest.count()).toBe(0);
  });

  it("reports a Firebase removal failure without undoing the deletion", async () => {
    firebase.deleteAuthUser.mockResolvedValueOnce("FAILED" as never);
    const id = await customer({ phone: null, email: "g@example.com", oauthProvider: "GOOGLE", oauthSubject: "uid-2" });

    const result = await deletion.deleteCustomer(adminId, id, false);

    expect(result.firebaseAuth).toBe("FAILED");
    expect(await prisma.user.findUnique({ where: { id } })).toBeNull();
  });
});
