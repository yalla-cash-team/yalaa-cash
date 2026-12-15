import { ConfigService } from "@nestjs/config";
import { JwtService } from "@nestjs/jwt";
import { PrismaClient } from "@prisma/client";
import { inflateRawSync } from "node:zlib";
import { AdminService } from "../../src/admin/admin.service";
import { CrmService } from "../../src/insights/crm.service";
import { FinanceService } from "../../src/insights/finance.service";
import { InsightSettingsService } from "../../src/insights/insight-settings.service";
import { ReportExportService } from "../../src/insights/report-export.service";
import { MerchantService } from "../../src/merchant/merchant.service";

/**
 * Phases 1-2 (CRM and financial control) against REAL PostgreSQL.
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

/** Reads one file out of an XLSX (zip) buffer. */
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

describePg("CRM and finance against real PostgreSQL", () => {
  const prisma = new PrismaClient();
  const jwt = new JwtService();
  const config = { getOrThrow: () => QR_SECRET, get: () => undefined } as unknown as ConfigService;
  const merchants = new MerchantService(prisma as never, jwt, config);
  const fcm = { sendToUser: jest.fn(async () => undefined) };
  const admin = new AdminService(prisma as never, {} as never, fcm as never);
  const settings = new InsightSettingsService(prisma as never);
  const crm = new CrmService(prisma as never, settings);
  const finance = new FinanceService(prisma as never, settings);
  const exports = new ReportExportService(finance);
  const merchantIds: string[] = [];
  const storeIds: string[] = [];
  let adminId: string;
  let governorateId: string;
  let key = 0;

  const qr = (customerId: string) =>
    `yallacash://customer?token=${jwt.sign({ sub: customerId }, { secret: QR_SECRET, audience: "merchant-scan", expiresIn: 120 })}`;
  async function buy(store: number, customerId: string, amountSyp: number, daysAgo = 0) {
    const t = await merchants.registerInvoice(merchantIds[store], {
      customerQrPayload: qr(customerId),
      amountSyp,
      idempotencyKey: `00000000-0000-4000-8000-${String(++key).padStart(12, "0")}`,
    } as never);
    if (daysAgo) {
      const at = new Date(Date.now() - daysAgo * DAY);
      await prisma.loyaltyTransaction.update({ where: { id: t.id }, data: { createdAt: at } });
    }
    return t.id as string;
  }
  async function customer(name: string, phone: string) {
    return (
      await prisma.user.create({
        data: {
          role: "CUSTOMER",
          phone,
          authMethod: "PHONE",
          customer: { create: { name, governorate: "إدلب", governorateId } },
        },
      })
    ).id;
  }
  async function financialSnapshot() {
    const [t, c, l, s] = await Promise.all([
      prisma.loyaltyTransaction.findMany({ orderBy: { id: "asc" } }),
      prisma.customerProfile.findMany({ orderBy: { userId: "asc" }, select: { userId: true, pointsBalance: true, pointRemainderSyp: true } }),
      prisma.pointsLedgerEntry.findMany({ orderBy: { id: "asc" } }),
      prisma.merchantSettlement.findMany({ orderBy: { id: "asc" } }),
    ]);
    return { t, c, l, s };
  }

  beforeAll(async () => {
    const [{ db }] = await prisma.$queryRaw<{ db: string }[]>`SELECT current_database() AS db`;
    if (db !== process.env.INTEGRATION_DB_NAME) throw new Error(`connected to ${db}`);
  });
  afterAll(() => prisma.$disconnect());
  beforeEach(async () => {
    await prisma.$executeRawUnsafe(
      'TRUNCATE "User", "Governorate", "Store", "PlatformSettings", "InsightSettings", "FinancialAlert", "MerchantSettlement" CASCADE',
    );
    merchantIds.length = 0;
    storeIds.length = 0;
    await prisma.platformSettings.create({ data: { id: 1, pointValueSyp: "100.0000" } });
    governorateId = (await prisma.governorate.create({ data: { nameAr: "إدلب", isActive: true } })).id;
    for (const [i, rate] of [10, 5].entries()) {
      const store = await prisma.store.create({
        data: { name: `متجر ${i}`, category: `c${i}`, city: "x", commissionRate: rate, governorateId },
      });
      storeIds.push(store.id);
      merchantIds.push(
        (
          await prisma.user.create({
            data: { role: "MERCHANT", email: `m${i}@it.local`, merchantAccount: { create: { storeId: store.id } } },
          })
        ).id,
      );
    }
    adminId = (
      await prisma.user.create({
        data: { role: "ADMIN", email: "a@it.local", adminProfile: { create: { displayName: "سلمى" } } },
      })
    ).id;
  });

  it("segments customers from recorded purchases only, and moves them automatically", async () => {
    const high = await customer("أحمد", "+963991000001");
    const low = await customer("ليلى", "+963991000002");
    const never = await customer("سامي", "+963991000003");
    const declining = await customer("هدى", "+963991000004");
    for (let i = 0; i < 4; i++) await buy(0, high, 10_000 + i, i + 1);
    await buy(1, low, 5_000, 3);
    for (let i = 0; i < 3; i++) await buy(0, declining, 20_000, 100 + i);

    const result = await crm.segments();
    const count = (k: string) => result.segments.find((s) => s.key === k)!.count;
    expect([count("never"), count("low"), count("high")]).toEqual([1, 2, 1]);
    expect(result.declining.count).toBe(1);
    expect(result.segments.find((s) => s.key === "high")!.purchaseAmountSyp).toBe(40_006);

    const lows = await crm.customers({ segment: "low" });
    expect(lows.items.map((c) => c.id).sort()).toEqual([low, declining].sort());
    expect((await crm.customers({ segment: "declining" })).items.map((c) => c.id)).toEqual([declining]);
    expect((await crm.customers({ segment: "never" })).items.map((c) => c.id)).toEqual([never]);

    // One more purchase: "low" becomes "never"? No — "never" becomes "low".
    await buy(0, never, 1_000);
    expect((await crm.customers({ segment: "never" })).total).toBe(0);
    expect(await crm.segmentMembers(["high", "declining"])).toEqual(expect.arrayContaining([high, declining]));

    // Thresholds are configurable.
    await settings.update({ highFrequencyMinPurchases: 2 });
    expect((await crm.customers({ segment: "high" })).total).toBe(1);
  });

  it("searches, sorts and pages the customer list", async () => {
    for (let i = 0; i < 7; i++) await customer(`زبون ${i}`, `+96399200000${i}`);
    const page = await crm.customers({ sort: "name", order: "asc", page: 2, pageSize: 3 });
    expect(page.total).toBe(7);
    expect(page.items.map((c) => c.name)).toEqual(["زبون 3", "زبون 4", "زبون 5"]);
    expect((await crm.customers({ q: "2000005" })).items.map((c) => c.name)).toEqual(["زبون 5"]);
  });

  it("lists possible duplicates without merging anything, and keeps authored notes", async () => {
    const a = await customer("محمد أحمد", "+963993000001");
    const b = await customer("محمد احمد", "+963993000002");
    const before = await prisma.user.count();
    const { items } = await crm.duplicates();
    expect(items).toEqual([
      expect.objectContaining({ reason: "same_name_governorate", customers: expect.arrayContaining([expect.objectContaining({ id: a }), expect.objectContaining({ id: b })]) }),
    ]);
    expect(await prisma.user.count()).toBe(before);

    const note = await crm.addNote(adminId, a, "  اتصل بخصوص حسابه الثاني  ");
    expect(note).toEqual(expect.objectContaining({ authorName: "سلمى", body: "اتصل بخصوص حسابه الثاني", authorUserId: adminId }));
    expect((await crm.notes(a)).items).toHaveLength(1);
    await crm.deleteNote(a, note.id);
    expect((await crm.notes(a)).items).toHaveLength(0);
  });

  it("reports stored figures, separates settled and outstanding, and changes nothing", async () => {
    const c = await customer("أحمد", "+963991000001");
    // Not backdated: a purchase can never predate its store's first settlement period.
    await buy(0, c, 100_000); // rate 10 -> commission 10,000, share 5,000
    await buy(1, c, 30_001); //  rate 5  -> commission 1,500 (round), share 750
    await admin.settleStore(adminId, { storeId: storeIds[0] } as never);
    await buy(0, c, 50_000); //    after the settlement: outstanding

    const before = await financialSnapshot();
    const summary = await finance.summary({});
    expect(summary).toEqual(
      expect.objectContaining({
        transactionCount: 3,
        salesSyp: 180_001,
        commissionSyp: 16_500,
        customerRewardsSyp: 8_250,
        platformIncomeSyp: 8_250,
        settledCommissionSyp: 10_000,
        outstandingCommissionSyp: 6_500,
        outstandingReceivableSyp: 6_500,
      }),
    );
    expect(summary.settlementsCompletedInRange).toEqual({ count: 1, commissionSyp: 10_000, salesSyp: 100_000 });

    const stores = await finance.stores({});
    expect(stores.items.map((s) => [s.storeName, s.salesSyp, s.platformIncomeSyp, s.outstandingReceivableSyp])).toEqual([
      ["متجر 0", 150_000, 7_500, 5_000],
      ["متجر 1", 30_001, 750, 1_500],
    ]);
    const days = await finance.timeseries("day", { from: new Date(Date.now() - 3 * DAY), to: new Date(Date.now() + 1000) });
    expect(days.items.reduce((s, d) => s + d.salesSyp, 0)).toBe(180_001);
    expect(days.items.length).toBeGreaterThanOrEqual(4);
    expect(days.items.filter((d) => d.transactionCount === 0).length).toBeGreaterThanOrEqual(3);
    const monthly = await finance.monthly(2);
    expect(monthly.months).toHaveLength(2);

    const recon = await finance.reconciliation();
    expect(recon.totalIssues).toBe(0);
    expect(recon.transactionsChecked).toBe(3);

    const file = await exports.build("stores", {});
    expect(file.data.subarray(0, 2).toString()).toBe("PK");
    expect(unzipEntry(file.data, "xl/worksheets/sheet1.xml")).toContain("متجر 0");
    expect(unzipEntry(file.data, "xl/workbook.xml")).toContain("ترتيب المحلات");
    await exports.build("daily", { from: new Date(Date.now() - 2 * DAY), to: new Date() });
    await exports.build("transactions", {});

    expect(await financialSnapshot()).toEqual(before);
  });

  it("finds balance, formula and duplicate problems as review alerts only", async () => {
    const c = await customer("أحمد", "+963991000001");
    const first = await buy(0, c, 70_000);
    const second = await buy(0, c, 70_000); // same customer, store and amount, minutes apart
    expect((await finance.reconciliation()).totalIssues).toBe(0);

    // Test-only corruption of the disposable database.
    await prisma.customerProfile.update({ where: { userId: c }, data: { pointsBalance: { increment: 5 } } });
    // Keeps the database's own split check (share + platform = commission).
    await prisma.loyaltyTransaction.update({ where: { id: first }, data: { commissionAmountSyp: 7001, platformRevenueSyp: 3501 } });
    const recon = await finance.reconciliation();
    expect(recon.customersWithBalanceMismatch).toBe(1);
    expect(recon.transactionFormulaMismatches).toBe(1);

    const before = await financialSnapshot();
    const scan = await finance.scanAlerts();
    expect(scan.newAlerts).toBeGreaterThanOrEqual(3);
    const alerts = await finance.alerts({ status: "OPEN" });
    const kinds = alerts.items.map((a) => a.kind).sort();
    expect(kinds).toEqual(expect.arrayContaining(["BALANCE_MISMATCH", "DUPLICATE_PURCHASE", "TRANSACTION_MISMATCH"]));
    const dup = alerts.items.find((a) => a.kind === "DUPLICATE_PURCHASE")!;
    expect(dup.transactionIds.sort()).toEqual([first, second].sort());
    expect(dup.customerName).toBe("أحمد");

    // Rescanning never duplicates, and a reviewed alert stays reviewed.
    await finance.reviewAlert(adminId, dup.id, "DISMISSED", "فاتورتان حقيقيتان");
    expect((await finance.scanAlerts()).newAlerts).toBe(0);
    expect((await prisma.financialAlert.findUniqueOrThrow({ where: { id: dup.id } })).status).toBe("DISMISSED");
    // Detection changed no financial data.
    expect(await financialSnapshot()).toEqual(before);
  });

  it("reconciliation follows the settlement rules when monthly and cycle settlements are mixed", async () => {
    // The store exists before its (backdated) purchases, as in real data.
    await prisma.store.update({ where: { id: storeIds[0] }, data: { createdAt: new Date(Date.now() - 200 * DAY) } });
    const c = await customer("أحمد", "+963991000001");
    // A purchase in the middle of a month that is already over.
    const monthStart = new Date(Date.UTC(new Date().getUTCFullYear(), new Date().getUTCMonth() - 2, 1));
    const inOldMonth = await buy(0, c, 100_000);
    await prisma.loyaltyTransaction.update({ where: { id: inOldMonth }, data: { createdAt: new Date(monthStart.getTime() + 10 * DAY) } });
    await buy(0, c, 40_000, 2);
    await buy(0, c, 25_000);

    const monthKey = monthStart.toISOString().slice(0, 7);
    const monthly = await admin.runMonthlySettlement(adminId, { month: monthKey });
    expect(monthly.merchants.find((m) => m.storeId === storeIds[0])?.status).toBe("settled");
    // The cycle settlement leaves out the month that was settled monthly.
    const cycle = await admin.settleStore(adminId, { storeId: storeIds[0] } as never);
    expect(cycle).toMatchObject({ transactionCount: 2, totalSalesSyp: 65_000, commissionDueSyp: 6_500 });

    const recon = await finance.reconciliation();
    expect(recon).toMatchObject({ totalIssues: 0, settlementMismatches: 0, doubleSettledStores: 0 });
    const summary = await finance.summary({});
    expect(summary).toMatchObject({ settledCommissionSyp: 16_500, outstandingCommissionSyp: 0 });

    // A tampered settlement total is still detected.
    await prisma.merchantSettlement.update({ where: { id: cycle.id }, data: { transactionCount: 3 } });
    const tampered = await finance.reconciliation();
    expect(tampered.settlementMismatches).toBe(1);
    expect(tampered.issues[0]).toMatchObject({ kind: "SETTLEMENT_MISMATCH", settlementId: cycle.id });
  });
});
