import { INestApplication, ValidationPipe } from "@nestjs/common";
import { APP_GUARD } from "@nestjs/core";
import { JwtService } from "@nestjs/jwt";
import { Test } from "@nestjs/testing";
import { UserRole } from "@prisma/client";
import { json } from "express";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { AdminAssistantController } from "../src/assistant/admin-assistant.controller";
import { AssistantAdminService } from "../src/assistant/assistant-admin.service";
import { AssistantKnowledgeService } from "../src/assistant/assistant-knowledge.service";
import { AssistantResolversService } from "../src/assistant/assistant-resolvers.service";
import { AssistantService } from "../src/assistant/assistant.service";
import { CustomerAssistantController } from "../src/assistant/customer-assistant.controller";
import { normalizeArabic } from "../src/assistant/engine/arabic";
import { validateFaqForImport } from "../src/assistant/faq-import";
import { IS_PUBLIC_KEY, ROLES_KEY } from "../src/auth/auth.constants";
import { JwtAuthGuard } from "../src/auth/guards/jwt-auth.guard";
import { RolesGuard } from "../src/auth/guards/roles.guard";
import { PerUserRateLimitGuard } from "../src/common/per-user-rate-limit";
import { CustomerService } from "../src/customer/customer.service";
import { MembershipStatusService } from "../src/membership/membership-status.service";
import { PrismaService } from "../src/prisma/prisma.service";
import { createFakeAssistantPrisma } from "./support/fake-assistant-prisma";

/**
 * HTTP tests of "مساعد يلا كاش" behind the real global JwtAuthGuard,
 * RolesGuard and ValidationPipe. PrismaService, CustomerService and
 * MembershipStatusService are in-memory fakes. No database, no network,
 * no external AI.
 */

const A = "aaaaaaaa-0000-4000-8000-00000000000a";
const B = "bbbbbbbb-0000-4000-8000-00000000000b";
const ADMIN_ID = "00000000-0000-4000-8000-0000000000ad";
const MERCHANT_ID = "00000000-0000-4000-8000-0000000000ee";
const GOV_A = "11111111-0000-4000-8000-000000000001";
const GOV_B = "22222222-0000-4000-8000-000000000002";
const TOKENS: Record<string, { sub: string; role: UserRole }> = {
  "customer-a": { sub: A, role: UserRole.CUSTOMER },
  "customer-b": { sub: B, role: UserRole.CUSTOMER },
  admin: { sub: ADMIN_ID, role: UserRole.ADMIN },
  merchant: { sub: MERCHANT_ID, role: UserRole.MERCHANT },
};

const draft = JSON.parse(readFileSync(join(__dirname, "..", "prisma", "assistant", "faq-draft.json"), "utf8"));

let app: INestApplication;
let baseUrl: string;
let prisma: any;
let membershipEnabled: boolean;

const customerService = {
  getPoints: jest.fn(async (id: string) =>
    id === A ? { pointsBalance: 1200, heldPoints: 200, availablePoints: 1000 } : { pointsBalance: 7, heldPoints: 0, availablePoints: 7 },
  ),
  getProfile: jest.fn(async (id: string) => ({ id, name: id === A ? "سامر" : "ريم", governorate: id === A ? "دمشق" : "حلب" })),
};
const membershipService = {
  status: jest.fn(async () =>
    membershipEnabled
      ? { enabled: true, currentLevel: { key: "SILVER", nameAr: "فضي" }, nextLevel: { key: "GOLD", nameAr: "ذهبي" }, progress: { percent: 40 } }
      : { enabled: false },
  ),
  rules: jest.fn(async () => (membershipEnabled ? { enabled: true, windowDays: 90, eligibleAmountAboveSyp: 100 } : { enabled: false })),
};

/// Puts the draft FAQ into the fake knowledge base as APPROVED (test only).
function approveDraftKb() {
  for (const e of draft.intents) {
    const id = `${e.key}-id`;
    prisma._intents.push({
      id,
      key: e.key,
      category: e.category,
      titleAr: e.titleAr,
      answerAr: e.answerAr,
      resolver: e.resolver,
      keywords: e.keywords ?? [],
      followUpKeys: e.followUpKeys ?? [],
      status: "APPROVED",
      displayOrder: 0,
    });
    for (const p of e.phrases) prisma._phrases.push({ id: `${id}-${p}`, intentId: id, textAr: p, normalized: normalizeArabic(p) });
  }
}

async function buildApp() {
  membershipEnabled = true;
  prisma = createFakeAssistantPrisma({
    users: Object.values(TOKENS).map((t) => ({ id: t.sub, role: t.role })),
    customers: [
      { userId: A, governorateId: GOV_A },
      { userId: B, governorateId: GOV_B },
    ],
    stores: [
      { id: "s-1", name: "مطعم البركة", governorateId: GOV_A },
      { id: "s-2", name: "صيدلية الشفاء", governorateId: GOV_A },
      { id: "s-3", name: "حلويات حلب", city: "حلب", governorateId: GOV_B },
      { id: "s-4", name: "مطعم البركة حلب", city: "حلب", governorateId: GOV_B },
    ],
    offers: [
      { id: "o-1", storeId: "s-1", title: "خصم على الوجبات" },
      { id: "o-3", storeId: "s-3", title: "عرض الحلويات" },
      { id: "o-4", storeId: "s-4", title: "خصم البركة" },
    ],
    purchases: [{ customerId: A, amountSyp: 25000n, createdAt: new Date("2026-12-10T10:00:00Z"), storeId: "s-1" }],
  });
  const moduleRef = await Test.createTestingModule({
    controllers: [CustomerAssistantController, AdminAssistantController],
    providers: [
      AssistantKnowledgeService,
      AssistantResolversService,
      AssistantService,
      AssistantAdminService,
      PerUserRateLimitGuard,
      { provide: PrismaService, useValue: prisma },
      { provide: CustomerService, useValue: customerService },
      { provide: MembershipStatusService, useValue: membershipService },
      {
        provide: JwtService,
        useValue: {
          verifyAsync: async (token: string) => {
            const payload = TOKENS[token];
            if (!payload) throw new Error("invalid");
            return payload;
          },
        },
      },
      { provide: APP_GUARD, useClass: JwtAuthGuard },
      { provide: APP_GUARD, useClass: RolesGuard },
    ],
  }).compile();
  app = moduleRef.createNestApplication({ bodyParser: false });
  app.use(json({ limit: "1mb" }));
  app.useGlobalPipes(new ValidationPipe({ whitelist: true, transform: true, forbidNonWhitelisted: true }));
  await app.listen(0, "127.0.0.1");
  baseUrl = (await app.getUrl()).replace("[::1]", "127.0.0.1");
}

async function call(method: string, path: string, token?: string, body?: unknown) {
  const headers: Record<string, string> = {};
  if (token) headers.authorization = `Bearer ${token}`;
  if (body !== undefined) headers["content-type"] = "application/json";
  const res = await fetch(`${baseUrl}${path}`, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) });
  return { status: res.status, body: (await res.json().catch(() => null)) as any };
}
const ask = (token: string, body: unknown) => call("POST", "/customer/assistant/ask", token, body);

beforeEach(buildApp);
afterEach(async () => {
  await app.close();
  jest.clearAllMocks();
});

describe("authorization", () => {
  it("customer routes: CUSTOMER only; admin routes: ADMIN only; nothing public", async () => {
    expect(Reflect.getMetadata(ROLES_KEY, CustomerAssistantController)).toEqual([UserRole.CUSTOMER]);
    expect(Reflect.getMetadata(ROLES_KEY, AdminAssistantController)).toEqual([UserRole.ADMIN]);
    for (const c of [CustomerAssistantController, AdminAssistantController]) {
      expect(Reflect.getMetadata(IS_PUBLIC_KEY, c)).toBeUndefined();
      for (const name of Object.getOwnPropertyNames(c.prototype)) {
        expect(Reflect.getMetadata(IS_PUBLIC_KEY, (c.prototype as any)[name])).toBeUndefined();
      }
    }
    expect((await ask("", { message: "مرحبا" })).status).toBe(401);
    expect((await ask("admin", { message: "مرحبا" })).status).toBe(403);
    expect((await ask("merchant", { message: "مرحبا" })).status).toBe(403);
    for (const [m, p] of [
      ["GET", "/admin/assistant/intents"],
      ["GET", "/admin/assistant/logs"],
      ["POST", "/admin/assistant/logs/purge"],
    ]) {
      expect((await call(m, p)).status).toBe(401);
      expect((await call(m, p, "customer-a")).status).toBe(403);
      expect((await call(m, p, "merchant")).status).toBe(403);
    }
  });
});

describe("empty knowledge base (nothing approved yet)", () => {
  it("every question falls back to human support; no topics", async () => {
    const reply = await ask("customer-a", { message: "قديش رصيدي" });
    expect(reply.status).toBe(200);
    expect(reply.body).toMatchObject({ outcome: "FALLBACK", answer: null, showSupport: true, cards: [] });
    expect((await call("GET", "/customer/assistant/topics", "customer-a")).body).toEqual([]);
  });

  it("drafts are never served to customers", async () => {
    await call("POST", "/admin/assistant/intents", "admin", {
      key: "wallet.balance",
      category: "WALLET",
      titleAr: "كم رصيد نقاطي؟",
      answerAr: "رصيدك {{pointsBalance}} نقطة.",
      resolver: "POINTS_BALANCE",
      phrases: ["كم رصيدي"],
    });
    expect((await ask("customer-a", { message: "كم رصيدي" })).body.outcome).toBe("FALLBACK");
    expect((await ask("customer-a", { intentKey: "wallet.balance" })).body.outcome).toBe("FALLBACK");
    expect((await call("GET", "/customer/assistant/topics", "customer-a")).body).toEqual([]);
  });
});

describe("answers (approved knowledge base)", () => {
  beforeEach(approveDraftKb);

  it("dynamic answers contain only the asking customer's own data", async () => {
    const a = await ask("customer-a", { message: "قديش صار رصيدي هلق؟" });
    expect(a.body).toMatchObject({ outcome: "ANSWER", intent: { key: "wallet.balance" }, showSupport: false });
    expect(a.body.answer).toContain("1,200");
    expect(a.body.answer).toBe(
      "رصيدك الحالي 1,200 نقطة. المتاح للاستخدام 1,000 نقطة، والمحجوز لطلبات قيد المراجعة 200 نقطة.",
    );
    expect(JSON.stringify(a.body)).not.toContain("ل.س"); // no cash value
    expect(prisma.calls.some((c: string) => c.startsWith("platformSettings"))).toBe(false);
    expect(a.body.cards).toEqual([{ type: "points", pointsBalance: 1200, availablePoints: 1000 }]);
    const b = await ask("customer-b", { message: "قديش صار رصيدي هلق؟" });
    expect(b.body.answer).toContain("7");
    expect(b.body.answer).not.toContain("1,200");
    expect(customerService.getPoints.mock.calls.map((c) => c[0])).toEqual([A, B]);
  });

  it("stores and offers come from the customer's own governorate, matched store names first", async () => {
    const stores = await ask("customer-a", { message: "وين المحلات" });
    expect(stores.body.cards.map((c: any) => c.name)).toEqual(["مطعم البركة", "صيدلية الشفاء"]);
    const named = await ask("customer-a", { message: "وين محل البركه" });
    expect(named.body.cards.map((c: any) => c.name)).toEqual(["مطعم البركة"]);
    const offersA = await ask("customer-a", { message: "شو العروض" });
    expect(offersA.body.cards).toEqual([expect.objectContaining({ type: "offer", id: "o-1", storeName: "مطعم البركة" })]);
    const offersB = await ask("customer-b", { message: "شو العروض" });
    expect(offersB.body.cards.map((c: any) => c.id)).toEqual(["o-3", "o-4"]);
  });

  it.each([
    ["the type word left out", "customer-a", "وين محل الشفاء", ["صيدلية الشفاء"]],
    ["the full name", "customer-a", "وين صيدلية الشفاء", ["صيدلية الشفاء"]],
    ["a misspelled name", "customer-a", "وين محل البراكة", ["مطعم البركة"]],
    ["only the city: every store there", "customer-b", "وين المحلات بحلب", ["حلويات حلب", "مطعم البركة حلب"]],
    ["full name preferred over a partial one", "customer-b", "وين محل حلويات حلب", ["حلويات حلب"]],
    ["another governorate's store is never shown", "customer-b", "وين محل الشفاء", ["حلويات حلب", "مطعم البركة حلب"]],
  ])("store search: %s", async (_label, who, message, expected) => {
    const r = await ask(who, { message });
    expect(r.body.intent?.key).toBe("stores.find");
    expect(r.body.cards.map((c: any) => c.name)).toEqual(expected);
  });

  it("naming a store does not turn an unrelated question into an answer", async () => {
    const r = await ask("customer-a", { message: "مين صاحب مطعم البركة وكم عمره" });
    expect(r.body.outcome).not.toBe("ANSWER");
  });

  it("offers of a named store; no offers -> fallback, never an empty list", async () => {
    const named = await ask("customer-b", { message: "شو عروض البركة" });
    expect(named.body.cards.map((c: any) => c.id)).toEqual(["o-4"]);
    const none = await ask("customer-a", { message: "شو عروض صيدلية الشفاء" });
    expect(none.body).toMatchObject({ outcome: "FALLBACK", showSupport: true, cards: [] });
  });

  it("membership answers use the membership service; when the program is off it falls back", async () => {
    const on = await ask("customer-a", { message: "شو مستواي" });
    expect(on.body).toMatchObject({ outcome: "ANSWER", cards: [{ type: "membership", levelName: "فضي", nextLevelName: "ذهبي", percent: 40 }] });
    expect(on.body.answer).toContain("فضي");
    membershipEnabled = false;
    expect((await ask("customer-a", { message: "شو مستواي" })).body).toMatchObject({ outcome: "FALLBACK", showSupport: true });
  });

  it("program off: loyalty answers are not answered, suggested or listed, even when approved", async () => {
    membershipEnabled = false;
    for (const body of [{ message: "كيف بتشتغل المستويات" }, { intentKey: "membership.how" }, { message: "المستوى" }]) {
      const r = await ask("customer-a", body);
      expect(r.body.outcome).toBe("FALLBACK");
      expect(JSON.stringify(r.body)).not.toContain("membership.");
    }
    const topics = await call("GET", "/customer/assistant/topics", "customer-a");
    expect(topics.body.map((t: any) => t.category)).not.toContain("MEMBERSHIP");
    membershipEnabled = true;
    const on = await call("GET", "/customer/assistant/topics", "customer-a");
    expect(on.body.map((t: any) => t.category)).toContain("MEMBERSHIP");
  });

  it("last purchase: data when present, fallback when the customer has none", async () => {
    const a = await ask("customer-a", { message: "النقاط ما انضافت على حسابي" });
    expect(a.body.answer).toContain("مطعم البركة");
    expect(a.body.answer).toContain("25,000");
    expect(a.body.showSupport).toBe(true); // WhatsApp directly, no second question
    expect((await ask("customer-b", { message: "النقاط ما انضافت على حسابي" })).body.outcome).toBe("FALLBACK");
  });

  it("support intent shows the WhatsApp action; follow-up suggestions are approved intents", async () => {
    const s = await ask("customer-a", { message: "بدي احكي مع موظف" });
    expect(s.body).toMatchObject({ outcome: "ANSWER", showSupport: true });
    const w = await ask("customer-a", { message: "كم رصيدي" });
    expect(w.body.suggestions.map((x: any) => x.key)).toEqual(["rewards.cash", "points.earn"]);
  });

  it("ambiguous -> suggestions; topic taps by intentKey; unknown key -> fallback", async () => {
    const amb = await ask("customer-a", { message: "النقاط" });
    expect(amb.body.outcome).toBe("SUGGESTIONS");
    expect(amb.body.suggestions.length).toBeGreaterThan(1);
    const tap = await ask("customer-a", { intentKey: amb.body.suggestions[0].key });
    expect(tap.body).toMatchObject({ outcome: "ANSWER", confidence: 1 });
    expect((await ask("customer-a", { intentKey: "no.such" })).body.outcome).toBe("FALLBACK");
  });

  it("topics group approved intents by category with Arabic labels; nothing says AI", async () => {
    const topics = await call("GET", "/customer/assistant/topics", "customer-a");
    expect(topics.body.map((t: any) => t.category)).toEqual([
      "WALLET", "POINTS", "REWARDS", "QR", "STORES", "OFFERS", "ACCOUNT", "MEMBERSHIP", "SUPPORT", "GENERAL",
    ]);
    const text = JSON.stringify(topics.body) + JSON.stringify((await ask("customer-a", { message: "كم رصيدي" })).body);
    expect(text).not.toMatch(/\bAI\b|ذكاء اصطناعي|الذكاء الاصطناعي/i);
  });

  it("an unrelated question falls back", async () => {
    expect((await ask("customer-a", { message: "شو الطقس اليوم" })).body).toMatchObject({ outcome: "FALLBACK", showSupport: true });
  });
});

describe("logs, feedback and retention", () => {
  beforeEach(approveDraftKb);

  it("logs only masked text, never phone numbers or e-mails", async () => {
    await ask("customer-a", { message: "رقمي 0991234567 وايميلي me@example.com ما عم يوصلني شي" });
    const log = prisma._logs[0];
    expect(log.customerId).toBe(A);
    expect(log.maskedText).not.toMatch(/\d{4,}|example\.com/);
    expect(log.maskedText).toContain("[number]");
    const listed = await call("GET", "/admin/assistant/logs", "admin");
    expect(listed.body[0]).not.toHaveProperty("customerId");
  });

  it("feedback only on the customer's own answers", async () => {
    const r = await ask("customer-a", { message: "كم رصيدي" });
    expect((await call("POST", "/customer/assistant/feedback", "customer-b", { queryId: r.body.queryId, helpful: false })).status).toBe(404);
    expect(prisma._logs[0].helpful).toBeNull();
    const ok = await call("POST", "/customer/assistant/feedback", "customer-a", { queryId: r.body.queryId, helpful: true });
    expect(ok.status).toBe(200);
    expect(prisma._logs[0].helpful).toBe(true);
  });

  it("logs older than 30 days are purged", async () => {
    const old = new Date(Date.now() - 31 * 86_400_000);
    const recent = new Date(Date.now() - 29 * 86_400_000);
    prisma._logs.push({ id: "old", customerId: A, maskedText: "x", outcome: "FALLBACK", confidence: 0, helpful: null, createdAt: old });
    prisma._logs.push({ id: "recent", customerId: A, maskedText: "y", outcome: "FALLBACK", confidence: 0, helpful: null, createdAt: recent });
    const purged = await call("POST", "/admin/assistant/logs/purge", "admin");
    expect(purged.body).toEqual({ deleted: 1 });
    expect(prisma._logs.map((l: any) => l.id)).toEqual(["recent"]);
  });

  it("asking also purges expired logs (at most hourly)", async () => {
    prisma._logs.push({ id: "old", customerId: A, maskedText: "x", outcome: "FALLBACK", confidence: 0, helpful: null, createdAt: new Date(Date.now() - 40 * 86_400_000) });
    await ask("customer-a", { message: "كم رصيدي" });
    await new Promise((r) => setTimeout(r, 20));
    expect(prisma._logs.some((l: any) => l.id === "old")).toBe(false);
  });

  it("per-user rate limit on asking: 20 per minute, per customer", async () => {
    for (let i = 0; i < 20; i++) expect((await ask("customer-a", { message: "كم رصيدي" })).status).toBe(200);
    expect((await ask("customer-a", { message: "كم رصيدي" })).status).toBe(429);
    expect((await ask("customer-b", { message: "كم رصيدي" })).status).toBe(200);
  });
});

describe("validation", () => {
  it.each([
    ["both message and intentKey", { message: "كم رصيدي", intentKey: "wallet.balance" }],
    ["neither", {}],
    ["an empty message", { message: "   " }],
    ["a too long message", { message: "ا".repeat(301) }],
    ["a customerId field", { message: "كم رصيدي", customerId: B }],
    ["a malformed intentKey", { intentKey: "DROP TABLE" }],
  ])("ask rejects %s with 400", async (_label, body) => {
    expect((await ask("customer-a", body)).status).toBe(400);
  });

  it("feedback validation", async () => {
    expect((await call("POST", "/customer/assistant/feedback", "customer-a", { queryId: "x", helpful: true })).status).toBe(400);
    expect((await call("POST", "/customer/assistant/feedback", "customer-a", { queryId: A, helpful: "yes" })).status).toBe(400);
  });
});

describe("admin knowledge base", () => {
  const intent = {
    key: "wallet.balance",
    category: "WALLET",
    titleAr: "كم رصيد نقاطي؟",
    answerAr: "رصيدك {{pointsBalance}} نقطة.",
    resolver: "POINTS_BALANCE",
    phrases: ["كم رصيدي", "قديش نقاطي"],
  };

  it("create (DRAFT) -> approve (served) -> edit (back to DRAFT, hidden) -> archive", async () => {
    const created = await call("POST", "/admin/assistant/intents", "admin", intent);
    expect(created.status).toBe(201);
    expect(created.body.status).toBe("DRAFT");
    const id = created.body.id;
    const approved = await call("POST", `/admin/assistant/intents/${id}/approve`, "admin");
    expect(approved.body).toMatchObject({ status: "APPROVED", approvedByUserId: ADMIN_ID });
    expect((await ask("customer-a", { message: "قديش نقاطي" })).body.answer).toBe("رصيدك 1,200 نقطة.");
    const edited = await call("PATCH", `/admin/assistant/intents/${id}`, "admin", { answerAr: "نقاطك {{pointsBalance}}." });
    expect(edited.body).toMatchObject({ status: "DRAFT", approvedByUserId: null });
    expect((await ask("customer-a", { message: "قديش نقاطي" })).body.outcome).toBe("FALLBACK");
    await call("POST", `/admin/assistant/intents/${id}/approve`, "admin");
    expect((await ask("customer-a", { message: "قديش نقاطي" })).body.answer).toBe("نقاطك 1,200.");
    await call("POST", `/admin/assistant/intents/${id}/archive`, "admin");
    expect((await ask("customer-a", { message: "قديش نقاطي" })).body.outcome).toBe("FALLBACK");
    expect((await call("POST", `/admin/assistant/intents/${id}/approve`, "admin")).status).toBe(409);
  });

  it.each([
    ["a placeholder the resolver does not provide", { ...intent, answerAr: "رصيدك {{password}}" }],
    ["a placeholder without a resolver", { ...intent, resolver: undefined }],
    ["an unknown resolver", { ...intent, resolver: "RAW_SQL" }],
    ["an unknown category", { ...intent, category: "SECRETS" }],
    ["no phrases", { ...intent, phrases: [] }],
    ["a malformed key", { ...intent, key: "Wallet Balance" }],
  ])("rejects %s with 400", async (_label, body) => {
    expect((await call("POST", "/admin/assistant/intents", "admin", body)).status).toBe(400);
    expect(prisma._intents).toHaveLength(0);
  });

  it("a loyalty answer can be approved only while the program is enabled", async () => {
    const created = await call("POST", "/admin/assistant/intents", "admin", {
      key: "membership.status",
      category: "MEMBERSHIP",
      titleAr: "ما هو مستواي؟",
      answerAr: "مستواك {{levelName}}.",
      resolver: "MEMBERSHIP_STATUS",
      phrases: ["شو مستواي"],
    });
    membershipEnabled = false;
    expect((await call("POST", `/admin/assistant/intents/${created.body.id}/approve`, "admin")).status).toBe(409);
    expect(prisma._intents[0].status).toBe("DRAFT");
    membershipEnabled = true;
    expect((await call("POST", `/admin/assistant/intents/${created.body.id}/approve`, "admin")).body.status).toBe("APPROVED");
  });

  it("duplicate keys conflict", async () => {
    await call("POST", "/admin/assistant/intents", "admin", intent);
    expect((await call("POST", "/admin/assistant/intents", "admin", intent)).status).toBe(409);
  });

  it("synonyms extend matching; the admin dry run logs nothing and can include drafts", async () => {
    const created = await call("POST", "/admin/assistant/intents", "admin", intent);
    expect((await call("POST", "/admin/assistant/test", "admin", { message: "قديش نقاطي" })).body.outcome).toBe("FALLBACK");
    const withDrafts = await call("POST", "/admin/assistant/test", "admin", { message: "قديش نقاطي", includeDrafts: true });
    expect(withDrafts.body).toMatchObject({ outcome: "ANSWER", intentKey: "wallet.balance" });
    await call("POST", `/admin/assistant/intents/${created.body.id}/approve`, "admin");
    expect((await ask("customer-a", { message: "بلانسي" })).body.outcome).toBe("FALLBACK");
    expect((await call("POST", "/admin/assistant/synonyms", "admin", { term: "بلانسي", canonical: "رصيد" })).status).toBe(201);
    expect((await ask("customer-a", { message: "بلانسي" })).body.intent?.key).toBe("wallet.balance");
    expect(prisma._logs.length).toBe(2); // only the two customer questions
  });

  it("stats summarize outcomes and feedback", async () => {
    approveDraftKb();
    const r = await ask("customer-a", { message: "كم رصيدي" });
    await ask("customer-a", { message: "شو الطقس" });
    await call("POST", "/customer/assistant/feedback", "customer-a", { queryId: r.body.queryId, helpful: true });
    const stats = await call("GET", "/admin/assistant/stats", "admin");
    expect(stats.body).toMatchObject({ byOutcome: { ANSWER: 1, FALLBACK: 1 }, byIntent: { "wallet.balance": 1 }, feedback: { helpful: 1, notHelpful: 0 } });
  });
});

describe("read-only towards customer, purchase, store and offer data", () => {
  it("only knowledge-base tables are ever written", async () => {
    approveDraftKb();
    for (const q of ["كم رصيدي", "وين المحلات", "شو العروض", "شو مستواي", "النقاط ما انضافت", "معلومات حسابي"]) {
      await ask("customer-a", { message: q });
    }
    const writes = prisma.calls.filter((c: string) => /\.(create|createMany|update|updateMany|delete|deleteMany|upsert)$/.test(c));
    for (const w of writes) expect(w).toMatch(/^(assistantIntent|assistantPhrase|assistantSynonym|assistantQueryLog)\./);
  });
});

describe("FAQ import guard", () => {
  it("the prepared draft is refused: nothing in it is approved", () => {
    expect(draft.intents.every((e: any) => e.approved === false)).toBe(true);
    const { errors, intents, held } = validateFaqForImport(draft);
    expect(intents).toEqual([]);
    expect(held).toEqual(["membership.status", "membership.how"]);
    expect(errors.filter((e) => e.endsWith("not approved."))).toHaveLength(12);
  });

  it("accepts only fully approved, valid entries", () => {
    const approved = {
      intents: draft.intents.map((e: any) => ({ ...e, hold: undefined, approved: true, approvedByUserId: ADMIN_ID })),
    };
    expect(validateFaqForImport(approved).errors).toEqual([]);
    const oneMissing = { intents: approved.intents.map((e: any, i: number) => (i === 0 ? { ...e, approved: false } : e)) };
    expect(validateFaqForImport(oneMissing).intents).toEqual([]);
    // Loyalty entries left unapproved never block, and are never included.
    const held = {
      intents: draft.intents.map((e: any) => (e.hold ? e : { ...e, approved: true, approvedByUserId: ADMIN_ID })),
    };
    const result = validateFaqForImport(held);
    expect(result.errors).toEqual([]);
    expect(result.intents).toHaveLength(12);
    expect(result.intents.some((e) => e.category === "MEMBERSHIP")).toBe(false);
    const heldButApproved = { intents: [{ ...draft.intents[10], approved: true, approvedByUserId: ADMIN_ID }] };
    expect(validateFaqForImport(heldButApproved).errors.join(" ")).toMatch(/on hold/);
    const badPlaceholder = { intents: [{ ...approved.intents[0], answerAr: "{{secret}}" }] };
    expect(validateFaqForImport(badPlaceholder).errors.join(" ")).toMatch(/placeholders/);
  });
});
