import { INestApplication, ValidationPipe } from "@nestjs/common";
import { APP_GUARD } from "@nestjs/core";
import { JwtService } from "@nestjs/jwt";
import { Test } from "@nestjs/testing";
import { UserRole } from "@prisma/client";
import { json } from "express";
import { IS_PUBLIC_KEY, ROLES_KEY } from "../src/auth/auth.constants";
import { JwtAuthGuard } from "../src/auth/guards/jwt-auth.guard";
import { RolesGuard } from "../src/auth/guards/roles.guard";
import { AdminMembershipController } from "../src/membership/admin-membership.controller";
import { CustomerMembershipController } from "../src/membership/customer-membership.controller";
import { MembershipModule } from "../src/membership/membership.module";
import { PrismaModule } from "../src/prisma/prisma.module";
import { PrismaService } from "../src/prisma/prisma.service";
import { createFakeMembershipPrisma, FakeMembershipPrisma } from "./support/fake-membership-prisma";

/**
 * HTTP tests: the membership module behind the real global JwtAuthGuard,
 * RolesGuard and ValidationPipe, with an in-memory PrismaService. Listens on
 * 127.0.0.1 only; no database, no network.
 */

const CUSTOMER_A = "c1c1c1c1-0000-4000-8000-000000000001";
const CUSTOMER_B = "c2c2c2c2-0000-4000-8000-000000000002";
const ADMIN_ID = "00000000-0000-4000-8000-00000000000a";
const MERCHANT_ID = "00000000-0000-4000-8000-00000000000b";

const TOKENS: Record<string, { sub: string; role: UserRole }> = {
  "admin-token": { sub: ADMIN_ID, role: UserRole.ADMIN },
  "customer-a": { sub: CUSTOMER_A, role: UserRole.CUSTOMER },
  "customer-b": { sub: CUSTOMER_B, role: UserRole.CUSTOMER },
  "merchant-token": { sub: MERCHANT_ID, role: UserRole.MERCHANT },
};

const DAY = 86_400_000;
let app: INestApplication;
let baseUrl: string;
let prisma: FakeMembershipPrisma;

async function buildApp() {
  const now = Date.now();
  prisma = createFakeMembershipPrisma({
    users: Object.values(TOKENS).map((t) => ({ id: t.sub, role: t.role })),
    customers: [{ userId: CUSTOMER_A }, { userId: CUSTOMER_B }],
    purchases: [
      ...[1, 2, 8, 9].map((d) => ({ customerId: CUSTOMER_A, amountSyp: 6_000, createdAt: new Date(now - d * DAY) })),
      { customerId: CUSTOMER_A, amountSyp: 100, createdAt: new Date(now - DAY) },
      { customerId: CUSTOMER_B, amountSyp: 700, createdAt: new Date(now - 2 * DAY) },
    ],
  });
  const moduleRef = await Test.createTestingModule({
    imports: [PrismaModule, MembershipModule],
    providers: [
      {
        provide: JwtService,
        useValue: {
          verifyAsync: async (token: string) => {
            const payload = TOKENS[token];
            if (!payload) throw new Error("invalid token");
            return payload;
          },
        },
      },
      { provide: APP_GUARD, useClass: JwtAuthGuard },
      { provide: APP_GUARD, useClass: RolesGuard },
    ],
  })
    .overrideProvider(PrismaService)
    .useValue(prisma)
    .compile();
  app = moduleRef.createNestApplication({ bodyParser: false });
  app.use(json({ limit: "1mb" }));
  app.useGlobalPipes(new ValidationPipe({ whitelist: true, transform: true, forbidNonWhitelisted: true }));
  await app.listen(0, "127.0.0.1");
  baseUrl = (await app.getUrl()).replace("[::1]", "127.0.0.1");
}

async function call(method: string, path: string, options: { token?: string; body?: unknown } = {}) {
  const headers: Record<string, string> = {};
  if (options.token) headers.authorization = `Bearer ${options.token}`;
  if (options.body !== undefined) headers["content-type"] = "application/json";
  const response = await fetch(`${baseUrl}${path}`, {
    method,
    headers,
    body: options.body === undefined ? undefined : JSON.stringify(options.body),
  });
  return { status: response.status, body: (await response.json().catch(() => null)) as any };
}
const admin = (method: string, path: string, body?: unknown) => call(method, path, { token: "admin-token", body });

async function activate() {
  const draft = await admin("POST", "/admin/loyalty/drafts", { referenceValueSyp: "10000" });
  expect(draft.status).toBe(201);
  const sim = await admin("POST", `/admin/loyalty/drafts/${draft.body.id}/simulate`);
  expect(sim.status).toBe(200);
  const act = await admin("POST", `/admin/loyalty/drafts/${draft.body.id}/activate`, {
    confirm: true,
    simulationId: sim.body.simulationId,
    rulesFingerprint: sim.body.rulesFingerprint,
  });
  expect(act.status).toBe(200);
  return { draft: draft.body, sim: sim.body };
}

beforeEach(buildApp);
afterEach(async () => {
  await app.close();
});

const ID = "99999999-9999-4999-8999-999999999999";
const ADMIN_ROUTES: Array<[string, string, unknown]> = [
  ["GET", "/admin/loyalty/config", undefined],
  ["GET", "/admin/loyalty/reference-value-stats", undefined],
  ["POST", "/admin/loyalty/drafts", { referenceValueSyp: "1000" }],
  ["POST", `/admin/loyalty/drafts/${ID}/simulate`, undefined],
  ["POST", `/admin/loyalty/drafts/${ID}/activate`, { confirm: true, simulationId: ID, rulesFingerprint: "a".repeat(64) }],
  ["POST", `/admin/loyalty/drafts/${ID}/discard`, undefined],
  ["POST", "/admin/loyalty/disable", { confirm: true }],
  ["PATCH", "/admin/loyalty/levels/GOLD", { nameAr: "ذهبي" }],
  ["POST", "/admin/loyalty/levels/GOLD/benefits", { textAr: "ميزة" }],
  ["PATCH", `/admin/loyalty/benefits/${ID}`, { isActive: true }],
  ["DELETE", `/admin/loyalty/benefits/${ID}`, undefined],
  ["GET", `/admin/loyalty/customers/${CUSTOMER_A}`, undefined],
  ["GET", "/admin/loyalty/audit-logs", undefined],
  ["GET", "/admin/loyalty/fraud-flags", undefined],
  ["POST", "/admin/loyalty/fraud-flags/scan", undefined],
  ["PATCH", `/admin/loyalty/fraud-flags/${ID}`, { status: "REVIEWED_OK" }],
];
const CUSTOMER_ROUTES = ["/customer/loyalty/rules", "/customer/loyalty/status", "/customer/loyalty/history"];

describe("authorization", () => {
  it("declares roles at class level and nothing public", () => {
    expect(Reflect.getMetadata(ROLES_KEY, AdminMembershipController)).toEqual([UserRole.ADMIN]);
    expect(Reflect.getMetadata(ROLES_KEY, CustomerMembershipController)).toEqual([UserRole.CUSTOMER]);
    for (const controller of [AdminMembershipController, CustomerMembershipController]) {
      expect(Reflect.getMetadata(IS_PUBLIC_KEY, controller)).toBeUndefined();
      for (const name of Object.getOwnPropertyNames(controller.prototype)) {
        if (name === "constructor") continue;
        const handler = (controller.prototype as any)[name];
        expect(Reflect.getMetadata(IS_PUBLIC_KEY, handler)).toBeUndefined();
        expect(Reflect.getMetadata(ROLES_KEY, handler)).toBeUndefined();
      }
    }
  });

  it.each(ADMIN_ROUTES)("%s %s -> 401 without a valid token, 403 for customers and merchants", async (method, path, body) => {
    expect((await call(method, path, { body })).status).toBe(401);
    expect((await call(method, path, { body, token: "forged" })).status).toBe(401);
    expect((await call(method, path, { body, token: "customer-a" })).status).toBe(403);
    expect((await call(method, path, { body, token: "merchant-token" })).status).toBe(403);
  });

  it.each(CUSTOMER_ROUTES)("GET %s -> 401 without a token, 403 for admins and merchants", async (path) => {
    expect((await call("GET", path)).status).toBe(401);
    expect((await call("GET", path, { token: "admin-token" })).status).toBe(403);
    expect((await call("GET", path, { token: "merchant-token" })).status).toBe(403);
  });

  it("rejected attempts leave the program untouched", async () => {
    for (const [method, path, body] of ADMIN_ROUTES) await call(method, path, { body, token: "customer-a" });
    expect(prisma._changes.rows).toHaveLength(0);
    expect(prisma._audit.rows).toHaveLength(0);
  });
});

describe("customer endpoints", () => {
  it("report enabled:false while the program is not activated", async () => {
    for (const path of CUSTOMER_ROUTES) {
      const response = await call("GET", path, { token: "customer-a" });
      expect(response.status).toBe(200);
      expect(response.body.enabled).toBe(false);
    }
  });

  it("each customer only ever sees their own status (id from the JWT, query ignored)", async () => {
    await activate();
    const a = await call("GET", "/customer/loyalty/status", { token: "customer-a" });
    expect(a.status).toBe(200);
    expect(a.body).toMatchObject({
      enabled: true,
      currentLevel: { key: "SILVER" },
      metrics: { purchaseCount: 4, purchaseValueSyp: 24_000, ignoredSmallInvoices: 1 },
    });
    const b = await call("GET", "/customer/loyalty/status", { token: "customer-b" });
    expect(b.body).toMatchObject({ currentLevel: null, metrics: { purchaseCount: 1, purchaseValueSyp: 700 } });
    const spoof = await call("GET", `/customer/loyalty/status?customerId=${CUSTOMER_A}`, { token: "customer-b" });
    expect([200, 400]).toContain(spoof.status);
    if (spoof.status === 200) expect(spoof.body.metrics.purchaseValueSyp).toBe(700);
  });

  it("rules list the levels with targets; history lists the customer's level changes", async () => {
    await activate();
    const rules = await call("GET", "/customer/loyalty/rules", { token: "customer-a" });
    expect(rules.body.levels.map((l: any) => [l.key, l.minPurchaseCount, l.minActiveWeeks, l.minPurchaseValueSyp])).toEqual([
      ["SILVER", 4, 2, 20_000],
      ["GOLD", 8, 4, 50_000],
      ["PLATINUM", 15, 8, 100_000],
      ["DIAMOND", 25, 10, 200_000],
    ]);
    await call("GET", "/customer/loyalty/status", { token: "customer-a" });
    const history = await call("GET", "/customer/loyalty/history", { token: "customer-a" });
    expect(history.body.items).toEqual([expect.objectContaining({ toLevel: expect.objectContaining({ key: "SILVER" }), direction: "UP" })]);
    expect((await call("GET", "/customer/loyalty/history", { token: "customer-b" })).body.items).toEqual([]);
  });

  it("rate-limits per user (30/min), independently for each customer", async () => {
    for (let i = 0; i < 30; i++) {
      expect((await call("GET", "/customer/loyalty/rules", { token: "customer-a" })).status).toBe(200);
    }
    const limited = await call("GET", "/customer/loyalty/status", { token: "customer-a" });
    expect(limited.status).toBe(429);
    expect((await call("GET", "/customer/loyalty/status", { token: "customer-b" })).status).toBe(200);
  });
});

describe("admin validation", () => {
  it.each([
    ["a negative threshold", { eligibleAmountAboveSyp: "-1" }],
    ["a numeric (non-string) threshold", { eligibleAmountAboveSyp: 100 }],
    ["a fractional B", { referenceValueSyp: "10.5" }],
    ["a program-wide start date (removed)", { programStartDate: "2026-10-01" }],
    ["a 3-day window", { windowDays: 3 }],
    ["an unknown level", { levels: [{ key: "BRONZE", minPurchaseCount: 1, minActiveWeeks: 1, valueMultiplier: 1 }] }],
    ["a daily cap field", { dailyPurchaseCap: 3 }],
    ["a minimum gap field", { minMinutesBetweenPurchases: 30 }],
    ["an invoice exclusion field", { excludedTransactionIds: ["x"] }],
  ])("POST /drafts rejects %s with 400", async (_label, body) => {
    expect((await admin("POST", "/admin/loyalty/drafts", body)).status).toBe(400);
    expect(prisma._changes.rows).toHaveLength(0);
  });

  it.each([
    ["confirm missing", (s: any) => ({ simulationId: s.simulationId, rulesFingerprint: s.rulesFingerprint })],
    ["confirm false", (s: any) => ({ confirm: false, simulationId: s.simulationId, rulesFingerprint: s.rulesFingerprint })],
    ["confirm as a string", (s: any) => ({ confirm: "true", simulationId: s.simulationId, rulesFingerprint: s.rulesFingerprint })],
    ["a malformed fingerprint", (s: any) => ({ confirm: true, simulationId: s.simulationId, rulesFingerprint: "abc" })],
    ["a malformed simulationId", (s: any) => ({ confirm: true, simulationId: "sim-1", rulesFingerprint: s.rulesFingerprint })],
  ])("activation rejects %s with 400 and leaves the program off", async (_label, body) => {
    const draft = await admin("POST", "/admin/loyalty/drafts", { referenceValueSyp: "10000" });
    const sim = await admin("POST", `/admin/loyalty/drafts/${draft.body.id}/simulate`);
    const response = await admin("POST", `/admin/loyalty/drafts/${draft.body.id}/activate`, body(sim.body));
    expect(response.status).toBe(400);
    expect((await admin("GET", "/admin/loyalty/config")).body.program.isEnabled).toBe(false);
  });

  it("activation with a mismatched simulation is a 409", async () => {
    const draft = await admin("POST", "/admin/loyalty/drafts", { referenceValueSyp: "10000" });
    const sim = await admin("POST", `/admin/loyalty/drafts/${draft.body.id}/simulate`);
    const response = await admin("POST", `/admin/loyalty/drafts/${draft.body.id}/activate`, {
      confirm: true,
      simulationId: ID,
      rulesFingerprint: sim.body.rulesFingerprint,
    });
    expect(response.status).toBe(409);
  });

  it("disable requires confirm: true", async () => {
    expect((await admin("POST", "/admin/loyalty/disable", {})).status).toBe(400);
    expect((await admin("POST", "/admin/loyalty/disable", { confirm: true })).status).toBe(200);
  });

  it("returns 400 for malformed ids and 404 for unknown ones", async () => {
    expect((await admin("POST", "/admin/loyalty/drafts/nope/simulate")).status).toBe(400);
    expect((await admin("GET", "/admin/loyalty/customers/nope")).status).toBe(400);
    expect((await admin("POST", `/admin/loyalty/drafts/${ID}/simulate`)).status).toBe(404);
    expect((await admin("GET", `/admin/loyalty/customers/${ID}`)).status).toBe(404);
    expect((await admin("PATCH", "/admin/loyalty/levels/BRONZE", { nameAr: "برونزي" })).status).toBe(404);
  });

  it("the full admin flow over HTTP is audited", async () => {
    await activate();
    const logs = await admin("GET", "/admin/loyalty/audit-logs");
    expect(logs.body.map((l: any) => l.action)).toEqual(["ACTIVATED", "SIMULATED", "DRAFT_CREATED"]);
    const details = await admin("GET", `/admin/loyalty/customers/${CUSTOMER_A}`);
    expect(details.status).toBe(200);
    expect(details.body.invoices.map((i: any) => i.status).sort()).toEqual(["BELOW_THRESHOLD", "COUNTED", "COUNTED", "COUNTED", "COUNTED"]);
  });
});
