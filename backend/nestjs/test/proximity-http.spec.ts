import { INestApplication, ValidationPipe } from "@nestjs/common";
import { APP_GUARD } from "@nestjs/core";
import { JwtService } from "@nestjs/jwt";
import { Test } from "@nestjs/testing";
import { UserRole } from "@prisma/client";
import { json } from "express";
import { JwtAuthGuard } from "../src/auth/guards/jwt-auth.guard";
import { RolesGuard } from "../src/auth/guards/roles.guard";
import { PrismaService } from "../src/prisma/prisma.service";
import {
  AdminProximityController,
  PublicProximityController,
} from "../src/proximity/proximity.controllers";
import { ProximityService } from "../src/proximity/proximity.service";

/**
 * Who may reach the proximity endpoints, and what they accept, behind the
 * real guards and ValidationPipe. The rules themselves run against real
 * PostgreSQL in integration/proximity.pg.spec.ts.
 */
const STORE = "11111111-1111-4111-8111-111111111111";
const OFFER = "22222222-2222-4222-8222-222222222222";
const ROLES: Record<string, UserRole> = {
  admin: UserRole.ADMIN,
  customer: UserRole.CUSTOMER,
  merchant: UserRole.MERCHANT,
};
const service = {
  publicConfig: jest.fn(async () => ({
    enabled: false,
    banner: null,
    stores: [],
  })),
  getBannerImage: jest.fn(async () => ({
    contentType: "image/png",
    data: Buffer.from([1, 2, 3]),
  })),
  adminBanner: jest.fn(async () => ({})),
  updateBanner: jest.fn(async (dto: unknown) => dto),
  setBannerImage: jest.fn(async () => ({})),
  removeBannerImage: jest.fn(async () => ({})),
  adminStoreAlert: jest.fn(async () => ({})),
  updateStoreAlert: jest.fn(async (_id: string, dto: unknown) => dto),
  adminCombined: jest.fn(async () => ({})),
  updateCombined: jest.fn(async (dto: unknown) => dto),
  resetCombined: jest.fn(async () => ({})),
};

let app: INestApplication;
let base: string;

beforeAll(async () => {
  const moduleRef = await Test.createTestingModule({
    controllers: [PublicProximityController, AdminProximityController],
    providers: [
      { provide: ProximityService, useValue: service },
      {
        provide: PrismaService,
        useValue: {
          user: {
            findUnique: async ({ where }: any) =>
              ROLES[where.id]
                ? { id: where.id, role: ROLES[where.id], isActive: true }
                : null,
          },
        },
      },
      {
        provide: JwtService,
        useValue: {
          verifyAsync: async (token: string) => {
            if (!ROLES[token]) throw new Error("invalid token");
            return { sub: token, role: ROLES[token] };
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
  base = (await app.getUrl()).replace("[::1]", "127.0.0.1");
});
afterAll(() => app.close());
beforeEach(() => jest.clearAllMocks());

async function call(method: string, path: string, as?: string, body?: unknown) {
  const response = await fetch(base + path, {
    method,
    headers: {
      ...(as ? { authorization: `Bearer ${as}` } : {}),
      "content-type": "application/json",
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await response.text();
  let parsed: any = text;
  try {
    parsed = JSON.parse(text);
  } catch {
    // the image
  }
  return { status: response.status, headers: response.headers, body: parsed };
}

const banner = {
  isActive: true,
  title: "عنوان",
  description: "وصف البانر",
  buttonLabel: "فعّل",
};
const alert = { isEnabled: true, title: "قريب منك", body: "مرّ علينا" };
const combined = { title: "{count} بالقرب منك", body: "{stores} فيها عروض" };
// Every row has three values: Jest passes `done` for a missing one.
const ADMIN_ROUTES: [string, string, unknown][] = [
  ["GET", "/admin/proximity-banner", undefined],
  ["PUT", "/admin/proximity-banner", banner],
  [
    "POST",
    "/admin/proximity-banner/image",
    { contentType: "image/png", dataBase64: "AA==" },
  ],
  ["DELETE", "/admin/proximity-banner/image", undefined],
  ["GET", `/admin/stores/${STORE}/proximity-alert`, undefined],
  ["PUT", `/admin/stores/${STORE}/proximity-alert`, alert],
  ["GET", "/admin/proximity-combined", undefined],
  ["PUT", "/admin/proximity-combined", combined],
  ["DELETE", "/admin/proximity-combined", undefined],
];

describe("proximity endpoints", () => {
  it("the phone's configuration is public, takes no parameters and no account", async () => {
    const result = await call("GET", "/proximity-alerts");
    expect(result.status).toBe(200);
    expect(service.publicConfig).toHaveBeenCalledWith();
    const image = await call("GET", "/proximity-alerts/banner/image?v=1");
    expect(image.headers.get("content-type")).toBe("image/png");
    expect(image.headers.get("cross-origin-resource-policy")).toBe(
      "cross-origin",
    );
  });

  it.each(ADMIN_ROUTES)("%s %s is for administrators only", async (method, path, body) => {
    expect((await call(method, path, undefined, body)).status).toBe(401);
    expect((await call(method, path, "customer", body)).status).toBe(403);
    expect((await call(method, path, "merchant", body)).status).toBe(403);
    expect((await call(method, path, "admin", body)).status).toBe(200);
  });

  it("texts become one clean line", async () => {
    const { body } = await call(
      "PUT",
      `/admin/stores/${STORE}/proximity-alert`,
      "admin",
      { ...alert, title: "  راما \n سنتر ", offerId: OFFER },
    );
    expect(body).toMatchObject({ title: "راما سنتر", offerId: OFFER });
  });

  it.each([
    [{ ...alert, title: " " }],
    [{ ...alert, title: "x".repeat(81) }],
    [{ ...alert, body: "x".repeat(241) }],
    [{ ...alert, isEnabled: "yes" }],
    [{ ...alert, offerId: "not-an-id" }],
    [{ ...alert, storeId: STORE }],
    [{ title: "no switch", body: "text" }],
  ])("rejects an invalid store notification %#", async (body) => {
    const path = `/admin/stores/${STORE}/proximity-alert`;
    expect((await call("PUT", path, "admin", body)).status).toBe(400);
    expect(service.updateStoreAlert).not.toHaveBeenCalled();
  });

  it.each([
    [{ ...banner, title: "" }],
    [{ ...banner, description: "x".repeat(121) }],
    [{ ...banner, buttonLabel: "x".repeat(21) }],
    [{ ...banner, targetUrl: "https://example.com" }],
  ])("rejects an invalid banner, and any own destination %#", async (body) => {
    const result = await call("PUT", "/admin/proximity-banner", "admin", body);
    expect(result.status).toBe(400);
    expect(service.updateBanner).not.toHaveBeenCalled();
  });

  it("the text for several stores becomes one clean line", async () => {
    const { status, body } = await call("PUT", "/admin/proximity-combined", "admin", {
      title: " {count} \n بالقرب منك ",
      body: "{stores}",
    });
    expect(status).toBe(200);
    expect(body).toEqual({ title: "{count} بالقرب منك", body: "{stores}" });
  });

  it.each([
    [{ ...combined, title: "{name} قريب" }],
    [{ ...combined, body: "{stores} {offer}" }],
    [{ ...combined, body: "{ stores }" }],
    [{ ...combined, title: "عروض { قريبة" }],
    [{ ...combined, body: "عروض قريبة }" }],
    [{ title: "{count} بالقرب منك", body: "بدون أسماء" }],
    [{ ...combined, title: "x" }],
    [{ ...combined, title: "x".repeat(81) }],
    [{ ...combined, body: "{stores}" + "x".repeat(233) }],
    [{ ...combined, storeId: STORE }],
    [{ title: combined.title }],
  ])("rejects an unsafe or invalid text for several stores %#", async (body) => {
    const result = await call("PUT", "/admin/proximity-combined", "admin", body);
    expect(result.status).toBe(400);
    expect(service.updateCombined).not.toHaveBeenCalled();
  });

  it("explains a wrong placeholder", async () => {
    const { body } = await call("PUT", "/admin/proximity-combined", "admin", {
      ...combined,
      title: "{name}",
    });
    expect(JSON.stringify(body)).toContain("{stores} and {count}");
  });
});
