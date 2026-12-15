import { PrismaClient } from "@prisma/client";
import { CustomerNotificationService } from "../../src/notifications/customer-notification.service";

/**
 * Notification inbox visibility against REAL PostgreSQL: 24-hour expiry,
 * legacy rows without expiresAt, the registration-date rule and the badge
 * count. Skipped unless INTEGRATION_DB_NAME / DATABASE_URL point at the
 * disposable database on 127.0.0.1:55433. THE TABLES USED HERE ARE EMPTIED.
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
jest.setTimeout(60_000);
const HOUR = 3_600_000;

describePg("customer inbox visibility against real PostgreSQL", () => {
  const prisma = new PrismaClient();
  const inbox = new CustomerNotificationService(prisma as never);

  async function customer(phone: string, createdAt: Date) {
    return (
      await prisma.user.create({
        data: { role: "CUSTOMER", phone, authMethod: "PHONE", createdAt },
      })
    ).id;
  }
  async function broadcast(title: string, createdAt: Date) {
    return prisma.notificationBroadcast.create({
      data: {
        idempotencyKey: `it-${title}-${createdAt.getTime()}`,
        title,
        body: `${title} body`,
        createdByUserId: "00000000-0000-4000-8000-000000000001",
        createdAt,
      },
    });
  }

  beforeAll(async () => {
    const [{ db }] = await prisma.$queryRaw<{ db: string }[]>`SELECT current_database() AS db`;
    if (db !== process.env.INTEGRATION_DB_NAME) throw new Error(`connected to ${db}`);
  });
  afterAll(() => prisma.$disconnect());
  beforeEach(async () => {
    await prisma.$executeRawUnsafe('TRUNCATE "User", "NotificationBroadcast" CASCADE');
  });

  it("expires after 24 hours, ignores pre-registration rows and keeps every row", async () => {
    const t0 = new Date("2026-12-01T10:00:00Z");
    const veteran = await customer("+963900000001", new Date("2026-11-01T00:00:00Z"));
    const b1 = await broadcast("first", t0);
    await inbox.deliverBroadcast(b1, { now: t0 });
    // Inbox rows get their createdAt from the database clock; pin it to t0.
    await prisma.customerNotification.updateMany({ where: { broadcastId: b1.id }, data: { createdAt: t0 } });

    // A customer who registers afterwards never sees it, even with a row.
    const newcomer = await customer("+963900000002", new Date(t0.getTime() + HOUR));
    await prisma.customerNotification.create({
      data: { userId: newcomer, broadcastId: b1.id, title: "first", body: "x", createdAt: t0, expiresAt: new Date(t0.getTime() + 24 * HOUR) },
    });

    // A legacy row (expiresAt NULL) from before the column existed.
    const legacy = await broadcast("legacy", new Date(t0.getTime() - 2 * HOUR));
    await prisma.customerNotification.create({
      data: { userId: veteran, broadcastId: legacy.id, title: "legacy", body: "y", createdAt: legacy.createdAt },
    });

    const at = (hours: number) => new Date(t0.getTime() + hours * HOUR);
    let v = await inbox.list(veteran, { unreadOnly: true, limit: 50 }, at(1));
    expect(v.items.map((i) => i.title)).toEqual(["first", "legacy"]);
    expect(v.unreadCount).toBe(2);
    expect((await inbox.list(newcomer, { unreadOnly: false, limit: 50 }, at(2))).items).toEqual([]);

    // The legacy row expires 24h after its delivery, the new one 24h after t0.
    v = await inbox.list(veteran, { unreadOnly: true, limit: 50 }, at(22.5));
    expect(v.items.map((i) => i.title)).toEqual(["first"]);
    expect(v.unreadCount).toBe(1);
    v = await inbox.list(veteran, { unreadOnly: false, limit: 50 }, at(24));
    expect(v.items).toEqual([]);
    expect(v.unreadCount).toBe(0);

    // Expiry hides, it never deletes: statistics still see every copy.
    expect(await prisma.customerNotification.count()).toBe(3);
  });

  it("reading updates the badge at once and the read item never comes back", async () => {
    const t0 = new Date();
    const id = await customer("+963900000003", new Date(t0.getTime() - HOUR));
    const b = await broadcast("one", t0);
    await inbox.deliverBroadcast(b);
    const [item] = (await inbox.list(id, { unreadOnly: true, limit: 50 })).items;
    const read = await inbox.markRead(id, item.id);
    expect(read.unreadCount).toBe(0);
    expect((await inbox.list(id, { unreadOnly: true, limit: 50 })).items).toEqual([]);
    await inbox.deliverBroadcast(b); // a retried delivery adds no duplicate
    expect(await prisma.customerNotification.count({ where: { userId: id } })).toBe(1);
    expect((await inbox.list(id, { unreadOnly: true, limit: 50 })).unreadCount).toBe(0);
  });
});
