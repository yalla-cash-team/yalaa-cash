import { ConfigService } from "@nestjs/config";
import { JwtService } from "@nestjs/jwt";
import { PrismaClient } from "@prisma/client";
import { inflateRawSync } from "node:zlib";
import { AdminController } from "../../src/admin/admin.controller";
import { AdminService } from "../../src/admin/admin.service";
import { PasswordService } from "../../src/auth/password.service";
import { MerchantTeamService, damascusMonthStart } from "../../src/merchant/merchant-team.service";
import { MerchantService } from "../../src/merchant/merchant.service";

/**
 * Multi-account stores against REAL PostgreSQL: employee attribution from
 * the session, role scoping, cross-store isolation, owner reports without
 * double counting, settlement requests (never a payment) and statements.
 * Skipped unless INTEGRATION_DB_NAME / DATABASE_URL point at the disposable
 * database on 127.0.0.1:55433. THE TABLES USED HERE ARE EMPTIED.
 */
function isolatedDatabase(): boolean {
  const name = process.env.INTEGRATION_DB_NAME;
  const raw = process.env.DATABASE_URL;
  if (!name || !raw || !/^yallacash_loyalty_it/.test(name)) return false;
  const url = new URL(raw);
  if (url.hostname !== "127.0.0.1" || url.port !== "55433" || url.pathname.slice(1) !== name) {
    throw new Error("Refusing to run: DATABASE_URL is not the disposable test database.");
  }
  return true;
}

const describePg = isolatedDatabase() ? describe : describe.skip;
jest.setTimeout(120_000);
const QR_SECRET = "it-qr-secret-not-real-0123456789abcdef";
const DAY = 86_400_000;

function unzipEntry(buf: Buffer, name: string): string | null {
  let offset = 0;
  while (buf.readUInt32LE(offset) === 0x04034b50) {
    const size = buf.readUInt32LE(offset + 18);
    const nameLen = buf.readUInt16LE(offset + 26);
    const extra = buf.readUInt16LE(offset + 28);
    const entry = buf.subarray(offset + 30, offset + 30 + nameLen).toString("utf8");
    const start = offset + 30 + nameLen + extra;
    if (entry === name) return inflateRawSync(buf.subarray(start, start + size)).toString("utf8");
    offset = start + size;
  }
  return null;
}

describePg("merchant teams against real PostgreSQL", () => {
  const prisma = new PrismaClient();
  const jwt = new JwtService();
  const config = {
    getOrThrow: (key: string) => (key === "SECRET_PEPPER" ? "pepper-not-real" : QR_SECRET),
    get: () => undefined,
  } as unknown as ConfigService;
  const passwords = { hash: async (p: string) => `hash:${p}`, verify: async () => true } as unknown as PasswordService;
  const merchants = new MerchantService(prisma as never, jwt, config);
  const team = new MerchantTeamService(prisma as never, passwords);
  const admin = new AdminService(prisma as never, passwords, { sendToUser: jest.fn() } as never);
  const adminController = new AdminController(admin, {} as never, team);
  let adminId: string;
  let storeA: string;
  let storeB: string;
  let ownerA: { userId: string; accountId: string };
  let ownerB: { userId: string; accountId: string };
  let customerId: string;
  let key = 0;

  const qr = () =>
    `yallacash://customer?token=${jwt.sign({ sub: customerId }, { secret: QR_SECRET, audience: "merchant-scan", expiresIn: 120 })}`;
  const sell = (userId: string, amountSyp: number) =>
    merchants.registerInvoice(userId, {
      customerQrPayload: qr(),
      amountSyp,
      idempotencyKey: `00000000-0000-4000-8000-${String(++key).padStart(12, "0")}`,
    } as never);
  async function ownerOf(storeId: string, email: string) {
    // Created exactly like before roles existed (no role given = OWNER).
    const created = await admin.createMerchantAccount({ storeId, email, password: "owner-password" } as never);
    const account = await prisma.merchantAccount.findUniqueOrThrow({ where: { id: created.account.id } });
    return { userId: account.userId, accountId: account.id };
  }
  async function userOf(accountId: string) {
    return (await prisma.merchantAccount.findUniqueOrThrow({ where: { id: accountId } })).userId;
  }
  const window = () => ({ from: new Date(Date.now() - DAY), to: new Date(Date.now() + DAY) });

  beforeAll(async () => {
    const [{ db }] = await prisma.$queryRaw<{ db: string }[]>`SELECT current_database() AS db`;
    if (db !== process.env.INTEGRATION_DB_NAME) throw new Error(`connected to ${db}`);
  });
  afterAll(() => prisma.$disconnect());
  beforeEach(async () => {
    await prisma.$executeRawUnsafe('TRUNCATE "User", "Governorate", "Store", "PlatformSettings", "MerchantSettlement" CASCADE');
    await prisma.platformSettings.create({ data: { id: 1, pointValueSyp: "100.0000" } });
    const gov = (await prisma.governorate.create({ data: { nameAr: "إدلب", isActive: true } })).id;
    storeA = (await prisma.store.create({ data: { name: "متجر أ", category: "c", city: "x", commissionRate: 10, governorateId: gov } })).id;
    storeB = (await prisma.store.create({ data: { name: "متجر ب", category: "d", city: "x", commissionRate: 10, governorateId: gov } })).id;
    adminId = (await prisma.user.create({ data: { role: "ADMIN", email: "admin@it.test", passwordHash: "x" } })).id;
    customerId = (
      await prisma.user.create({
        data: { role: "CUSTOMER", phone: "+963911111111", authMethod: "PHONE", customer: { create: { name: "زبون", governorate: "إدلب", governorateId: gov } } },
      })
    ).id;
    ownerA = await ownerOf(storeA, "owner-a@it.test");
    ownerB = await ownerOf(storeB, "owner-b@it.test");
  });

  it("existing accounts are owners; cashiers see only their own sales; attribution comes from the session", async () => {
    expect((await merchants.getWorkspace(ownerA.userId)).account).toMatchObject({ role: "owner" });
    const added = await team.addMember(ownerA.userId, { displayLabel: "كاشير ١", email: "c1@it.test", role: "CASHIER" });
    expect(added.account).toMatchObject({ role: "cashier", storeId: storeA });
    expect(added.temporaryPassword).toMatch(/^\d{8}$/);
    const cashierUser = await userOf(added.account.id);

    const ownerSale = await sell(ownerA.userId, 10_000);
    const cashierSale = await sell(cashierUser, 30_000);
    const saved = await prisma.loyaltyTransaction.findUniqueOrThrow({ where: { id: cashierSale.id } });
    expect(saved.merchantAccountId).toBe(added.account.id);
    expect((await prisma.loyaltyTransaction.findUniqueOrThrow({ where: { id: ownerSale.id } })).merchantAccountId).toBe(ownerA.accountId);

    const cashierSummary = await merchants.getSummary(cashierUser, {});
    expect(cashierSummary).toMatchObject({ scope: "own", transactionCount: 1, totalSalesSyp: 30_000 });
    const ownerSummary = await merchants.getSummary(ownerA.userId, {});
    expect(ownerSummary).toMatchObject({ scope: "store", transactionCount: 2, totalSalesSyp: 40_000 });
    const cashierList = await merchants.listTransactions(cashierUser, { limit: 20 } as never);
    expect(cashierList.items.map((t) => t.id)).toEqual([cashierSale.id]);
    const ownerList = await merchants.listTransactions(ownerA.userId, { limit: 20 } as never);
    expect(ownerList.items.find((t) => t.id === cashierSale.id)).toMatchObject({ merchantAccountLabel: "كاشير ١" });
  });

  it("owner report: per-account figures add up to the store total, counted once", async () => {
    const c1 = await team.addMember(ownerA.userId, { displayLabel: "كاشير ١", email: "c1@it.test", role: "CASHIER" });
    const e1 = await team.addMember(ownerA.userId, { displayLabel: "موظف", email: "e1@it.test", role: "EMPLOYEE" });
    await sell(ownerA.userId, 10_000);
    await sell(await userOf(c1.account.id), 20_000);
    await sell(await userOf(c1.account.id), 5_000);
    await sell(ownerB.userId, 99_000); // other store
    const report = await team.report(ownerA.userId, window());
    const byLabel = Object.fromEntries(report.items.map((i) => [i.displayLabel, i.current]));
    expect(byLabel["كاشير ١"]).toEqual({ transactionCount: 2, salesSyp: 25_000, commissionSyp: 2_500 });
    expect(byLabel["موظف"]).toEqual({ transactionCount: 0, salesSyp: 0, commissionSyp: 0 });
    expect(report.totals.current).toEqual({ transactionCount: 3, salesSyp: 35_000, commissionSyp: 3_500 });
    const store = await prisma.loyaltyTransaction.aggregate({ where: { storeId: storeA }, _sum: { amountSyp: true } });
    expect(BigInt(report.totals.current.salesSyp)).toBe(store._sum.amountSyp);
    expect(report.items.some((i) => i.accountId === ownerB.accountId)).toBe(false);
    expect(e1.account.role).toBe("employee");
  });

  it("isolation and permissions: other stores, non-owners, owner accounts", async () => {
    const c1 = await team.addMember(ownerA.userId, { displayLabel: "كاشير", email: "c1@it.test", role: "CASHIER" });
    const cashierUser = await userOf(c1.account.id);
    await expect(team.updateMember(ownerB.userId, c1.account.id, { isActive: false })).rejects.toThrow("not found");
    await expect(team.team(cashierUser)).rejects.toThrow("Only the store owner");
    await expect(team.report(cashierUser, window())).rejects.toThrow("Only the store owner");
    await expect(team.requestSettlement(cashierUser)).rejects.toThrow("Only the store owner");
    await expect(team.addMember(ownerA.userId, { displayLabel: "x", email: "o2@it.test", role: "OWNER" })).rejects.toThrow("platform");
    await expect(team.updateMember(ownerA.userId, ownerA.accountId, { isActive: false })).rejects.toThrow("platform");
    await expect(team.addMember(ownerA.userId, { displayLabel: "x", email: "owner-b@it.test", role: "CASHIER" })).rejects.toThrow("already used");
    // The admin cannot remove a store's last owner.
    await expect(team.adminUpdate(ownerA.accountId, { isActive: false })).rejects.toThrow("at least one active owner");
    await expect(team.adminUpdate(ownerA.accountId, { role: "CASHIER" })).rejects.toThrow("at least one active owner");
  });

  it("a deactivated cashier is signed out and can no longer sell", async () => {
    const c1 = await team.addMember(ownerA.userId, { displayLabel: "كاشير", email: "c1@it.test", role: "CASHIER" });
    const cashierUser = await userOf(c1.account.id);
    await prisma.refreshToken.create({ data: { userId: cashierUser, tokenHash: "rt-1", expiresAt: new Date(Date.now() + DAY) } });
    await team.updateMember(ownerA.userId, c1.account.id, { isActive: false });
    expect((await prisma.refreshToken.findFirstOrThrow({ where: { userId: cashierUser } })).revokedAt).not.toBeNull();
    await expect(sell(cashierUser, 1_000)).rejects.toThrow("not active");
    const reset = await team.resetMemberPassword(ownerA.userId, c1.account.id);
    expect(reset.temporaryPassword).toMatch(/^\d{8}$/);
  });

  it("settlement request: never pays; the admin settlement answers it and tells the owner", async () => {
    await expect(team.requestSettlement(ownerA.userId)).rejects.toThrow("nothing to settle");
    await sell(ownerA.userId, 40_000);
    const before = await prisma.loyaltyTransaction.findMany({ orderBy: { id: "asc" } });
    const request = await team.requestSettlement(ownerA.userId, "نرجو التسوية");
    expect(request).toMatchObject({ status: "pending", outstandingCountAtRequest: 1, outstandingCommissionSypAtRequest: 4_000 });
    expect((await team.requestSettlement(ownerA.userId)).id).toBe(request.id); // one open request
    // The request changed nothing financial.
    expect(await prisma.merchantSettlement.count()).toBe(0);
    expect(await prisma.loyaltyTransaction.findMany({ orderBy: { id: "asc" } })).toEqual(before);

    const settled = await adminController.settleStore({ id: adminId, role: "ADMIN" } as never, { storeId: storeA } as never);
    const answered = await prisma.merchantSettlementRequest.findUniqueOrThrow({ where: { id: request.id } });
    expect(answered).toMatchObject({ status: "RESOLVED", settlementId: settled.id, handledByUserId: adminId });
    const inbox = await team.notifications(ownerA.userId);
    expect(inbox.unreadCount).toBe(1);
    expect(inbox.items[0]).toMatchObject({ kind: "store_settled", title: "تمت تسوية حساب المتجر" });
    await team.markNotificationRead(ownerA.userId, inbox.items[0].id);
    expect((await team.notifications(ownerA.userId)).unreadCount).toBe(0);
    // Settling again with nothing new creates nothing and notifies nobody.
    await adminController.settleStore({ id: adminId, role: "ADMIN" } as never, { storeId: storeA } as never);
    expect((await team.notifications(ownerA.userId)).items).toHaveLength(1);

    const history = await team.settlements(ownerA.userId);
    expect(history.outstanding).toMatchObject({ transactionCount: 0, commissionSyp: 0 });
    expect(history.items[0]).toMatchObject({ id: settled.id, commissionDueSyp: 4_000, status: "settled" });
    const statement = await team.settlementStatement(ownerA.userId, settled.id);
    const sheet = unzipEntry(statement.buffer, "xl/worksheets/sheet2.xml")!;
    expect(sheet).toContain("40000");
    await expect(team.settlementStatement(ownerB.userId, settled.id)).rejects.toThrow("not found");

    // Decline path, and a second answer is refused.
    await sell(ownerA.userId, 5_000);
    const second = await team.requestSettlement(ownerA.userId);
    await team.answerRequest(adminId, second.id, { status: "DECLINED", adminNote: "ننتظر نهاية الشهر" });
    await expect(team.answerRequest(adminId, second.id, { status: "RESOLVED" })).rejects.toThrow("already answered");
    expect((await team.notifications(ownerA.userId)).items[0]).toMatchObject({ kind: "settlement_request_declined", body: "ننتظر نهاية الشهر" });
  });

  it("linked account: this month's unsettled sales; a request keeps them, a completed settlement hides them, nothing is deleted", async () => {
    const c1 = await team.addMember(ownerA.userId, { displayLabel: "كاشير", email: "c1@it.test", role: "CASHIER" });
    const cashierUser = await userOf(c1.account.id);
    const old = await sell(cashierUser, 7_000);
    // Last month (Damascus): never listed, even though nothing settled it.
    const monthStart = damascusMonthStart(new Date());
    await prisma.loyaltyTransaction.update({ where: { id: old.id }, data: { createdAt: new Date(monthStart.getTime() - 3_600_000) } });
    const first = await sell(cashierUser, 10_000);
    const second = await sell(cashierUser, 20_000);
    await sell(ownerA.userId, 5_000); // another account of the same store
    await sell(ownerB.userId, 9_000); // another store

    const open = await team.accountOpenTransactions(ownerA.userId, c1.account.id);
    expect(open.account).toMatchObject({ id: c1.account.id, displayLabel: "كاشير", role: "cashier" });
    expect(open.from).toBe(monthStart.toISOString());
    expect(open.items.map((t) => t.id)).toEqual([second.id, first.id]);
    expect(open.items[0]).toMatchObject({ amountSyp: 20_000, commissionSyp: 2_000 });
    expect(open.totals).toEqual({ transactionCount: 2, salesSyp: 30_000, commissionSyp: 3_000 });

    // A settlement request changes nothing.
    await team.requestSettlement(ownerA.userId);
    expect((await team.accountOpenTransactions(ownerA.userId, c1.account.id)).totals.transactionCount).toBe(2);

    // A completed settlement covers them: no longer listed, still stored.
    const rowsBefore = await prisma.loyaltyTransaction.count();
    await adminController.settleStore({ id: adminId, role: "ADMIN" } as never, { storeId: storeA } as never);
    const after = await team.accountOpenTransactions(ownerA.userId, c1.account.id);
    expect(after.items).toEqual([]);
    expect(after.totals).toEqual({ transactionCount: 0, salesSyp: 0, commissionSyp: 0 });
    expect(await prisma.loyaltyTransaction.count()).toBe(rowsBefore);
    const third = await sell(cashierUser, 4_000);
    expect((await team.accountOpenTransactions(ownerA.userId, c1.account.id)).items.map((t) => t.id)).toEqual([third.id]);

    // Owner of this store only.
    await expect(team.accountOpenTransactions(cashierUser, c1.account.id)).rejects.toThrow("Only the store owner");
    await expect(team.accountOpenTransactions(ownerB.userId, c1.account.id)).rejects.toThrow("not found");
    await expect(team.accountOpenTransactions(ownerA.userId, ownerB.accountId)).rejects.toThrow("not found");
  });

  it("summary = unsettled sales = what the next admin settlement records, even after a late monthly settlement", async () => {
    const monthStart = damascusMonthStart(new Date());
    const lastMonth = damascusMonthStart(new Date(monthStart.getTime() - 3_600_000));
    const old = await sell(ownerA.userId, 50_000); // last month, settled monthly below
    await prisma.loyaltyTransaction.update({ where: { id: old.id }, data: { createdAt: new Date(monthStart.getTime() - 7_200_000) } });
    await sell(ownerA.userId, 10_000); // this month
    await sell(ownerA.userId, 20_000); // this month
    // Last month's monthly settlement, completed AFTER this month's sales.
    await prisma.merchantSettlement.create({
      data: {
        storeId: storeA, kind: "MONTHLY", status: "SETTLED", settledAt: new Date(),
        periodStart: lastMonth, periodEnd: monthStart, transactionCount: 1, totalSalesSyp: 50_000n, commissionDueSyp: 5_000n,
      },
    });

    const summary = await merchants.getSummary(ownerA.userId, {});
    expect(summary).toMatchObject({ transactionCount: 2, totalSalesSyp: 30_000, commissionDueSyp: 3_000, unsettledSince: null });
    expect((await team.settlements(ownerA.userId)).outstanding).toMatchObject({ transactionCount: 2, commissionSyp: 3_000 });

    const settled = await adminController.settleStore({ id: adminId, role: "ADMIN" } as never, { storeId: storeA } as never);
    const row = await prisma.merchantSettlement.findUniqueOrThrow({ where: { id: settled.id } });
    expect(row).toMatchObject({ transactionCount: 2, commissionDueSyp: 3_000n });
    const after = await merchants.getSummary(ownerA.userId, {});
    expect(after).toMatchObject({ transactionCount: 0, commissionDueSyp: 0, unsettledSince: row.settledAt!.toISOString() });
    // Recent transactions still show every sale.
    expect((await merchants.listTransactions(ownerA.userId, { limit: 20 } as never)).items).toHaveLength(3);
  });

  it("Damascus month start", () => {
    expect(damascusMonthStart(new Date("2026-11-30T21:30:00Z")).toISOString()).toBe("2026-11-30T21:00:00.000Z");
    expect(damascusMonthStart(new Date("2026-11-30T20:59:00Z")).toISOString()).toBe("2026-10-31T21:00:00.000Z");
    expect(damascusMonthStart(new Date("2026-01-15T10:00:00Z")).toISOString()).toBe("2025-12-31T21:00:00.000Z");
  });

  it("transaction export: the whole store for owners, own sales for cashiers", async () => {
    const c1 = await team.addMember(ownerA.userId, { displayLabel: "كاشير", email: "c1@it.test", role: "CASHIER" });
    await sell(ownerA.userId, 11_000);
    await sell(await userOf(c1.account.id), 22_000);
    const ownerFile = await team.exportTransactions(ownerA.userId, window());
    const cashierFile = await team.exportTransactions(await userOf(c1.account.id), window());
    const ownerSheet = unzipEntry(ownerFile.buffer, "xl/worksheets/sheet1.xml")!;
    const cashierSheet = unzipEntry(cashierFile.buffer, "xl/worksheets/sheet1.xml")!;
    expect(ownerSheet).toContain("11000");
    expect(ownerSheet).toContain("22000");
    expect(cashierSheet).toContain("22000");
    expect(cashierSheet).not.toContain("11000");
  });
});
