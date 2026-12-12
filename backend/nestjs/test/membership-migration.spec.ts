import { readFileSync } from "node:fs";
import { join } from "node:path";

/**
 * The membership migration must be purely additive: it only creates new
 * types, tables and indexes, and adds foreign keys on its OWN new tables.
 * Existing tables (purchases, points, wallet, commissions, settlements) are
 * never altered, dropped or written.
 */

const sql = readFileSync(
  join(__dirname, "..", "prisma", "migrations", "20261212120000_loyalty_levels", "migration.sql"),
  "utf8",
)
  .split("\n")
  .filter((line) => !line.trim().startsWith("--"))
  .join("\n");

const NEW_TABLES = [
  "LoyaltyProgram",
  "LoyaltyLevel",
  "LoyaltyBenefit",
  "CustomerLoyaltyStatus",
  "LoyaltyLevelHistory",
  "LoyaltyAuditLog",
  "LoyaltyFraudFlag",
  "LoyaltyRuleChange",
];

describe("loyalty levels migration", () => {
  it("creates exactly the new tables", () => {
    const created = [...sql.matchAll(/CREATE TABLE "(\w+)"/g)].map((m) => m[1]).sort();
    expect(created).toEqual([...NEW_TABLES].sort());
  });

  it("never drops, deletes, updates, truncates or renames anything", () => {
    expect(sql).not.toMatch(/\bDROP\b/i);
    expect(sql).not.toMatch(/\bDELETE\b(?! CASCADE)/i);
    expect(sql).not.toMatch(/\bUPDATE\b(?! CASCADE)/i);
    expect(sql).not.toMatch(/\bTRUNCATE\b/i);
    expect(sql).not.toMatch(/\bRENAME\b/i);
    expect(sql).not.toMatch(/\bINSERT\b/i);
  });

  it("only alters its own new tables (to add foreign keys)", () => {
    const altered = [...sql.matchAll(/ALTER TABLE "(\w+)"/g)].map((m) => m[1]);
    expect(altered.length).toBeGreaterThan(0);
    for (const table of altered) expect(NEW_TABLES).toContain(table);
    for (const statement of sql.split(";").filter((s) => /ALTER TABLE/.test(s))) {
      expect(statement).toMatch(/ADD CONSTRAINT "\w+" FOREIGN KEY/);
    }
  });

  it("indexes only the new tables", () => {
    const indexed = [...sql.matchAll(/CREATE (?:UNIQUE )?INDEX "\w+" ON "(\w+)"/g)].map((m) => m[1]);
    for (const table of indexed) expect(NEW_TABLES).toContain(table);
  });
});
