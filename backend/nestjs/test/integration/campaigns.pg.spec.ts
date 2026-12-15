import { PrismaClient } from "@prisma/client";
import { randomUUID } from "node:crypto";
import { CampaignService } from "../../src/campaigns/campaign.service";
import { CrmService } from "../../src/insights/crm.service";
import { InsightSettingsService } from "../../src/insights/insight-settings.service";
import { CustomerNotificationService } from "../../src/notifications/customer-notification.service";

/**
 * Notification campaigns against REAL PostgreSQL: audiences, scheduling,
 * the single-sender claim, cancellation, duplicate protection and open /
 * conversion statistics. Firebase is a stub: nothing leaves the machine.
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
jest.setTimeout(90_000);
const MIN = 60_000;
const DAY = 86_400_000;

describePg("campaigns against real PostgreSQL", () => {
  const prisma = new PrismaClient();
  const settings = new InsightSettingsService(prisma as never);
  const crm = new CrmService(prisma as never, settings);
  const inbox = new CustomerNotificationService(prisma as never);
  const fcm = {
    sendToCustomers: jest.fn(async (ids: string[]) => ({ recipients: ids.length, sent: ids.length, failed: 0, staleRemoved: 0 })),
  };
  const campaigns = new CampaignService(prisma as never, crm, settings, inbox, fcm as never);
  let adminId: string;
  let govA: string;
  let govB: string;
  let cityA: string;
  let storeId: string;
  let merchantAccountId: string;
  const ids: Record<string, string> = {};

  async function customer(key: string, gov: string, city: string | null, extra: { isActive?: boolean; deletedAt?: Date } = {}) {
    ids[key] = (
      await prisma.user.create({
        data: {
          role: "CUSTOMER",
          phone: `+9639${String(Object.keys(ids).length).padStart(8, "0")}`,
          authMethod: "PHONE",
          createdAt: new Date(Date.now() - 200 * DAY),
          ...extra,
          customer: { create: { name: key, governorate: "x", governorateId: gov, cityId: city } },
        },
      })
    ).id;
  }
  async function purchase(customerId: string, at: Date, amount = 10_000) {
    await prisma.loyaltyTransaction.create({
      data: {
        storeId, customerId, merchantAccountId, amountSyp: BigInt(amount),
        commissionRateSnapshot: "10", commissionAmountSyp: BigInt(amount / 10),
        customerShareSyp: BigInt(amount / 20), platformRevenueSyp: BigInt(amount / 20),
        pointValueSypSnapshot: "100", customerPointsEarned: 5n, idempotencyKey: randomUUID(), createdAt: at,
      },
    });
  }
  const key = () => `campaign-${randomUUID()}`;

  beforeAll(async () => {
    const [{ db }] = await prisma.$queryRaw<{ db: string }[]>`SELECT current_database() AS db`;
    if (db !== process.env.INTEGRATION_DB_NAME) throw new Error(`connected to ${db}`);
  });
  afterAll(() => prisma.$disconnect());
  beforeEach(async () => {
    fcm.sendToCustomers.mockClear();
    await prisma.$executeRawUnsafe(
      'TRUNCATE "User", "Governorate", "Store", "NotificationBroadcast", "InsightSettings", "PlatformSettings", "AppEventDailyStat" CASCADE',
    );
    for (const k of Object.keys(ids)) delete ids[k];
    adminId = (await prisma.user.create({ data: { role: "ADMIN", email: "a@it.test", passwordHash: "x" } })).id;
    govA = (await prisma.governorate.create({ data: { nameAr: "إدلب", isActive: true } })).id;
    govB = (await prisma.governorate.create({ data: { nameAr: "حلب", isActive: true } })).id;
    cityA = (await prisma.city.create({ data: { governorateId: govA, nameAr: "سرمدا" } })).id;
    const store = await prisma.store.create({ data: { name: "متجر", category: "c", city: "x", commissionRate: 10, governorateId: govA } });
    storeId = store.id;
    const merchant = await prisma.user.create({
      data: { role: "MERCHANT", email: "m@it.test", passwordHash: "x", merchantAccount: { create: { storeId } } },
      include: { merchantAccount: true },
    });
    merchantAccountId = merchant.merchantAccount!.id;
    await customer("never", govA, cityA);
    await customer("buyer", govA, null);
    await customer("frequent", govB, null);
    await customer("inactive", govA, cityA, { isActive: false });
    await customer("deleted", govA, cityA, { deletedAt: new Date() });
    await purchase(ids.buyer, new Date(Date.now() - 10 * DAY));
    for (let i = 0; i < 5; i++) await purchase(ids.frequent, new Date(Date.now() - (i + 1) * DAY));
  });

  it("resolves audiences: all, one customer, segments combined, city filter (active only, deduplicated)", async () => {
    const all = await campaigns.resolve({ kind: "ALL" });
    expect(all.sort()).toEqual([ids.never, ids.buyer, ids.frequent].sort());
    expect(await campaigns.resolve({ kind: "CUSTOMER", customerId: ids.buyer })).toEqual([ids.buyer]);
    expect(await campaigns.resolve({ kind: "CUSTOMER", customerId: ids.inactive })).toEqual([]);
    const combined = await campaigns.resolve({ kind: "SEGMENTS", segments: ["never", "high", "never" as never] });
    expect(combined.sort()).toEqual([ids.never, ids.frequent].sort());
    expect(await campaigns.resolve({ kind: "ALL", cityId: cityA })).toEqual([ids.never]);
    expect((await campaigns.resolve({ kind: "SEGMENTS", segments: ["low", "high"], governorateId: govB }))).toEqual([ids.frequent]);
    const preview = await campaigns.preview({ kind: "SEGMENTS", segments: ["never", "high"] });
    expect(preview).toMatchObject({ recipients: 2, withDevice: 0 });
    expect(preview.label).toContain("لم يشتروا بعد");
  });

  it("an immediate campaign reaches exactly its audience once; history shows statistics", async () => {
    const sent = await campaigns.create(adminId, {
      title: "عرض", body: "نص", idempotencyKey: key(), audience: { kind: "SEGMENTS", segments: ["never"] },
    });
    expect(sent).toMatchObject({ status: "SENT", recipientCount: 1, pushAccepted: 1, audienceLabel: "لم يشتروا بعد" });
    expect(fcm.sendToCustomers).toHaveBeenCalledWith([ids.never], expect.objectContaining({ data: { type: "broadcast", broadcastId: sent.id } }));
    const rows = await prisma.customerNotification.findMany({ where: { broadcastId: sent.id } });
    expect(rows.map((r) => r.userId)).toEqual([ids.never]);
    expect(rows[0].expiresAt).not.toBeNull();
    const list = await campaigns.list({ page: 1, pageSize: 20 });
    expect(list.items[0]).toMatchObject({ id: sent.id, delivered: 1, opened: 0 });
  });

  it("protects against duplicate sending: idempotency key, identical content and empty audiences", async () => {
    const k = key();
    const first = await campaigns.create(adminId, { title: "أ", body: "ب", idempotencyKey: k, audience: { kind: "ALL" } });
    const again = await campaigns.create(adminId, { title: "أ", body: "ب", idempotencyKey: k, audience: { kind: "ALL" } });
    expect(again.id).toBe(first.id);
    await expect(
      campaigns.create(adminId, { title: "أ", body: "ب", idempotencyKey: key(), audience: { kind: "ALL" } }),
    ).rejects.toThrow("identical campaign");
    await expect(
      campaigns.create(adminId, { title: "ج", body: "د", idempotencyKey: key(), audience: { kind: "ALL", cityId: randomUUID() } }),
    ).rejects.toThrow("No customers match");
    expect(fcm.sendToCustomers).toHaveBeenCalledTimes(1);
    expect(await prisma.customerNotification.count()).toBe(3);
  });

  it("scheduled: waits, sends once even with concurrent runners, and can be cancelled before", async () => {
    const now = new Date();
    const at = new Date(now.getTime() + 30 * MIN);
    const scheduled = await campaigns.create(adminId, { title: "لاحقاً", body: "نص", idempotencyKey: key(), audience: { kind: "ALL" }, scheduledAt: at.toISOString() }, now);
    expect(scheduled.status).toBe("SCHEDULED");
    expect(await campaigns.runDue(new Date(now.getTime() + 10 * MIN))).toBe(0);
    expect(await prisma.customerNotification.count()).toBe(0);

    const due = new Date(now.getTime() + 31 * MIN);
    await Promise.all([campaigns.runDue(due), campaigns.runDue(due), campaigns.send(scheduled.id, due)]);
    expect(fcm.sendToCustomers).toHaveBeenCalledTimes(1);
    expect(await prisma.customerNotification.count({ where: { broadcastId: scheduled.id } })).toBe(3);
    expect((await campaigns.detail(scheduled.id)).status).toBe("SENT");
    await expect(campaigns.cancel(adminId, scheduled.id)).rejects.toThrow("Only a scheduled campaign");

    const other = await campaigns.create(adminId, { title: "ألغِ", body: "نص", idempotencyKey: key(), audience: { kind: "ALL" }, scheduledAt: at.toISOString() }, now);
    const cancelled = await campaigns.cancel(adminId, other.id);
    expect(cancelled.status).toBe("CANCELLED");
    await campaigns.runDue(due);
    expect(await prisma.customerNotification.count({ where: { broadcastId: other.id } })).toBe(0);
    await expect(
      campaigns.create(adminId, { title: "س", body: "ص", idempotencyKey: key(), audience: { kind: "ALL" }, scheduledAt: new Date(now.getTime() + 10_000).toISOString() }, now),
    ).rejects.toThrow("at least one minute");
  });

  it("an interrupted send is marked failed, never re-sent", async () => {
    const record = await prisma.notificationBroadcast.create({
      data: { idempotencyKey: key(), title: "ع", body: "ن", createdByUserId: adminId, status: "SENDING", sendStartedAt: new Date(Date.now() - 20 * MIN) },
    });
    await campaigns.runDue();
    const after = await prisma.notificationBroadcast.findUniqueOrThrow({ where: { id: record.id } });
    expect(after.status).toBe("FAILED");
    expect(fcm.sendToCustomers).not.toHaveBeenCalled();
  });

  it("opens and conversions: purchase within the window after opening, nothing else", async () => {
    const sent = await campaigns.create(adminId, { title: "تحويل", body: "نص", idempotencyKey: key(), audience: { kind: "ALL" } });
    const rows = await prisma.customerNotification.findMany({ where: { broadcastId: sent.id } });
    const openedAt = new Date(Date.now() + 1000);
    const neverRow = rows.find((r) => r.userId === ids.never)!;
    const buyerRow = rows.find((r) => r.userId === ids.buyer)!;
    await inbox.markRead(ids.never, neverRow.id, openedAt);
    await inbox.markRead(ids.buyer, buyerRow.id, openedAt);
    await purchase(ids.never, new Date(openedAt.getTime() + 2 * DAY), 25_000); // converts
    await purchase(ids.never, new Date(openedAt.getTime() + 3 * DAY), 5_000); // same customer, counted once
    await purchase(ids.buyer, new Date(openedAt.getTime() + 9 * DAY)); // outside the 7-day window
    await purchase(ids.frequent, new Date(openedAt.getTime() + 1 * DAY)); // never opened it

    const detail = await campaigns.detail(sent.id);
    expect(detail).toMatchObject({ delivered: 3, opened: 2 });
    expect(detail.conversion).toEqual({
      windowDays: 7,
      method: "purchase within the window after opening",
      convertedCustomers: 1,
      purchases: 2,
      amountSyp: 30_000,
      recipientsWhoPurchased: 2,
    });
    // Reading and expiry never remove the statistics.
    expect(await prisma.customerNotification.count({ where: { broadcastId: sent.id } })).toBe(3);

    // Push taps: recent detailed rows plus anonymous totals archived after 90 days.
    await prisma.appEvent.create({
      data: { userId: ids.never, sessionId: "session-0001", name: "notification_open", broadcastId: sent.id, dedupKey: randomUUID(), occurredAt: new Date() },
    });
    await prisma.appEventDailyStat.create({
      data: { day: new Date("2026-01-10"), name: "notification_open", dimension: "broadcast", ref: sent.id, events: 4, customers: 4 },
    });
    expect((await campaigns.detail(sent.id)).openEvents).toBe(5);
  });
});
