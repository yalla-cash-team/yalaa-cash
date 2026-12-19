import { ConfigService } from "@nestjs/config";
import { JwtService } from "@nestjs/jwt";
import { PrismaClient } from "@prisma/client";
import { AuthService } from "../../src/auth/auth.service";

/**
 * Refresh-token rotation, recovery and reuse against REAL PostgreSQL.
 * Same rules as account-deletion.pg.spec.ts: skipped unless DATABASE_URL is the
 * disposable database on 127.0.0.1:55433. "User" IS EMPTIED.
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

describePg("customer sessions against real PostgreSQL", () => {
  const prisma = new PrismaClient();
  const config = {
    get: (_key: string, fallback?: unknown) => fallback,
    getOrThrow: () => "it-pepper-not-real",
  } as unknown as ConfigService;
  const auth = new AuthService(
    prisma as never,
    config,
    new JwtService({ secret: "it-access-secret-not-real" }),
    {} as never,
    {
      verifyCustomerToken: async () => ({ subject: "it-sub", email: "it@example.com", phone: null }),
    } as never,
    {} as never,
  );
  const login = () =>
    auth.loginCustomerOAuth({ provider: "GOOGLE", firebaseIdToken: "x".repeat(40) } as never);
  const live = () => prisma.refreshToken.count({ where: { revokedAt: null } });

  beforeAll(async () => {
    const [{ db }] = await prisma.$queryRaw<{ db: string }[]>`SELECT current_database() AS db`;
    if (db !== process.env.INTEGRATION_DB_NAME) throw new Error(`connected to ${db}`);
  });
  afterAll(() => prisma.$disconnect());
  beforeEach(async () => {
    await prisma.$executeRawUnsafe('TRUNCATE "User" CASCADE');
  });
  const customer = () =>
    prisma.user.create({
      data: {
        role: "CUSTOMER",
        authMethod: "GOOGLE",
        oauthProvider: "GOOGLE",
        oauthSubject: "it-sub",
        customer: { create: { name: "سارة", governorate: "" } },
      },
    });

  it("creates no account when a new person uses login", async () => {
    await expect(login()).rejects.toMatchObject({ status: 404 });
    expect(await prisma.user.count()).toBe(0);
  });

  it("rotates on every use and keeps one live token", async () => {
    await customer();
    const first = await login();
    const second = await auth.refresh(first.refreshToken);
    const third = await auth.refresh(second.refreshToken);
    expect(new Set([first, second, third].map((r) => r.refreshToken)).size).toBe(3);
    expect(await live()).toBe(1);
    // The first token is old news: its replacement was already used.
    await expect(auth.refresh(first.refreshToken)).rejects.toMatchObject({ status: 401 });
    expect(await live()).toBe(1);
  });

  it("recovers once from a lost answer and kills the unused replacement", async () => {
    await customer();
    const first = await login();
    const lost = await auth.refresh(first.refreshToken);
    const recovered = await auth.refresh(first.refreshToken);
    await expect(auth.refresh(lost.refreshToken)).rejects.toMatchObject({ status: 401 });
    expect(recovered.refreshToken).not.toBe(lost.refreshToken);
    expect(await live()).toBe(1);
  });

  it("never leaves two live tokens after simultaneous refreshes", async () => {
    await customer();
    const first = await login();
    await Promise.allSettled(Array.from({ length: 8 }, () => auth.refresh(first.refreshToken)));
    expect(await live()).toBeLessThanOrEqual(1);
  });

  it("refuses a logged-out token and a disabled account", async () => {
    const user = await customer();
    const first = await login();
    await auth.logout(first.refreshToken);
    await expect(auth.refresh(first.refreshToken)).rejects.toMatchObject({ status: 401 });
    const second = await login();
    await prisma.user.update({ where: { id: user.id }, data: { isActive: false } });
    await expect(auth.refresh(second.refreshToken)).rejects.toMatchObject({ status: 401 });
  });
});
