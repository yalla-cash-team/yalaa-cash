import { ConfigService } from "@nestjs/config";
import { PrismaClient } from "@prisma/client";
import { AdminService } from "../../src/admin/admin.service";
import { DiscoverySettingsService } from "../../src/discovery/discovery-settings.service";
import { HomeAdsService } from "../../src/discovery/home-ads.service";
import { StoreMapService } from "../../src/discovery/store-map.service";
import { pngOf } from "../support/fake-discovery-prisma";

/**
 * Stores map and secondary ads against REAL PostgreSQL: the constraints, the
 * relation filters and the offer counts.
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

describePg("nearby stores against real PostgreSQL", () => {
  const prisma = new PrismaClient();
  const config = { get: () => undefined } as unknown as ConfigService;
  const settings = new DiscoverySettingsService(prisma as never, config);
  const ads = new HomeAdsService(prisma as never, settings);
  const map = new StoreMapService(prisma as never);
  const admin = new AdminService(prisma as never, {} as never, {} as never);
  let governorateId: string;
  let cityId: string;

  const addStore = (name: string, extra = {}) =>
    admin.createStore({
      name,
      category: name,
      commissionRate: 5,
      governorateId,
      cityId,
      ...extra,
    } as never);
  const addOffer = (storeId: string, extra = {}) =>
    prisma.storeOffer.create({ data: { storeId, title: "offer", ...extra } });
  const upload = {
    contentType: "image/png",
    dataBase64: pngOf(1200, 360).toString("base64"),
  };
  const activeAd = async (body: object) => {
    const { id } = await ads.create({ title: "ad", ...body } as never);
    await ads.setImage(id, upload);
    return ads.update(id, { isActive: true });
  };

  beforeEach(async () => {
    await prisma.$executeRawUnsafe(
      'TRUNCATE "HomeAd", "DiscoverySettings", "Store", "City", "Governorate" CASCADE',
    );
    governorateId = (
      await prisma.governorate.create({ data: { nameAr: "إدلب", isActive: true } })
    ).id;
    cityId = (
      await prisma.city.create({ data: { governorateId, nameAr: "مدينة إدلب" } })
    ).id;
  });
  afterAll(() => prisma.$disconnect());

  it("the database itself refuses half or impossible coordinates", async () => {
    const { id } = await addStore("a");
    const write = (latitude: number | null, longitude: number | null) =>
      prisma.store.update({ where: { id }, data: { latitude, longitude } });
    await expect(write(35.9, null)).rejects.toThrow(/Store_coordinates_check/);
    await expect(write(null, 36.6)).rejects.toThrow(/Store_coordinates_check/);
    await expect(write(95, 36.6)).rejects.toThrow(/Store_coordinates_check/);
    await expect(write(Number.NaN, 36.6)).rejects.toThrow();
    await write(35.9, 36.6);
    await write(null, null);
  });

  it("admin updates keep, set and clear the position", async () => {
    const created = await addStore("a", { latitude: 35.93, longitude: 36.63 });
    expect(created).toMatchObject({ latitude: 35.93, longitude: 36.63 });
    // An older admin app knows nothing about coordinates.
    const renamed = await admin.updateStore(created.id, { name: "b" });
    expect(renamed).toMatchObject({ name: "b", latitude: 35.93, longitude: 36.63 });
    const cleared = await admin.updateStore(created.id, {
      latitude: null,
      longitude: null,
    });
    expect(cleared).toMatchObject({ latitude: null, longitude: null, displayOrder: 1 });
  });

  it("counts only the offers customers can see", async () => {
    const now = new Date();
    const a = await addStore("a", { latitude: 35.93, longitude: 36.63 });
    await addStore("b");
    await addOffer(a.id);
    await addOffer(a.id, { endsBefore: new Date(now.getTime() + DAY) });
    await addOffer(a.id, { endsBefore: now }); // exclusive end
    await addOffer(a.id, { startsAt: new Date(now.getTime() + DAY) });
    await addOffer(a.id, { isActive: false });
    const closed = await addStore("c", { isActive: false });
    await addOffer(closed.id);

    const { items } = await map.listStores({ cityId }, now);
    expect(items.map((s) => [s.name, s.activeOfferCount, s.latitude])).toEqual([
      ["a", 2, 35.93],
      ["b", 0, null],
    ]);
    expect(JSON.stringify(items)).not.toMatch(/commission/i);
  });

  it("an offer ad survives the offer's deletion as a hidden ad", async () => {
    const store = await addStore("a");
    const offer = await addOffer(store.id);
    const ad = await activeAd({ destination: "OFFER", offerId: offer.id });
    expect((await ads.listPublic()).items).toMatchObject([
      { offerId: offer.id, store: { id: store.id, activeOfferCount: 1 } },
    ]);
    await prisma.storeOffer.delete({ where: { id: offer.id } });
    expect((await ads.listPublic()).items).toEqual([]);
    expect((await ads.listForAdmin()).items).toMatchObject([
      { id: ad.id, offerId: null, hiddenReason: "offer_unavailable" },
    ]);
  });

  it("a store ad follows the store, a map ad follows the map switch", async () => {
    const store = await addStore("a");
    await activeAd({ destination: "STORE", storeId: store.id, governorateId });
    await activeAd({ destination: "STORES_MAP" });
    expect((await ads.listPublic()).items).toEqual([]);
    expect((await ads.listPublic(governorateId)).items).toHaveLength(1);
    await settings.update({ mapEnabled: true });
    expect((await ads.listPublic(governorateId)).items).toHaveLength(2);
    await prisma.store.update({ where: { id: store.id }, data: { isActive: false } });
    expect((await ads.listPublic(governorateId)).items).toMatchObject([
      { destination: "stores_map" },
    ]);
  });

  it("the database refuses a reference that does not match the destination", async () => {
    const store = await addStore("a");
    await expect(
      prisma.homeAd.create({
        data: { title: "x", destination: "NONE", storeId: store.id },
      }),
    ).rejects.toThrow(/HomeAd_destination_check/);
    await expect(
      prisma.discoverySettings.create({ data: { id: 2 } }),
    ).rejects.toThrow(/DiscoverySettings_single_row/);
  });

  it("deleting an ad removes its image and nothing else", async () => {
    const store = await addStore("a");
    const ad = await activeAd({ destination: "STORE", storeId: store.id });
    await ads.remove(ad.id);
    expect(await prisma.homeAdImage.count()).toBe(0);
    expect(await prisma.store.count()).toBe(1);
  });
});
