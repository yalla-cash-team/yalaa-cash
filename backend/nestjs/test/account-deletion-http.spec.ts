import { INestApplication, ValidationPipe } from "@nestjs/common";
import { APP_GUARD } from "@nestjs/core";
import { JwtService } from "@nestjs/jwt";
import { Test } from "@nestjs/testing";
import { UserRole } from "@prisma/client";
import { json } from "express";
import {
  AdminAccountDeletionController,
  CustomerAccountDeletionController,
} from "../src/account-deletion/account-deletion.controllers";
import { AccountDeletionService } from "../src/account-deletion/account-deletion.service";
import { JwtAuthGuard } from "../src/auth/guards/jwt-auth.guard";
import { RolesGuard } from "../src/auth/guards/roles.guard";
import { PrismaService } from "../src/prisma/prisma.service";

/**
 * Who may reach the account deletion endpoints, behind the real guards and
 * ValidationPipe. The deletion itself runs against real PostgreSQL in
 * integration/account-deletion.pg.spec.ts.
 */
const CUSTOMER_ID = "33333333-3333-4333-8333-333333333333";
const ROLES: Record<string, UserRole> = {
  admin: UserRole.ADMIN,
  customer: UserRole.CUSTOMER,
  merchant: UserRole.MERCHANT,
};
const service = {
  status: jest.fn(async () => ({ status: "NONE", requestedAt: null })),
  request: jest.fn(async () => ({ status: "REQUESTED", requestedAt: "2026-12-15T00:00:00.000Z" })),
  listOpen: jest.fn(async () => ({ items: [] })),
  deleteCustomer: jest.fn(async () => ({ mode: "ERASED" })),
};

let app: INestApplication;
let base: string;

beforeAll(async () => {
  const moduleRef = await Test.createTestingModule({
    controllers: [CustomerAccountDeletionController, AdminAccountDeletionController],
    providers: [
      { provide: AccountDeletionService, useValue: service },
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

describe("customer request", () => {
  it("lets only the signed-in customer ask, for their own account", async () => {
    expect((await call("GET", "/customer/account-deletion")).status).toBe(401);
    for (const who of ["admin", "merchant"]) {
      expect((await call("POST", "/customer/account-deletion", who)).status).toBe(403);
    }
    const status = await call("GET", "/customer/account-deletion", "customer");
    expect(status.status).toBe(200);
    expect(service.status).toHaveBeenCalledWith("customer");
    const asked = await call("POST", "/customer/account-deletion", "customer");
    expect(asked.status).toBe(201);
    expect(asked.body.status).toBe("REQUESTED");
    expect(service.request).toHaveBeenCalledWith("customer");
  });
});

describe("admin deletion", () => {
  it("is for administrators only", async () => {
    for (const who of ["customer", "merchant"]) {
      expect((await call("GET", "/admin/account-deletion-requests", who)).status).toBe(403);
      expect((await call("DELETE", `/admin/customers/${CUSTOMER_ID}`, who)).status).toBe(403);
    }
    expect(service.deleteCustomer).not.toHaveBeenCalled();
    expect((await call("GET", "/admin/account-deletion-requests", "admin")).status).toBe(200);
  });

  it("passes the balance confirmation only when it is explicitly true", async () => {
    await call("DELETE", `/admin/customers/${CUSTOMER_ID}`, "admin");
    await call("DELETE", `/admin/customers/${CUSTOMER_ID}?confirmBalance=false`, "admin");
    await call("DELETE", `/admin/customers/${CUSTOMER_ID}?confirmBalance=true`, "admin");
    expect(service.deleteCustomer.mock.calls).toEqual([
      ["admin", CUSTOMER_ID, false],
      ["admin", CUSTOMER_ID, false],
      ["admin", CUSTOMER_ID, true],
    ]);
  });

  it("rejects a malformed customer id or unknown query fields", async () => {
    expect((await call("DELETE", "/admin/customers/not-a-uuid", "admin")).status).toBe(400);
    expect(
      (await call("DELETE", `/admin/customers/${CUSTOMER_ID}?force=true`, "admin")).status,
    ).toBe(400);
    expect(service.deleteCustomer).not.toHaveBeenCalled();
  });
});
