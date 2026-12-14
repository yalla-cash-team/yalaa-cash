import { INestApplication, ValidationPipe } from "@nestjs/common";
import { APP_GUARD } from "@nestjs/core";
import { JwtService } from "@nestjs/jwt";
import { Test } from "@nestjs/testing";
import { UserRole } from "@prisma/client";
import { json } from "express";
import { CustomerHistoryController } from "../src/admin/customer-history.controller";
import { CustomerHistoryService } from "../src/admin/customer-history.service";
import { JwtAuthGuard } from "../src/auth/guards/jwt-auth.guard";
import { RolesGuard } from "../src/auth/guards/roles.guard";
import { PrismaService } from "../src/prisma/prisma.service";

/**
 * The read-only customer profile endpoints behind the real guards and
 * ValidationPipe. The queries run against real PostgreSQL in
 * integration/customer-history.pg.spec.ts.
 */
const CUSTOMER_ID = "33333333-3333-4333-8333-333333333333";
const STORE_ID = "44444444-4444-4444-8444-444444444444";
const ROLES: Record<string, UserRole> = {
  admin: UserRole.ADMIN,
  customer: UserRole.CUSTOMER,
  merchant: UserRole.MERCHANT,
};
const service = {
  profile: jest.fn(async () => ({ customer: { id: CUSTOMER_ID } })),
  transactions: jest.fn(async () => ({ items: [], nextCursor: null })),
  pointsLedger: jest.fn(async () => ({ items: [], nextCursor: null })),
};

let app: INestApplication;
let base: string;

beforeAll(async () => {
  const moduleRef = await Test.createTestingModule({
    controllers: [CustomerHistoryController],
    providers: [
      { provide: CustomerHistoryService, useValue: service },
      {
        provide: PrismaService,
        useValue: {
          user: {
            findUnique: async ({ where }: any) =>
              ROLES[where.id] ? { id: where.id, role: ROLES[where.id], isActive: true } : null,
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
    new ValidationPipe({ whitelist: true, transform: true, forbidNonWhitelisted: true }),
  );
  await app.listen(0, "127.0.0.1");
  base = (await app.getUrl()).replace("[::1]", "127.0.0.1");
});
afterAll(() => app.close());
beforeEach(() => jest.clearAllMocks());

async function call(method: string, path: string, as?: string) {
  const response = await fetch(base + path, {
    method,
    headers: as ? { authorization: `Bearer ${as}` } : {},
  });
  const text = await response.text();
  return { status: response.status, body: text ? JSON.parse(text) : null };
}

const paths = [
  `/admin/customers/${CUSTOMER_ID}`,
  `/admin/customers/${CUSTOMER_ID}/transactions`,
  `/admin/customers/${CUSTOMER_ID}/points-ledger`,
];

describe("customer profile endpoints", () => {
  it("are for administrators only", async () => {
    for (const path of paths) {
      expect((await call("GET", path)).status).toBe(401);
      for (const who of ["customer", "merchant"]) {
        expect((await call("GET", path, who)).status).toBe(403);
      }
      expect((await call("GET", path, "admin")).status).toBe(200);
    }
    expect(service.profile).toHaveBeenCalledTimes(1);
    expect(service.transactions).toHaveBeenCalledTimes(1);
    expect(service.pointsLedger).toHaveBeenCalledTimes(1);
  });

  it("are read-only: no write method is routed", async () => {
    for (const path of paths) {
      for (const method of ["POST", "PATCH", "PUT"]) {
        expect((await call(method, path, "admin")).status).toBe(404);
      }
    }
  });

  it("pass validated filters to the service", async () => {
    const from = "2026-11-01T00:00:00.000Z";
    const to = "2026-12-01T00:00:00.000Z";
    await call(
      "GET",
      `/admin/customers/${CUSTOMER_ID}/transactions?limit=50&from=${from}&to=${to}&storeId=${STORE_ID}`,
      "admin",
    );
    expect(service.transactions).toHaveBeenCalledWith(
      CUSTOMER_ID,
      expect.objectContaining({ limit: 50, from, to, storeId: STORE_ID }),
    );
    await call(
      "GET",
      `/admin/customers/${CUSTOMER_ID}/points-ledger?type=ADMIN_GRANT,ADMIN_DEDUCT`,
      "admin",
    );
    expect(service.pointsLedger).toHaveBeenCalledWith(
      CUSTOMER_ID,
      expect.objectContaining({ type: "ADMIN_GRANT,ADMIN_DEDUCT" }),
    );
  });

  it("rejects malformed ids, limits, dates and unknown fields", async () => {
    const bad = [
      "/admin/customers/not-a-uuid",
      "/admin/customers/not-a-uuid/transactions",
      `/admin/customers/${CUSTOMER_ID}/transactions?limit=0`,
      `/admin/customers/${CUSTOMER_ID}/transactions?limit=101`,
      `/admin/customers/${CUSTOMER_ID}/transactions?from=yesterday`,
      `/admin/customers/${CUSTOMER_ID}/transactions?storeId=x`,
      `/admin/customers/${CUSTOMER_ID}/transactions?customerId=${STORE_ID}`,
      `/admin/customers/${CUSTOMER_ID}/points-ledger?type=DROP%20TABLE`,
    ];
    for (const path of bad) {
      expect({ path, status: (await call("GET", path, "admin")).status }).toEqual({
        path,
        status: 400,
      });
    }
    expect(service.profile).not.toHaveBeenCalled();
    expect(service.transactions).not.toHaveBeenCalled();
    expect(service.pointsLedger).not.toHaveBeenCalled();
  });
});
