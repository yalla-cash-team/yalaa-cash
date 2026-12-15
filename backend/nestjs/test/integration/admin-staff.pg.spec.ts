import { PrismaClient } from "@prisma/client";
import { PasswordService } from "../../src/auth/password.service";
import { AdminAccessService } from "../../src/staff/admin-access.service";
import { AdminAuditService } from "../../src/staff/admin-audit.service";
import { StaffService } from "../../src/staff/staff.service";

/**
 * Admin staff roles, lockout protection and the audit log against REAL
 * PostgreSQL. Skipped unless INTEGRATION_DB_NAME / DATABASE_URL point at the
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

describePg("admin staff against real PostgreSQL", () => {
  const prisma = new PrismaClient();
  const access = new AdminAccessService(prisma as never);
  const passwords = { hash: async (p: string) => `hash:${p}`, verify: async () => true } as unknown as PasswordService;
  const staff = new StaffService(prisma as never, access, passwords);
  const audit = new AdminAuditService(prisma as never);
  let ownerId: string;
  let secondId: string;

  beforeAll(async () => {
    const [{ db }] = await prisma.$queryRaw<{ db: string }[]>`SELECT current_database() AS db`;
    if (db !== process.env.INTEGRATION_DB_NAME) throw new Error(`connected to ${db}`);
  });
  afterAll(() => prisma.$disconnect());
  beforeEach(async () => {
    await prisma.$executeRawUnsafe('TRUNCATE "User", "AdminAuditLog" CASCADE');
    // Two pre-existing admins without staff profiles (today's situation).
    ownerId = (await prisma.user.create({ data: { role: "ADMIN", email: "owner@it.test", passwordHash: "x", createdAt: new Date("2026-01-01") } })).id;
    secondId = (await prisma.user.create({ data: { role: "ADMIN", email: "second@it.test", passwordHash: "x", createdAt: new Date("2026-02-01") } })).id;
  });

  it("existing admins without a profile keep full access; the oldest is the owner", async () => {
    const owner = await access.resolve(ownerId);
    const second = await access.resolve(secondId);
    expect(owner).toMatchObject({ staffRole: "SUPER_ADMIN", isOwner: true });
    expect(second).toMatchObject({ staffRole: "SUPER_ADMIN", isOwner: false });
    expect(second.permissions).toContain("staff.manage");
  });

  it("a Super Admin creates staff with a role; the role limits permissions", async () => {
    const actor = await access.resolve(ownerId);
    const created = await staff.create(actor, {
      email: "Finance@IT.test",
      password: "long-enough-password",
      displayName: "قسم المالية",
      staffRole: "FINANCE",
      extraPermissions: ["customers.notes"],
    });
    expect(created).toMatchObject({ email: "finance@it.test", staffRole: "FINANCE", isOwner: false, isActive: true });
    const resolved = await access.resolve(created.id);
    expect(resolved.permissions).toEqual(expect.arrayContaining(["finance.settle", "customers.notes"]));
    expect(resolved.permissions).not.toContain("staff.manage");
    await expect(
      staff.create(actor, { email: "finance@it.test", password: "long-enough-password", displayName: "x", staffRole: "SUPPORT" }),
    ).rejects.toThrow("already used");
    await expect(
      staff.create(actor, { email: "y@it.test", password: "long-enough-password", displayName: "x", staffRole: "SUPPORT", extraPermissions: ["root"] }),
    ).rejects.toThrow("Unknown permissions");
    // Non-Super-Admin staff cannot manage the team.
    await expect(
      staff.create(resolved, { email: "z@it.test", password: "long-enough-password", displayName: "x", staffRole: "SUPER_ADMIN" }),
    ).rejects.toThrow("Only a Super Admin");
  });

  it("lockout protection: owner, self and the last Super Admin", async () => {
    const owner = await access.resolve(ownerId);
    const second = await access.resolve(secondId);
    // Nobody can restrict or deactivate the owner.
    await expect(staff.update(second, ownerId, { staffRole: "READ_ONLY" })).rejects.toThrow("owner account is protected");
    await expect(staff.update(second, ownerId, { isActive: false })).rejects.toThrow("owner account is protected");
    // Only the owner changes the owner's password.
    await expect(staff.resetPassword(second, ownerId, "another-password")).rejects.toThrow("Only the owner");
    // Nobody changes their own access.
    await expect(staff.update(second, secondId, { staffRole: "READ_ONLY" })).rejects.toThrow("your own");
    // The owner can demote the second admin (the owner remains Super Admin).
    const demoted = await staff.update(owner, secondId, { staffRole: "READ_ONLY" });
    expect(demoted.staffRole).toBe("READ_ONLY");
    expect((await access.resolve(secondId)).permissions).not.toContain("customers.points");
    // The owner is the last active Super Admin and still cannot be changed.
    await expect(staff.update(owner, ownerId, { isActive: false })).rejects.toThrow();
    // A display-name change of the owner is allowed.
    expect((await staff.update(owner, ownerId, { displayName: "المالك" })).displayName).toBe("المالك");
  });

  it("deactivating staff signs them out everywhere; reactivation works", async () => {
    const owner = await access.resolve(ownerId);
    await prisma.refreshToken.create({ data: { userId: secondId, tokenHash: "t1", expiresAt: new Date(Date.now() + 86_400_000) } });
    const off = await staff.update(owner, secondId, { isActive: false });
    expect(off.isActive).toBe(false);
    const token = await prisma.refreshToken.findFirstOrThrow({ where: { userId: secondId } });
    expect(token.revokedAt).not.toBeNull();
    expect((await staff.update(owner, secondId, { isActive: true })).isActive).toBe(true);
  });

  it("the audit log stores entries with secrets removed and filters them", async () => {
    await audit.record({
      actorUserId: ownerId, actorName: "المالك", actorRole: "SUPER_ADMIN", action: "points.grant",
      entityType: "customer", entityId: "c1", before: { pointsBalance: 10n }, after: { pointsBalance: 35n },
      input: { amount: 25, password: "secret" }, reason: "تعويض", result: "SUCCESS", statusCode: 201,
      method: "POST", path: "/admin/customers/c1/points/grant",
    });
    await audit.record({
      actorUserId: secondId, actorName: "second", actorRole: "READ_ONLY", action: "permission.denied",
      result: "DENIED", statusCode: 403, method: "POST", path: "/admin/settlements/settle",
    });
    const all = await audit.list({ page: 1, pageSize: 50 });
    expect(all.total).toBe(2);
    const grant = all.items.find((i) => i.action === "points.grant")!;
    expect(grant.before).toEqual({ pointsBalance: "10" });
    expect(grant.after).toEqual({ pointsBalance: "35" });
    expect(grant.input).toEqual({ amount: 25, password: "[redacted]" });
    expect((await audit.list({ result: "DENIED", page: 1, pageSize: 50 })).items.map((i) => i.actorUserId)).toEqual([secondId]);
    expect((await audit.list({ entityType: "customer", entityId: "c1", page: 1, pageSize: 50 })).total).toBe(1);
  });
});
