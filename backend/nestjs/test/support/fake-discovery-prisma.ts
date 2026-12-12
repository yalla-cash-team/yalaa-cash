import { Prisma } from "@prisma/client";
import { randomUUID } from "crypto";

/**
 * In-memory stand-in for the Prisma calls of the discovery module. It
 * evaluates the real `where` (including relation filters), `orderBy`,
 * `include` and `select`, so visibility and filtering are tested by behaviour.
 * No database is ever contacted; the same rules run against real PostgreSQL in
 * test/integration/discovery.pg.spec.ts.
 */

type Row = Record<string, any>;

export const GOV_IDLIB = "10000000-0000-4000-8000-000000000001";
export const GOV_ALEPPO = "10000000-0000-4000-8000-000000000002";
export const CITY_IDLIB = "20000000-0000-4000-8000-000000000001";
export const CITY_SARMADA = "20000000-0000-4000-8000-000000000002";
export const CITY_ALEPPO = "20000000-0000-4000-8000-000000000003";
export const STORE_PINNED = "30000000-0000-4000-8000-000000000001";
export const STORE_NO_GPS = "30000000-0000-4000-8000-000000000002";
export const STORE_SARMADA = "30000000-0000-4000-8000-000000000003";
export const STORE_ALEPPO = "30000000-0000-4000-8000-000000000004";
export const STORE_INACTIVE = "30000000-0000-4000-8000-000000000005";
export const STORE_NO_CITY = "30000000-0000-4000-8000-000000000006";
export const OFFER_LIVE = "40000000-0000-4000-8000-000000000001";
export const OFFER_SCHEDULED = "40000000-0000-4000-8000-000000000002";
export const OFFER_EXPIRED = "40000000-0000-4000-8000-000000000003";
export const OFFER_OFF = "40000000-0000-4000-8000-000000000004";
export const OFFER_OF_INACTIVE_STORE = "40000000-0000-4000-8000-000000000005";
export const MISSING_ID = "dddddddd-dddd-4ddd-8ddd-dddddddddddd";

const DAY = 86_400_000;

function store(id: string, name: string, over: Row = {}): Row {
  return {
    id,
    name,
    category: "مطعم",
    city: "إدلب",
    cityId: CITY_IDLIB,
    governorateId: GOV_IDLIB,
    commissionRate: new Prisma.Decimal(7.5),
    description: "",
    location: "",
    imageUrl: null,
    iconSeed: 0,
    logoVersion: 0,
    isActive: true,
    displayOrder: 1,
    latitude: null,
    longitude: null,
    ...over,
  };
}

export function seedStores(): Row[] {
  return [
    store(STORE_PINNED, "Pinned", { latitude: 35.93, longitude: 36.63, logoVersion: 2 }),
    store(STORE_NO_GPS, "No GPS", { category: "حلويات", displayOrder: 2 }),
    store(STORE_SARMADA, "Sarmada", { city: "سرمدا", cityId: CITY_SARMADA }),
    store(STORE_ALEPPO, "Aleppo", {
      city: "حلب",
      cityId: CITY_ALEPPO,
      governorateId: GOV_ALEPPO,
    }),
    store(STORE_INACTIVE, "Closed", { isActive: false, latitude: 35.9, longitude: 36.6 }),
    store(STORE_NO_CITY, "No city", { cityId: null }),
  ];
}

export function seedOffers(now = Date.now()): Row[] {
  const offer = (id: string, storeId: string, over: Row = {}) => ({
    id,
    storeId,
    title: `offer ${id.slice(-1)}`,
    isActive: true,
    startsAt: null,
    endsBefore: null,
    ...over,
  });
  return [
    offer(OFFER_LIVE, STORE_PINNED, { endsBefore: new Date(now + DAY) }),
    offer(OFFER_SCHEDULED, STORE_PINNED, { startsAt: new Date(now + DAY) }),
    offer(OFFER_EXPIRED, STORE_PINNED, { endsBefore: new Date(now - DAY) }),
    offer(OFFER_OFF, STORE_PINNED, { isActive: false }),
    offer(OFFER_OF_INACTIVE_STORE, STORE_INACTIVE),
  ];
}

export function createFakeDiscoveryPrisma() {
  const db = {
    stores: seedStores(),
    offers: seedOffers(),
    ads: [] as Row[],
    images: [] as Row[],
    governorates: [{ id: GOV_IDLIB }, { id: GOV_ALEPPO }] as Row[],
    settings: null as Row | null,
  };
  let tick = Date.UTC(2026, 11, 1);
  const nextTime = () => new Date((tick += 1000));

  const relations: Record<string, (row: Row) => Row | Row[] | null> = {
    store: (row) => db.stores.find((s) => s.id === row.storeId) ?? null,
    offer: (row) => db.offers.find((o) => o.id === row.offerId) ?? null,
    image: (row) => db.images.find((i) => i.homeAdId === row.id) ?? null,
  };

  function matches(row: Row, where: Row = {}): boolean {
    return Object.entries(where).every(([key, condition]) => {
      if (key === "AND") return condition.every((w: Row) => matches(row, w));
      if (key === "OR") return condition.some((w: Row) => matches(row, w));
      if (key in relations) {
        const related = relations[key](row) as Row | null;
        if ("isNot" in condition && condition.isNot === null) return !!related;
        return !!related && matches(related, condition);
      }
      const value = row[key] ?? null;
      if (condition === null || typeof condition !== "object") {
        return value === condition;
      }
      return Object.entries(condition as Row).every(([op, operand]) => {
        if (op === "mode") return true;
        if (op === "not") return value !== operand;
        if (op === "equals") {
          return String(value).toLowerCase() === String(operand).toLowerCase();
        }
        if (value === null) return false;
        if (op === "lte") return value <= (operand as any);
        if (op === "gt") return value > (operand as any);
        throw new Error(`fake prisma: unsupported operator ${op}`);
      });
    });
  }

  function project(row: Row, args: Row): Row {
    const shape: Row = args.select ?? args.include ?? {};
    const out: Row = args.select ? {} : { ...row };
    for (const [key, spec] of Object.entries(shape)) {
      if (key === "_count") {
        const where = spec.select.offers.where;
        out._count = {
          offers: db.offers.filter((o) => o.storeId === row.id && matches(o, where))
            .length,
        };
      } else if (key in relations) {
        const related = relations[key](row) as Row | null;
        out[key] = related && project(related, spec);
      } else {
        out[key] = row[key];
      }
    }
    return out;
  }

  function sorted(rows: Row[], orderBy: Row[] = []) {
    return [...rows].sort((a, b) => {
      for (const order of orderBy) {
        const [key, direction] = Object.entries(order)[0];
        if (a[key] < b[key]) return direction === "asc" ? -1 : 1;
        if (a[key] > b[key]) return direction === "asc" ? 1 : -1;
      }
      return 0;
    });
  }

  const reader = (rows: () => Row[]) => ({
    findMany: jest.fn(async (args: Row = {}) =>
      sorted(
        rows().filter((r) => matches(r, args.where)),
        args.orderBy,
      ).map((r) => project(r, args)),
    ),
    findUnique: jest.fn(async (args: Row) => {
      const row = rows().find((r) => matches(r, args.where));
      return row ? project(row, args) : null;
    }),
  });

  const notFound = () =>
    new Prisma.PrismaClientKnownRequestError("Record not found.", {
      code: "P2025",
      clientVersion: "test",
    });

  return {
    _db: db,
    // Deliberately no write methods on stores, offers or banners: the
    // discovery module must never modify them.
    store: reader(() => db.stores),
    storeOffer: reader(() => db.offers),
    governorate: reader(() => db.governorates),
    homeAdImage: reader(() => db.images),
    homeAd: {
      ...reader(() => db.ads),
      create: jest.fn(async (args: Row) => {
        const now = nextTime();
        const ad = {
          id: randomUUID(),
          storeId: null,
          offerId: null,
          governorateId: null,
          imageVersion: 0,
          isActive: false,
          displayOrder: 0,
          ...args.data,
          createdAt: now,
          updatedAt: now,
        };
        db.ads.push(ad);
        return project(ad, args);
      }),
      update: jest.fn(async (args: Row) => {
        const ad = db.ads.find((a) => a.id === args.where.id);
        if (!ad) throw notFound();
        const { image, imageVersion, ...fields } = args.data;
        Object.assign(ad, fields, { updatedAt: nextTime() });
        if (imageVersion) ad.imageVersion += imageVersion.increment;
        if (image) {
          db.images = db.images.filter((i) => i.homeAdId !== ad.id);
          db.images.push({ homeAdId: ad.id, ...image.upsert.create });
        }
        return project(ad, args);
      }),
      delete: jest.fn(async (args: Row) => {
        const ad = db.ads.find((a) => a.id === args.where.id);
        if (!ad) throw notFound();
        db.ads = db.ads.filter((a) => a !== ad);
        db.images = db.images.filter((i) => i.homeAdId !== ad.id);
        return ad;
      }),
    },
    discoverySettings: {
      findUnique: jest.fn(async () => db.settings),
      upsert: jest.fn(async ({ create, update }: Row) => {
        db.settings = db.settings ? { ...db.settings, ...update } : create;
        return db.settings;
      }),
    },
  };
}

export type FakeDiscoveryPrisma = ReturnType<typeof createFakeDiscoveryPrisma>;

// ---------------------------------------------------------------- images

/// A PNG header with a real size; enough for the header checks.
export function pngOf(width: number, height: number): Buffer {
  const bytes = Buffer.alloc(64, 0x11);
  Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 13]).copy(bytes);
  bytes.write("IHDR", 12, "latin1");
  bytes.writeUInt32BE(width, 16);
  bytes.writeUInt32BE(height, 20);
  return bytes;
}

export function jpegOf(width: number, height: number): Buffer {
  const app0 = Buffer.from([0xff, 0xe0, 0, 6, 1, 2, 3, 4]);
  const frame = Buffer.from([0xff, 0xc2, 0, 17, 8, 0, 0, 0, 0, 3]);
  frame.writeUInt16BE(height, 5);
  frame.writeUInt16BE(width, 7);
  return Buffer.concat([Buffer.from([0xff, 0xd8]), app0, frame, Buffer.alloc(20)]);
}

export function webpOf(
  kind: "VP8X" | "VP8L" | "VP8 ",
  width: number,
  height: number,
): Buffer {
  const bytes = Buffer.alloc(64);
  bytes.write("RIFF", 0, "latin1");
  bytes.write("WEBP", 8, "latin1");
  bytes.write(kind, 12, "latin1");
  if (kind === "VP8X") {
    bytes.writeUIntLE(width - 1, 24, 3);
    bytes.writeUIntLE(height - 1, 27, 3);
  } else if (kind === "VP8L") {
    bytes[20] = 0x2f;
    bytes.writeUInt32LE(((width - 1) | ((height - 1) << 14)) >>> 0, 21);
  } else {
    Buffer.from([0x9d, 0x01, 0x2a]).copy(bytes, 23);
    bytes.writeUInt16LE(width, 26);
    bytes.writeUInt16LE(height, 28);
  }
  return bytes;
}
