import { PrismaClient } from "@prisma/client";
import { randomUUID } from "node:crypto";
import { EngagementService } from "../../src/engagement/engagement.service";
import { CrmService } from "../../src/insights/crm.service";
import { InsightSettingsService } from "../../src/insights/insight-settings.service";

/**
 * Phase 6 against REAL PostgreSQL: feature flags (off by default), usage
 * events with de-duplication, verified-purchase ratings and personalised
 * offer ordering. Skipped unless INTEGRATION_DB_NAME / DATABASE_URL point at
 * the disposable database on 127.0.0.1:55433. THE TABLES USED HERE ARE EMPTIED.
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
jest.setTimeout(90_000);

describePg("customer engagement against real PostgreSQL", () => {
  const prisma = new PrismaClient();
  const settings = new InsightSettingsService(prisma as never);
  const engagement = new EngagementService(prisma as never, new CrmService(prisma as never, settings));
  let customer: string;
  let other: string;
  let adminId: string;
  let near: string;
  let bought: string;
  let far: string;
  let merchantAccountId: string;
  let cityA: string;

  const event = (name: string, extra: Record<string, unknown> = {}) => ({
    eventId: randomUUID(),
    name,
    occurredAt: new Date().toISOString(),
    ...extra,
  }) as never;
  async function purchase(storeId: string, customerId: string) {
    await prisma.loyaltyTransaction.create({
      data: {
        storeId, customerId, merchantAccountId, amountSyp: 10_000n, commissionRateSnapshot: "10",
        commissionAmountSyp: 1_000n, customerShareSyp: 500n, platformRevenueSyp: 500n,
        pointValueSypSnapshot: "100", customerPointsEarned: 5n, idempotencyKey: randomUUID(),
      },
    });
  }

  beforeAll(async () => {
    const [{ db }] = await prisma.$queryRaw<{ db: string }[]>`SELECT current_database() AS db`;
    if (db !== process.env.INTEGRATION_DB_NAME) throw new Error(`connected to ${db}`);
  });
  afterAll(() => prisma.$disconnect());
  beforeEach(async () => {
    await prisma.$executeRawUnsafe('TRUNCATE "User", "Governorate", "Store", "FeatureFlag", "InsightSettings" CASCADE');
    adminId = (await prisma.user.create({ data: { role: "ADMIN", email: "a@it.test", passwordHash: "x" } })).id;
    const govA = (await prisma.governorate.create({ data: { nameAr: "إدلب", isActive: true } })).id;
    const govB = (await prisma.governorate.create({ data: { nameAr: "حلب", isActive: true } })).id;
    cityA = (await prisma.city.create({ data: { governorateId: govA, nameAr: "سرمدا" } })).id;
    near = (await prisma.store.create({ data: { name: "قريب", category: "a", city: "x", commissionRate: 10, governorateId: govA, cityId: cityA } })).id;
    bought = (await prisma.store.create({ data: { name: "اشتريت منه", category: "b", city: "y", commissionRate: 10, governorateId: govB } })).id;
    far = (await prisma.store.create({ data: { name: "بعيد", category: "c", city: "z", commissionRate: 10, governorateId: govB } })).id;
    for (const [storeId, title] of [[far, "عرض بعيد"], [near, "عرض قريب"], [bought, "عرض متجرك"]]) {
      await prisma.storeOffer.create({ data: { storeId, title } });
    }
    const merchant = await prisma.user.create({
      data: { role: "MERCHANT", email: "m@it.test", passwordHash: "x", merchantAccount: { create: { storeId: bought } } },
      include: { merchantAccount: true },
    });
    merchantAccountId = merchant.merchantAccount!.id;
    customer = (await prisma.user.create({
      data: { role: "CUSTOMER", phone: "+963900000001", authMethod: "PHONE", customer: { create: { name: "ع", governorate: "إدلب", governorateId: govA, cityId: cityA } } },
    })).id;
    other = (await prisma.user.create({
      data: { role: "CUSTOMER", phone: "+963900000002", authMethod: "PHONE", customer: { create: { name: "ب", governorate: "حلب", governorateId: govB } } },
    })).id;
    await purchase(bought, customer);
  });

  it("everything is off by default: no events stored, no ratings, no personal list", async () => {
    expect(await engagement.flags()).toEqual({ analytics: false, storeRatings: false, personalizedOffers: false, merchantTeams: false });
    expect(await engagement.ingest(customer, { sessionId: "session-0001", events: [event("app_open")] })).toEqual({ accepted: 0, enabled: false });
    expect(await prisma.appEvent.count()).toBe(0);
    await expect(engagement.rate(customer, bought, 5)).rejects.toThrow("not available");
    expect(await engagement.forYou(customer)).toEqual({ enabled: false, items: [] });
  });

  it("usage events: notification opens once per notification, app opens once per session", async () => {
    await engagement.setFlags(adminId, { analytics: true });
    const broadcastId = randomUUID();
    const batch = {
      sessionId: "session-0001",
      appVersion: "1.2.0",
      platform: "android",
      events: [
        event("app_open"),
        event("app_open"),
        event("screen_view", { screen: "home" }),
        event("store_view", { storeId: near }),
        event("offer_view", { offerId: randomUUID() }),
        event("notification_open", { broadcastId }),
        event("notification_open", { broadcastId }),
        event("screen_view", { screen: "home", occurredAt: "2020-01-01T00:00:00.000Z" }),
      ],
    };
    expect((await engagement.ingest(customer, batch)).accepted).toBe(6);
    // A retry of the same batch and a second tap add nothing.
    expect((await engagement.ingest(customer, batch)).accepted).toBe(0);
    await engagement.ingest(customer, { sessionId: "session-0002", events: [event("notification_open", { broadcastId }), event("app_open")] });
    expect(await prisma.appEvent.count({ where: { name: "notification_open" } })).toBe(1);
    expect(await prisma.appEvent.count({ where: { name: "app_open" } })).toBe(2);
    // An implausible device clock is replaced by the receive time.
    const old = await prisma.appEvent.findMany({ where: { occurredAt: { lt: new Date("2021-01-01") } } });
    expect(old).toHaveLength(0);

    const summary = await engagement.analyticsSummary({ from: new Date(Date.now() - 86_400_000), to: new Date(Date.now() + 86_400_000) });
    expect(summary).toMatchObject({ appOpens: 2, activeCustomers: 1, screenViews: 2, storeViews: 1, notificationOpens: 1 });
    expect(summary.topStores).toEqual([{ storeId: near, name: "قريب", views: 1 }]);
    expect(summary.topScreens).toEqual([{ screen: "home", views: 2 }]);
  });

  it("ratings: only after a verified purchase, one per customer and store", async () => {
    await engagement.setFlags(adminId, { storeRatings: true });
    await expect(engagement.rate(customer, near, 4)).rejects.toThrow("after a purchase");
    expect(await engagement.storeRating(customer, near)).toMatchObject({ canRate: false, myRating: null, count: 0 });
    expect(await engagement.rate(customer, bought, 4)).toMatchObject({ canRate: true, myRating: 4, average: 4, count: 1 });
    expect(await engagement.rate(customer, bought, 2)).toMatchObject({ myRating: 2, average: 2, count: 1 });
    await expect(engagement.rate(customer, bought, 6)).rejects.toThrow("1 to 5");
    await expect(prisma.$executeRawUnsafe(`UPDATE "StoreRating" SET "rating" = 9`)).rejects.toThrow();
    expect((await engagement.adminRatings()).items).toEqual([{ storeId: bought, storeName: "اشتريت منه", average: 2, count: 1 }]);
  });

  it("personalised offers: purchased stores, then city; segment targeting; content unchanged", async () => {
    await engagement.setFlags(adminId, { personalizedOffers: true });
    const list = await engagement.forYou(customer);
    expect(list.items.map((o) => o.title)).toEqual(["عرض متجرك", "عرض قريب", "عرض بعيد"]);
    expect(list.items.map((o) => o.reason)).toEqual(["purchased_store", "your_city", "popular"]);
    // Target the far offer at customers who never bought: hidden for this one, shown for the other.
    const farOffer = await prisma.storeOffer.findFirstOrThrow({ where: { storeId: far } });
    await engagement.setOfferAudience(farOffer.id, ["never"]);
    expect((await engagement.forYou(customer)).items.map((o) => o.title)).not.toContain("عرض بعيد");
    expect((await engagement.forYou(other)).items.map((o) => o.title)).toContain("عرض بعيد");
    const unchanged = await prisma.storeOffer.findUniqueOrThrow({ where: { id: farOffer.id } });
    expect(unchanged).toMatchObject({ title: "عرض بعيد", isActive: true });
    await expect(engagement.setOfferAudience(farOffer.id, ["vip"])).rejects.toThrow("Unknown segment");
  });
});
