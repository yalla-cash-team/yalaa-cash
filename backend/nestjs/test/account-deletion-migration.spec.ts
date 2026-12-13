import { readFileSync } from "node:fs";
import { join } from "node:path";

/** The account deletion migration only adds; nothing existing changes. */
const sql = readFileSync(
  join(__dirname, "..", "prisma", "migrations", "20261215000000_account_deletion", "migration.sql"),
  "utf8",
)
  .split("\n")
  .filter((line) => !line.trim().startsWith("--"))
  .join("\n");

describe("account deletion migration", () => {
  it("creates one table and one enum", () => {
    expect([...sql.matchAll(/CREATE TABLE "(\w+)"/g)].map((m) => m[1])).toEqual([
      "AccountDeletionRequest",
    ]);
    expect([...sql.matchAll(/CREATE TYPE "(\w+)"/g)].map((m) => m[1])).toEqual([
      "AccountDeletionStatus",
    ]);
  });

  it("only adds one nullable column to User", () => {
    const alters = [...sql.matchAll(/ALTER TABLE "(\w+)" ([^;]+);/g)];
    const onUser = alters.filter((m) => m[1] === "User").map((m) => m[2].trim());
    expect(onUser).toEqual(['ADD COLUMN "deletedAt" TIMESTAMP(3)']);
    for (const [, table] of alters) {
      expect(["User", "AccountDeletionRequest"]).toContain(table);
    }
  });

  it("never drops, rewrites or deletes data", () => {
    expect(sql).not.toMatch(/\b(DROP|TRUNCATE|RENAME|INSERT)\b/i);
    expect(sql).not.toMatch(/\bUPDATE\b(?! CASCADE)/i);
    expect(sql).not.toMatch(/\bDELETE\b(?! SET NULL)/i);
    expect(sql).not.toMatch(/NOT NULL(?! DEFAULT)[^,]*"deletedAt"/);
  });
});
