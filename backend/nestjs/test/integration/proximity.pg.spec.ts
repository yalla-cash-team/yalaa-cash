import { ConfigService } from "@nestjs/config";
import { PrismaClient, UserRole } from "@prisma/client";
import { DiscoverySettingsService } from "../../src/discovery/discovery-settings.service";
import { CustomerNotificationService } from "../../src/notifications/customer-notification.service";
import { ProximityService } from "../../src/proximity/proximity.service";
import { pngOf } from "../support/fake-discovery-prisma";

/**
 * Nearby-store notifications against REAL PostgreSQL.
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
const DAY = 86_400_000;

describePg("proximity alerts against real PostgreSQL", () => {
  const prisma = new PrismaClient();
  const config = { get: () => undefined } as unknown as ConfigService;
  const settings = new DiscoverySettingsService(prisma as never, config);
  const proximity = new ProximityService(prisma as never, settings);
  const text = { title: "قريب منك", body: "مرّ علينا" };
  const upload = {
    contentType: "image/png",
    dataBase64: pngOf(1200, 360).toString("base64"),
  };
  let governorateId: string;
  let cityId: string;

  const addStore = (name: string, extra = {}) =>
    prisma.store.create({
      data: {
        name,
        category: name,
        city: "إدلب",
        cityId,
        governorateId,
        commissionRate: 5,
        latitude: 35.93,
        longitude: 36.63,
        ...extra,
      },
    });
  const addOffer = (storeId: string, extra = {}) =>
    prisma.storeOffer.create({ data: { storeId, title: "offer", ...extra } });
  const publicIds = async (now?: Date) =>
    (await proximity.publicConfig(now)).stores.map((s) => s.storeId);

  beforeEach(async () => {
    await prisma.$executeRawUnsafe(
      'TRUNCATE "ProximityBanner", "ProximityCombinedAlert", "HomeAd", "DiscoverySettings", "Store", "City", "Governorate" CASCADE',
    );
    governorateId = (
      await prisma.governorate.create({ data: { nameAr: "إدلب", isActive: true } })
    ).id;
    cityId = (
      await prisma.city.create({ data: { governorateId, nameAr: "مدينة إدلب" } })
    ).id;
    await settings.update({ mapEnabled: true });
  });
  afterAll(() => prisma.$disconnect());

  it("is completely silent until an administrator switches things on", async () => {
    const store = await addStore("a");
    // No store can notify; only the built-in text for several stores is there.
    expect(await proximity.publicConfig()).toEqual({
      enabled: true,
      banner: null,
      combined: expect.objectContaining({ title: "{count} بالقرب منك" }),
      stores: [],
    });
    expect(await proximity.adminStoreAlert(store.id)).toMatchObject({
      isEnabled: false,
      title: "",
      hiddenReason: "inactive",
    });
    expect(await proximity.adminBanner()).toMatchObject({
      isActive: false,
      buttonLabel: "فعّل الآن",
      hiddenReason: "inactive",
    });
  });

  it("publishes exactly the administrator's text, without business data", async () => {
    const store = await addStore("راما");
    await proximity.updateStoreAlert(store.id, { isEnabled: true, ...text });
    expect((await proximity.publicConfig()).stores).toEqual([
      {
        storeId: store.id,
        storeName: "راما",
        latitude: 35.93,
        longitude: 36.63,
        ...text,
        offerId: null,
        validUntil: null,
      },
    ]);
    await proximity.updateStoreAlert(store.id, { isEnabled: false, ...text });
    expect(await publicIds()).toEqual([]);
  });

  it("the nearby-stores switch stops everything and keeps the content", async () => {
    const store = await addStore("a");
    await proximity.updateStoreAlert(store.id, { isEnabled: true, ...text });
    await proximity.updateBanner({
      isActive: true,
      title: "عنوان",
      description: "وصف",
      buttonLabel: "فعّل",
    });
    await settings.update({ mapEnabled: false });
    expect(await proximity.publicConfig()).toEqual({
      enabled: false,
      banner: null,
      stores: [],
    });
    expect((await proximity.adminStoreAlert(store.id)).hiddenReason).toBe("feature_disabled");
    expect((await proximity.adminBanner()).hiddenReason).toBe("feature_disabled");
    await settings.update({ mapEnabled: true });
    expect((await proximity.publicConfig()).stores).toHaveLength(1);
    // The carousel switch hides only the banner.
    await settings.update({ homeAdsEnabled: false });
    expect(await proximity.publicConfig()).toMatchObject({ banner: null, stores: [{}] });
  });

  it("needs real coordinates and an active store", async () => {
    const enable = (id: string) =>
      proximity.updateStoreAlert(id, { isEnabled: true, ...text });
    const unpinned = await addStore("a", { latitude: null, longitude: null });
    await expect(enable(unpinned.id)).rejects.toThrow(/coordinates/);
    // The text can be prepared before the position is known.
    await proximity.updateStoreAlert(unpinned.id, { isEnabled: false, ...text });
    const closed = await addStore("b", { isActive: false });
    await expect(enable(closed.id)).rejects.toThrow(/not active/);
    await expect(
      enable("99999999-9999-4999-8999-999999999999"),
    ).rejects.toThrow(/not found/);

    const store = await addStore("c");
    await enable(store.id);
    await prisma.store.update({
      where: { id: store.id },
      data: { latitude: null, longitude: null },
    });
    expect(await publicIds()).toEqual([]);
    expect((await proximity.adminStoreAlert(store.id)).hiddenReason).toBe("no_coordinates");
    await prisma.store.update({ where: { id: store.id }, data: { isActive: false } });
    expect((await proximity.adminStoreAlert(store.id)).hiddenReason).toBe("store_unavailable");
  });

  it("a text about an offer lives exactly as long as the offer", async () => {
    const now = new Date();
    const store = await addStore("a");
    const endsBefore = new Date(now.getTime() + DAY);
    const offer = await addOffer(store.id, { endsBefore });
    await proximity.updateStoreAlert(store.id, {
      isEnabled: true,
      ...text,
      offerId: offer.id,
    });
    expect((await proximity.publicConfig(now)).stores[0]).toMatchObject({
      offerId: offer.id,
      validUntil: endsBefore.toISOString(),
    });
    expect(await publicIds(endsBefore)).toEqual([]);
    expect((await proximity.adminStoreAlert(store.id, endsBefore)).hiddenReason).toBe(
      "offer_unavailable",
    );
    // An ended offer never blocks switching off, but blocks switching on.
    const save = (isEnabled: boolean) =>
      proximity.updateStoreAlert(
        store.id,
        { isEnabled, ...text, offerId: offer.id },
        endsBefore,
      );
    await expect(save(true)).rejects.toThrow(/offer/);
    await save(false);

    await proximity.updateStoreAlert(store.id, {
      isEnabled: true,
      ...text,
      offerId: offer.id,
    });
    await prisma.storeOffer.delete({ where: { id: offer.id } });
    expect(await publicIds(now)).toEqual([]);
    expect((await proximity.adminStoreAlert(store.id)).hiddenReason).toBe("offer_unavailable");
  });

  it("refuses another store's offer, also in the database itself", async () => {
    const [a, b] = [await addStore("a"), await addStore("b")];
    const foreign = await addOffer(b.id);
    await expect(
      proximity.updateStoreAlert(a.id, {
        isEnabled: false,
        ...text,
        offerId: foreign.id,
      }),
    ).rejects.toThrow(/offer of this store/);
    await expect(
      prisma.storeProximityAlert.create({
        data: { storeId: a.id, ...text, offerId: foreign.id },
      }),
    ).rejects.toThrow(/StoreProximityAlert_offer_check/);
  });

  it("manages the banner and its picture", async () => {
    await expect(proximity.getBannerImage()).rejects.toThrow(/not found/);
    const first = await proximity.setBannerImage(upload);
    expect(first).toMatchObject({
      isActive: false,
      imageUrl: "/proximity-alerts/banner/image?v=1",
    });
    await proximity.updateBanner({
      isActive: true,
      title: "عنوان",
      description: "وصف",
      buttonLabel: "فعّل",
    });
    expect((await proximity.setBannerImage(upload)).imageUrl).toContain("v=2");
    expect((await proximity.publicConfig()).banner).toEqual({
      title: "عنوان",
      description: "وصف",
      buttonLabel: "فعّل",
      imageUrl: "/proximity-alerts/banner/image?v=2",
    });
    expect((await proximity.getBannerImage()).contentType).toBe("image/png");
    await expect(
      proximity.setBannerImage({
        contentType: "image/png",
        dataBase64: pngOf(500, 500).toString("base64"),
      }),
    ).rejects.toThrow(/1200x360/);
    const removed = await proximity.removeBannerImage();
    expect(removed).toMatchObject({ isActive: true, imageUrl: null });
    expect((await proximity.publicConfig()).banner?.imageUrl).toBeNull();
  });

  // Answers "can a new customer see old test notifications?".
  it("the text for several stores: default, saved, published, reset", async () => {
    const defaults = {
      title: "{count} بالقرب منك",
      body: "{stores}. اضغط لتشوف المتاجر والعروض القريبة.",
    };
    expect(await proximity.adminCombined()).toEqual({
      ...defaults,
      isDefault: true,
      defaults,
    });
    expect((await proximity.publicConfig()).combined).toEqual(defaults);

    const mine = { title: "{count} فيها عروض", body: "{stores} قريبة منك" };
    expect(await proximity.updateCombined(mine)).toMatchObject({
      ...mine,
      isDefault: false,
    });
    expect((await proximity.publicConfig()).combined).toEqual(mine);
    // One row only, also when saved again.
    await proximity.updateCombined({ ...mine, title: "{count} هون" });
    expect(await prisma.proximityCombinedAlert.count()).toBe(1);

    // The emergency stop hides it with everything else.
    await settings.update({ mapEnabled: false });
    expect(await proximity.publicConfig()).toEqual({
      enabled: false,
      banner: null,
      stores: [],
    });
    await settings.update({ mapEnabled: true });

    expect(await proximity.resetCombined()).toMatchObject({
      ...defaults,
      isDefault: true,
    });
    expect((await proximity.publicConfig()).combined).toEqual(defaults);
    await expect(
      prisma.proximityCombinedAlert.create({
        data: { id: 2, title: "x", body: "y" },
      }),
    ).rejects.toThrow();
  });

  it("a customer who registers later never receives earlier broadcasts", async () => {
    await prisma.$executeRawUnsafe('TRUNCATE "User", "NotificationBroadcast" CASCADE');
    const inbox = new CustomerNotificationService(prisma as never);
    const addCustomer = () => prisma.user.create({ data: { role: UserRole.CUSTOMER } });
    const old = await addCustomer();
    const broadcast = await prisma.notificationBroadcast.create({
      data: {
        idempotencyKey: "t",
        title: "تجربة",
        body: "تجربة",
        createdByUserId: old.id,
      },
    });
    await inbox.deliverBroadcast(broadcast);
    const late = await addCustomer();
    const list = (id: string) => inbox.list(id, { unreadOnly: false, limit: 50 });
    expect((await list(old.id)).items).toHaveLength(1);
    expect(await list(late.id)).toEqual({ items: [], unreadCount: 0 });
  });
});
