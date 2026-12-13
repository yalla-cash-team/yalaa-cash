import { readFileSync } from "node:fs";
import { join } from "node:path";

/** The proximity migrations only add their own tables. */
const read = (folder: string) =>
  readFileSync(
    join(__dirname, "..", "prisma", "migrations", folder, "migration.sql"),
    "utf8",
  )
    .split("\n")
    .filter((line) => !line.trim().startsWith("--"))
    .join("\n");
const sql = read("20261213200000_proximity_alerts");
const combinedSql = read("20261214000000_proximity_combined_alert");

const NEW_TABLES = [
  "ProximityBanner",
  "ProximityBannerImage",
  "StoreProximityAlert",
];

describe("proximity alerts migration", () => {
  it("creates exactly the new tables", () => {
    const created = [...sql.matchAll(/CREATE TABLE "(\w+)"/g)].map((m) => m[1]);
    expect(created.sort()).toEqual(NEW_TABLES);
  });

  it("never changes or writes anything that exists", () => {
    expect(sql).not.toMatch(/\b(DROP|TRUNCATE|RENAME|INSERT)\b/i);
    expect(sql).not.toMatch(/\bDELETE\b(?! (CASCADE|SET))/i);
    expect(sql).not.toMatch(/\bUPDATE\b(?! CASCADE)/i);
    for (const [, table] of sql.matchAll(/ALTER TABLE "(\w+)"/g)) {
      expect(NEW_TABLES).toContain(table);
    }
  });

  it("starts with everything switched off", () => {
    expect(sql).toMatch(/"isActive" BOOLEAN NOT NULL DEFAULT false/);
    expect(sql).toMatch(/"isEnabled" BOOLEAN NOT NULL DEFAULT false/);
  });
});

describe("combined notification migration", () => {
  it("adds one single-row table and nothing else", () => {
    const created = [...combinedSql.matchAll(/CREATE TABLE "(\w+)"/g)].map(
      (m) => m[1],
    );
    expect(created).toEqual(["ProximityCombinedAlert"]);
    expect(combinedSql).not.toMatch(
      /\b(DROP|TRUNCATE|RENAME|INSERT|DELETE|UPDATE|ALTER)\b/i,
    );
    expect(combinedSql).toMatch(/CHECK \("id" = 1\)/);
  });
});
