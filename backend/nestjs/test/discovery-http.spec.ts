import { INestApplication, ValidationPipe } from "@nestjs/common";
import { ConfigService } from "@nestjs/config";
import { APP_GUARD } from "@nestjs/core";
import { JwtService } from "@nestjs/jwt";
import { Test } from "@nestjs/testing";
import { UserRole } from "@prisma/client";
import { json } from "express";
import { JwtAuthGuard } from "../src/auth/guards/jwt-auth.guard";
import { RolesGuard } from "../src/auth/guards/roles.guard";
import { AdminDiscoveryController } from "../src/discovery/admin-discovery.controller";
import { DiscoverySettingsService } from "../src/discovery/discovery-settings.service";
import { HomeAdsService } from "../src/discovery/home-ads.service";
import { MapTileService } from "../src/discovery/map-tile.service";
import { PublicDiscoveryController } from "../src/discovery/public-discovery.controller";
import { StoreMapService } from "../src/discovery/store-map.service";
import { PrismaService } from "../src/prisma/prisma.service";
import { StoresController } from "../src/stores/stores.controller";
import { StoresService } from "../src/stores/stores.service";
import {
  CITY_IDLIB,
  createFakeDiscoveryPrisma,
  FakeDiscoveryPrisma,
  GOV_ALEPPO,
  GOV_IDLIB,
  MISSING_ID,
  OFFER_EXPIRED,
  OFFER_LIVE,
  OFFER_OF_INACTIVE_STORE,
  OFFER_OFF,
  OFFER_SCHEDULED,
  pngOf,
  STORE_INACTIVE,
  STORE_NO_CITY,
  STORE_NO_GPS,
  STORE_PINNED,
} from "./support/fake-discovery-prisma";

/**
 * The discovery endpoints behind the real JwtAuthGuard, RolesGuard and
 * ValidationPipe (same options as main.ts). Listens on 127.0.0.1 only.
 */

const TOKENS: Record<string, { sub: string; role: UserRole }> = {
  "admin-token": { sub: "u-admin", role: UserRole.ADMIN },
  "customer-token": { sub: "u-customer", role: UserRole.CUSTOMER },
  "merchant-token": { sub: "u-merchant", role: UserRole.MERCHANT },
};
const API_KEY = "test-key-123";
const TEMPLATE =
  "https://maps.example.com/v1/tile/{z}/{x}/{y}{r}.png?apiKey={apiKey}";

let app: INestApplication;
let baseUrl: string;
let prisma: FakeDiscoveryPrisma;
let apiKey: string | undefined;

beforeEach(async () => {
  apiKey = API_KEY;
  prisma = createFakeDiscoveryPrisma();
  const moduleRef = await Test.createTestingModule({
    // Same controller order as AppModule: the store routes come first.
    controllers: [
      StoresController,
      AdminDiscoveryController,
      PublicDiscoveryController,
    ],
    providers: [
      StoresService,
      HomeAdsService,
      StoreMapService,
      DiscoverySettingsService,
      MapTileService,
      {
        provide: PrismaService,
        useValue: Object.assign(prisma, {
          user: {
            findUnique: async ({ where }: any) => {
              const t = Object.values(TOKENS).find((x) => x.sub === where.id);
              return t ? { id: t.sub, role: t.role, isActive: true } : null;
            },
          },
        }),
      },
      {
        provide: ConfigService,
        useValue: {
          get: (name: string) =>
            name === "MAP_TILE_API_KEY" ? apiKey : undefined,
        },
      },
      {
        provide: JwtService,
        useValue: {
          verifyAsync: async (token: string) => {
            if (!TOKENS[token]) throw new Error("invalid token");
            return TOKENS[token];
          },
        },
      },
      { provide: APP_GUARD, useClass: JwtAuthGuard },
      { provide: APP_GUARD, useClass: RolesGuard },
    ],
  }).compile();
  app = moduleRef.createNestApplication({ bodyParser: false });
  app.use(json({ limit: "1mb" }));
  app.useGlobalPipes(
    new ValidationPipe({
      whitelist: true,
      transform: true,
      forbidNonWhitelisted: true,
    }),
  );
  await app.listen(0, "127.0.0.1");
  baseUrl = (await app.getUrl()).replace("[::1]", "127.0.0.1");
});
afterEach(() => app.close());

async function call(
  method: string,
  path: string,
  options: { token?: string; body?: unknown } = {},
) {
  const response = await fetch(`${baseUrl}${path}`, {
    method,
    headers: {
      ...(options.token ? { authorization: `Bearer ${options.token}` } : {}),
      ...(options.body !== undefined
        ? { "content-type": "application/json" }
        : {}),
    },
    body: options.body === undefined ? undefined : JSON.stringify(options.body),
  });
  const isJson = response.headers.get("content-type")?.includes("json");
  const body: any = isJson
    ? await response.json()
    : Buffer.from(await response.arrayBuffer());
  return { status: response.status, headers: response.headers, body };
}

const admin = (method: string, path: string, body?: unknown) =>
  call(method, path, { token: "admin-token", body });
const image = (width = 1200, height = 360) => ({
  contentType: "image/png",
  dataBase64: pngOf(width, height).toString("base64"),
});
const adTitles = async (query = "") =>
  (await call("GET", `/home-ads${query}`)).body.items.map((a: any) => a.title);

async function createAd(body: Record<string, unknown>, activate = true) {
  const created = await admin("POST", "/admin/home-ads", {
    title: "إعلان",
    destination: "NONE",
    ...body,
  });
  expect(created.status).toBe(201);
  const id: string = created.body.id;
  if (activate) {
    expect((await admin("POST", `/admin/home-ads/${id}/image`, image())).status).toBe(200);
    expect(
      (await admin("PATCH", `/admin/home-ads/${id}`, { isActive: true })).status,
    ).toBe(200);
  }
  return id;
}

describe("authorization", () => {
  const routes: Array<[string, string, unknown]> = [
    ["GET", "/admin/home-ads", undefined],
    ["POST", "/admin/home-ads", { title: "إعلان", destination: "NONE" }],
    ["PATCH", `/admin/home-ads/${MISSING_ID}`, { title: "إعلان" }],
    ["DELETE", `/admin/home-ads/${MISSING_ID}`, undefined],
    ["POST", `/admin/home-ads/${MISSING_ID}/image`, image()],
    ["GET", "/admin/discovery-settings", undefined],
    ["PATCH", "/admin/discovery-settings", { mapEnabled: true }],
  ];
  it.each(routes)("%s %s is admin-only", async (method, path, body) => {
    expect((await call(method, path, { body })).status).toBe(401);
    for (const token of ["customer-token", "merchant-token"]) {
      expect((await call(method, path, { body, token })).status).toBe(403);
    }
    expect(prisma._db.ads).toHaveLength(0);
    expect(prisma._db.settings).toBeNull();
  });
});

describe("advertisement management", () => {
  it("creates inactive, needs an image to activate, then shows it", async () => {
    const id = await createAd({ title: "بدون وجهة" }, false);
    expect(await adTitles()).toEqual([]);
    const early = await admin("PATCH", `/admin/home-ads/${id}`, { isActive: true });
    expect(early.status).toBe(400);
    expect(early.body.message).toMatch(/image/i);

    const uploaded = await admin("POST", `/admin/home-ads/${id}/image`, image());
    expect(uploaded.body.imageUrl).toBe(`/home-ads/${id}/image?v=1`);
    const active = await admin("PATCH", `/admin/home-ads/${id}`, { isActive: true });
    expect(active.body).toMatchObject({ isActive: true, hiddenReason: null });

    const { body } = await call("GET", "/home-ads");
    expect(body.items).toEqual([
      {
        id,
        title: "بدون وجهة",
        imageUrl: `/home-ads/${id}/image?v=1`,
        destination: "none",
        store: null,
        offerId: null,
      },
    ]);
    const served = await call("GET", `/home-ads/${id}/image?v=1`);
    expect(served.status).toBe(200);
    expect(served.headers.get("content-type")).toBe("image/png");
    expect(served.headers.get("cross-origin-resource-policy")).toBe("cross-origin");
    expect(served.body.equals(pngOf(1200, 360))).toBe(true);
  });

  it("edits, deactivates, orders and deletes only the addressed ad", async () => {
    const first = await createAd({ title: "ثاني", displayOrder: 2 });
    await createAd({ title: "أول", displayOrder: 1 });
    expect(await adTitles()).toEqual(["أول", "ثاني"]);

    await admin("PATCH", `/admin/home-ads/${first}`, { displayOrder: 0, title: "جديد" });
    expect(await adTitles()).toEqual(["جديد", "أول"]);
    await admin("PATCH", `/admin/home-ads/${first}`, { isActive: false });
    expect(await adTitles()).toEqual(["أول"]);
    const list = (await admin("GET", "/admin/home-ads")).body.items;
    expect(list[0]).toMatchObject({ title: "جديد", hiddenReason: "inactive" });

    expect((await admin("DELETE", `/admin/home-ads/${first}`)).status).toBe(200);
    expect((await admin("DELETE", `/admin/home-ads/${first}`)).status).toBe(404);
    expect(prisma._db.ads).toHaveLength(1);
    expect(prisma._db.images).toHaveLength(1);
  });

  it("targets one governorate, or all", async () => {
    await createAd({ title: "الكل" });
    await createAd({ title: "إدلب", governorateId: GOV_IDLIB });
    expect(await adTitles()).toEqual(["الكل"]);
    expect(await adTitles(`?governorateId=${GOV_IDLIB}`)).toEqual(["إدلب", "الكل"]);
    expect(await adTitles(`?governorateId=${GOV_ALEPPO}`)).toEqual(["الكل"]);
    const bad = { title: "إعلان", destination: "NONE", governorateId: MISSING_ID };
    expect((await admin("POST", "/admin/home-ads", bad)).status).toBe(400);
  });

  it.each([
    ["too narrow", image(400, 120)],
    ["too tall", image(1200, 1200)],
    ["too flat", image(2000, 200)],
    ["a fake PNG", { contentType: "image/png", dataBase64: Buffer.from("nope").toString("base64") }],
    ["a GIF", { contentType: "image/gif", dataBase64: "R0lGODlhAQAB" }],
  ])("rejects %s and keeps the previous image", async (_name, body) => {
    const id = await createAd({});
    expect((await admin("POST", `/admin/home-ads/${id}/image`, body)).status).toBe(400);
    expect(prisma._db.ads[0].imageVersion).toBe(1);
  });

  it("rejects invalid bodies and ids", async () => {
    const post = (body: unknown) => admin("POST", "/admin/home-ads", body);
    expect((await post({ title: " ", destination: "NONE" })).status).toBe(400);
    expect((await post({ title: "إعلان" })).status).toBe(400);
    expect((await post({ title: "إعلان", destination: "URL" })).status).toBe(400);
    expect(
      (await post({ title: "إعلان", destination: "NONE", isActive: true })).status,
    ).toBe(400);
    expect((await admin("PATCH", "/admin/home-ads/x", { title: "إعلان" })).status).toBe(400);
    expect(
      (await admin("PATCH", `/admin/home-ads/${MISSING_ID}`, { title: "إعلان" })).status,
    ).toBe(404);
  });
});

describe("destinations", () => {
  it.each([
    ["STORE without a store", { destination: "STORE" }],
    ["a missing store", { destination: "STORE", storeId: MISSING_ID }],
    ["an inactive store", { destination: "STORE", storeId: STORE_INACTIVE }],
    ["a store without a city", { destination: "STORE", storeId: STORE_NO_CITY }],
    ["OFFER without an offer", { destination: "OFFER" }],
    ["a missing offer", { destination: "OFFER", offerId: MISSING_ID }],
    ["an ended offer", { destination: "OFFER", offerId: OFFER_EXPIRED }],
    ["a stopped offer", { destination: "OFFER", offerId: OFFER_OFF }],
    ["an offer of a closed store", { destination: "OFFER", offerId: OFFER_OF_INACTIVE_STORE }],
    ["a store on a map ad", { destination: "STORES_MAP", storeId: STORE_PINNED }],
    ["an offer on a store ad", { destination: "STORE", storeId: STORE_PINNED, offerId: OFFER_LIVE }],
  ])("rejects %s", async (_name, body) => {
    const res = await admin("POST", "/admin/home-ads", { title: "إعلان", ...body });
    expect(res.status).toBe(400);
    expect(prisma._db.ads).toHaveLength(0);
  });

  it("a store ad carries the store without its commission and hides with it", async () => {
    await createAd({ destination: "STORE", storeId: STORE_PINNED });
    const [ad] = (await call("GET", "/home-ads")).body.items;
    expect(ad).toMatchObject({
      destination: "store",
      offerId: null,
      store: { id: STORE_PINNED, activeOfferCount: 1 },
    });
    expect(JSON.stringify(ad)).not.toMatch(/commission/i);

    prisma._db.stores.find((s) => s.id === STORE_PINNED)!.isActive = false;
    expect(await adTitles()).toEqual([]);
    const [row] = (await admin("GET", "/admin/home-ads")).body.items;
    expect(row.hiddenReason).toBe("store_unavailable");
  });

  it("an offer ad hides when the offer ends or is deleted, and can be repaired", async () => {
    const id = await createAd({ destination: "OFFER", offerId: OFFER_LIVE });
    const [ad] = (await call("GET", "/home-ads")).body.items;
    expect(ad).toMatchObject({
      destination: "offer",
      offerId: OFFER_LIVE,
      store: { id: STORE_PINNED },
    });

    const offer = prisma._db.offers.find((o) => o.id === OFFER_LIVE)!;
    offer.endsBefore = new Date(Date.now() - 1000);
    expect(await adTitles()).toEqual([]);

    // Deleted offer: the foreign key sets the reference to null.
    prisma._db.offers = prisma._db.offers.filter((o) => o !== offer);
    prisma._db.ads[0].offerId = null;
    const [row] = (await admin("GET", "/admin/home-ads")).body.items;
    expect(row).toMatchObject({ hiddenReason: "offer_unavailable", offerId: null });
    // Still manageable: rename, switch off; switching on needs a new target.
    const patch = (body: unknown) => admin("PATCH", `/admin/home-ads/${id}`, body);
    expect((await patch({ title: "اسم جديد", isActive: false })).status).toBe(200);
    expect((await patch({ isActive: true })).status).toBe(400);
    const repaired = await patch({
      destination: "STORE",
      storeId: STORE_PINNED,
      isActive: true,
    });
    expect(repaired.body).toMatchObject({ hiddenReason: null, offerId: null });
  });

  it("accepts a scheduled offer but shows its ad only once it starts", async () => {
    await createAd({ destination: "OFFER", offerId: OFFER_SCHEDULED });
    expect(await adTitles()).toEqual([]);
    prisma._db.offers.find((o) => o.id === OFFER_SCHEDULED)!.startsAt = new Date(0);
    expect(await adTitles()).toHaveLength(1);
  });

  it("a map ad needs the map; the carousel has its own switch", async () => {
    await createAd({ title: "الخريطة", destination: "STORES_MAP" });
    await createAd({ title: "صورة" });
    expect(await adTitles()).toEqual(["صورة"]);
    await admin("PATCH", "/admin/discovery-settings", { mapEnabled: true });
    expect(await adTitles()).toEqual(["صورة", "الخريطة"]);
    await admin("PATCH", "/admin/discovery-settings", { homeAdsEnabled: false });
    expect(await adTitles()).toEqual([]);
  });
});

describe("stores map", () => {
  const names = async (query = "") =>
    (await call("GET", `/stores/map${query}`)).body.items.map((s: any) => s.name);

  it("lists active stores of a city, with and without coordinates", async () => {
    const { status, body } = await call("GET", `/stores/map?cityId=${CITY_IDLIB}`);
    expect(status).toBe(200);
    expect(body.items).toEqual([
      {
        id: STORE_PINNED,
        name: "Pinned",
        category: "مطعم",
        city: "إدلب",
        cityId: CITY_IDLIB,
        governorateId: GOV_IDLIB,
        location: "",
        description: "",
        imageUrl: null,
        logoUrl: `/stores/${STORE_PINNED}/logo?v=2`,
        iconSeed: 0,
        latitude: 35.93,
        longitude: 36.63,
        // Only the live offer: not the scheduled, ended or stopped ones.
        activeOfferCount: 1,
      },
      expect.objectContaining({
        id: STORE_NO_GPS,
        latitude: null,
        longitude: null,
        activeOfferCount: 0,
      }),
    ]);
    // One query for all stores and their counts.
    expect(prisma.store.findMany).toHaveBeenCalledTimes(1);
    expect(prisma.storeOffer.findMany).not.toHaveBeenCalled();
  });

  it("filters by governorate, city and category and hides ineligible stores", async () => {
    expect(await names()).toEqual(["Pinned", "No GPS", "Aleppo", "Sarmada"]);
    expect(await names(`?governorateId=${GOV_ALEPPO}`)).toEqual(["Aleppo"]);
    expect(await names(`?governorateId=${GOV_ALEPPO}&cityId=${CITY_IDLIB}`)).toEqual([]);
    expect(
      await names(`?cityId=${CITY_IDLIB}&category=${encodeURIComponent("حلويات")}`),
    ).toEqual(["No GPS"]);
    expect((await call("GET", "/stores/map?cityId=x")).status).toBe(400);
  });

  it("never reads or returns the commission rate", async () => {
    const { body } = await call("GET", "/stores/map");
    expect(JSON.stringify(body)).not.toMatch(/commission/i);
    const args = prisma.store.findMany.mock.calls[0][0] as any;
    expect(args.select).toBeDefined();
    expect(args.select.commissionRate).toBeUndefined();
  });
});

describe("map settings", () => {
  const publicSettings = async () =>
    (await call("GET", "/stores/map/settings")).body;
  const patch = (body: unknown) => admin("PATCH", "/admin/discovery-settings", body);
  const TILES = {
    mapEnabled: true,
    tilesEnabled: true,
    tileUrlTemplate: TEMPLATE,
    tileAttribution: "Powered by Example",
    tileAttributionUrl: "https://example.com",
  };

  it("starts with the map and its tiles off", async () => {
    expect(await publicSettings()).toEqual({ enabled: false, tiles: null });
    expect((await admin("GET", "/admin/discovery-settings")).body).toMatchObject({
      homeAdsEnabled: true,
      mapEnabled: false,
      tilesEnabled: false,
      apiKeyConfigured: true,
    });
  });

  it("the map can be on while tiles stay off", async () => {
    await patch({ mapEnabled: true });
    expect(await publicSettings()).toEqual({ enabled: true, tiles: null });
  });

  it("serves tiles through the API and shows the key to nobody", async () => {
    const saved = await patch(TILES);
    expect(saved.status).toBe(200);
    expect(JSON.stringify(saved.body)).not.toContain(API_KEY);
    expect(saved.body.tileUrlTemplate).toBe(TEMPLATE);
    expect(JSON.stringify(prisma._db.settings)).not.toContain(API_KEY);
    expect(JSON.stringify(await publicSettings())).not.toContain(API_KEY);
    expect(await publicSettings()).toEqual({
      enabled: true,
      tiles: {
        urlTemplate: expect.stringMatching(
          /^http:\/\/127\.0\.0\.1:\d+\/stores\/map\/tiles\/\{z\}\/\{x\}\/\{y\}\{r\}\.png$/,
        ),
        maxZoom: 18,
        attribution: [
          {
            text: "© OpenStreetMap contributors",
            url: "https://www.openstreetmap.org/copyright",
          },
          { text: "Powered by Example", url: "https://example.com" },
        ],
      },
    });
    // The provider is replaceable without an app update.
    await patch({ tileUrlTemplate: "https://other.example/{z}/{x}/{y}.png" });
    expect((await publicSettings()).tiles.urlTemplate).toBe(
      "https://other.example/{z}/{x}/{y}.png",
    );
    await patch({ tilesEnabled: false });
    expect(await publicSettings()).toEqual({ enabled: true, tiles: null });
  });

  it("a missing key blocks tiles without locking the other switches", async () => {
    apiKey = undefined;
    expect((await patch(TILES)).status).toBe(400);
    apiKey = API_KEY;
    expect((await patch(TILES)).status).toBe(200);
    apiKey = undefined;
    expect((await publicSettings()).tiles).toBeNull();
    expect((await patch({ homeAdsEnabled: false })).status).toBe(200);
  });

  it.each([
    ["OpenStreetMap's public servers", { tileUrlTemplate: "https://tile.openstreetmap.org/{z}/{x}/{y}.png" }],
    ["an OpenStreetMap subdomain", { tileUrlTemplate: "https://a.tile.openstreetmap.org/{z}/{x}/{y}.png" }],
    ["http", { tileUrlTemplate: "http://maps.example.com/{z}/{x}/{y}.png" }],
    ["a template without coordinates", { tileUrlTemplate: "https://maps.example.com/tile.png" }],
    ["an unknown placeholder", { tileUrlTemplate: "https://{s}.example.com/{z}/{x}/{y}.png" }],
    ["a key inside the template", { tileUrlTemplate: "https://maps.example.com/{z}/{x}/{y}.png?apiKey=abc" }],
    ["tiles without attribution", { tilesEnabled: true, tileUrlTemplate: TEMPLATE }],
    ["tiles without a URL", { tilesEnabled: true, tileAttribution: "x" }],
    ["an insecure attribution link", { tileAttributionUrl: "http://example.com" }],
    ["an unknown field", { apiKey: "abc" }],
  ])("rejects %s", async (_name, body) => {
    expect((await patch(body)).status).toBe(400);
    expect(prisma._db.settings).toBeNull();
  });
});

describe("existing store list", () => {
  it("keeps every field older apps read and only adds coordinates", async () => {
    for (const s of prisma._db.stores) s.createdAt = new Date(0);
    const { body } = await call("GET", `/stores?cityId=${CITY_IDLIB}`);
    expect(Object.keys(body.items[0]).sort()).toEqual(
      [
        "id",
        "name",
        "category",
        "city",
        "commissionRate",
        "description",
        "location",
        "imageUrl",
        "logoUrl",
        "iconSeed",
        "isActive",
        "governorateId",
        "cityId",
        "displayOrder",
        "createdAt",
        "latitude",
        "longitude",
      ].sort(),
    );
    expect(body.items.map((s: any) => s.name)).toEqual(["Pinned", "No GPS"]);
  });
});

describe("map tiles through the API", () => {
  // Idlib at zoom 12.
  const TILE = "/stores/map/tiles/12/2464/1608";
  const realFetch = globalThis.fetch;
  let upstream: jest.Mock;
  beforeEach(async () => {
    upstream = jest.fn(
      async () =>
        new Response(Buffer.from("tile"), {
          headers: { "content-type": "image/png", "cache-control": "max-age=60" },
        }),
    );
    globalThis.fetch = ((url: any, init: any) =>
      String(url).startsWith("https://maps.example.com")
        ? upstream(String(url))
        : realFetch(url, init)) as never;
  });
  afterEach(() => {
    globalThis.fetch = realFetch;
  });
  const tileService = (tilesEnabled = true, key: string | undefined = API_KEY) =>
    new MapTileService(
      new DiscoverySettingsService(
        {
          discoverySettings: {
            findUnique: async () => ({
              mapEnabled: true,
              tilesEnabled,
              tileUrlTemplate: TEMPLATE,
              tileAttribution: "Example",
              tileMaxZoom: 18,
            }),
          },
        } as never,
        { get: () => key } as never,
      ),
    );

  it("passes the picture on and keeps the key on the server", async () => {
    const tile = await tileService().get(12, 2464, "1608@2x.png");
    expect(upstream).toHaveBeenCalledWith(
      `https://maps.example.com/v1/tile/12/2464/1608@2x.png?apiKey=${API_KEY}`,
    );
    expect(tile).toEqual({
      contentType: "image/png",
      cacheControl: "max-age=60",
      data: Buffer.from("tile"),
    });
  });

  it("answers 404 while tiles are off, without asking the provider", async () => {
    await expect(tileService(false).get(12, 2464, "1608.png")).rejects.toMatchObject({ status: 404 });
    await expect(tileService(true, "").get(12, 2464, "1608.png")).rejects.toMatchObject({ status: 404 });
    expect((await call("GET", `${TILE}.png`)).status).toBe(404);
    expect(upstream).not.toHaveBeenCalled();
  });

  it.each([
    [12, 2048, "1360.png"], // London
    [4, 9, "6.png"],
    [19, 315392, "205824.png"],
    [12, -1, "1608.png"],
    [12, 2464, "..%2f1608.png"],
    [12, 2464, "1608.svg"],
  ])("refuses %s/%s/%s", async (z, x, file) => {
    await expect(tileService().get(z, x, file)).rejects.toMatchObject({ status: 404 });
    expect(upstream).not.toHaveBeenCalled();
  });

  it("a provider failure is a 502 that does not mention the key", async () => {
    upstream.mockResolvedValue(new Response("no", { status: 401 }));
    const error = await tileService().get(12, 2464, "1608.png").catch((e) => e);
    expect(error.getStatus()).toBe(502);
    expect(JSON.stringify(error.getResponse())).not.toContain(API_KEY);
  });
});
