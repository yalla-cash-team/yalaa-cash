import { readFileSync } from "node:fs";
import { join } from "node:path";
import { plainToInstance } from "class-transformer";
import { validateSync } from "class-validator";
import { CreateStoreDto, UpdateStoreDto } from "../src/admin/dto/admin.dto";
import { resolveStoreCoordinates } from "../src/admin/store-coordinates";
import { readImageDimensions } from "../src/discovery/image-dimensions";
import { jpegOf, pngOf, webpOf } from "./support/fake-discovery-prisma";

describe("store coordinates", () => {
  it("keeps, sets or clears both together", () => {
    expect(resolveStoreCoordinates({})).toEqual({});
    expect(resolveStoreCoordinates({ latitude: 35.93, longitude: 36.63 })).toEqual({
      latitude: 35.93,
      longitude: 36.63,
    });
    expect(resolveStoreCoordinates({ latitude: null, longitude: null })).toEqual({
      latitude: null,
      longitude: null,
    });
  });

  it.each([
    [{ latitude: 35.93 }],
    [{ longitude: 36.63 }],
    [{ latitude: 35.93, longitude: null }],
    [{ latitude: null, longitude: 36.63 }],
    [{ latitude: 0, longitude: 0 }],
  ])("rejects %j", (dto) => {
    expect(() => resolveStoreCoordinates(dto)).toThrow();
  });

  const errorsOf = (cls: any, body: object) =>
    validateSync(plainToInstance(cls, body) as object, {
      whitelist: true,
      forbidNonWhitelisted: true,
    }).map((e) => e.property);

  it("the request body checks ranges and types", () => {
    expect(errorsOf(UpdateStoreDto, { latitude: 90, longitude: -180 })).toEqual([]);
    expect(errorsOf(UpdateStoreDto, { latitude: null, longitude: null })).toEqual([]);
    expect(errorsOf(UpdateStoreDto, { latitude: 91, longitude: 181 })).toEqual([
      "latitude",
      "longitude",
    ]);
    expect(errorsOf(UpdateStoreDto, { latitude: "35.9", longitude: 36 })).toEqual([
      "latitude",
    ]);
    expect(errorsOf(UpdateStoreDto, { latitude: Number.NaN, longitude: 1 })).toEqual([
      "latitude",
    ]);
  });

  it("the bodies older admin apps send are still valid and keep coordinates", () => {
    const body = {
      name: "محل",
      category: "مطعم",
      city: "إدلب",
      commissionRate: 5,
      governorateId: "g",
    };
    expect(errorsOf(CreateStoreDto, body)).toEqual([]);
    expect(errorsOf(UpdateStoreDto, body)).toEqual([]);
    expect(resolveStoreCoordinates(plainToInstance(UpdateStoreDto, body))).toEqual({});
  });
});

describe("image dimensions", () => {
  it.each([
    ["image/png", pngOf(1200, 360)],
    ["image/jpeg", jpegOf(1200, 360)],
    ["image/webp", webpOf("VP8X", 1200, 360)],
    ["image/webp", webpOf("VP8L", 1200, 360)],
    ["image/webp", webpOf("VP8 ", 1200, 360)],
  ])("reads %s", (type, bytes) => {
    expect(readImageDimensions(type, bytes)).toEqual({ width: 1200, height: 360 });
  });

  it("returns null for truncated or foreign data", () => {
    expect(readImageDimensions("image/png", pngOf(1200, 360).subarray(0, 20))).toBeNull();
    expect(readImageDimensions("image/jpeg", jpegOf(1200, 360).subarray(0, 12))).toBeNull();
    expect(readImageDimensions("image/webp", Buffer.alloc(40))).toBeNull();
    expect(readImageDimensions("image/png", pngOf(0, 360))).toBeNull();
  });
});

describe("nearby stores migration", () => {
  const sql = readFileSync(
    join(
      __dirname,
      "../prisma/migrations/20261213100000_nearby_stores_and_home_ads/migration.sql",
    ),
    "utf8",
  )
    .split("\n")
    .filter((line) => !line.trim().startsWith("--"))
    .join("\n");
  const statements = sql.split(/;\s*\n/).map((s) => s.trim()).filter(Boolean);

  it("never drops, rewrites or removes anything", () => {
    expect(sql).not.toMatch(/\b(DROP|TRUNCATE|RENAME|INSERT)\b/i);
    expect(sql).not.toMatch(/\bDELETE\b(?! CASCADE| SET NULL)|ON DELETE RESTRICT/i);
    expect(sql).not.toMatch(/\bUPDATE\b(?! CASCADE)/i);
    expect(sql).not.toMatch(/"(Banner|BannerImage|LoyaltyTransaction|PointsLedgerEntry)"/);
  });

  it("creates only the new tables", () => {
    expect([...sql.matchAll(/CREATE TABLE "(\w+)"/g)].map((m) => m[1])).toEqual([
      "HomeAd",
      "HomeAdImage",
      "DiscoverySettings",
    ]);
  });

  it("changes Store only by two nullable columns and their check", () => {
    const onStore = statements.filter((s) => /ALTER TABLE "Store"/.test(s));
    expect(onStore).toHaveLength(2);
    expect(onStore[0].replace(/\s+/g, " ")).toBe(
      'ALTER TABLE "Store" ADD COLUMN "latitude" DOUBLE PRECISION, ADD COLUMN "longitude" DOUBLE PRECISION',
    );
    expect(onStore[1]).toContain('ADD CONSTRAINT "Store_coordinates_check" CHECK');
  });

  it("keeps the map and its tiles off by default", () => {
    expect(sql).toMatch(/"mapEnabled" BOOLEAN NOT NULL DEFAULT false/);
    expect(sql).toMatch(/"tilesEnabled" BOOLEAN NOT NULL DEFAULT false/);
  });
});
