import {
  Body,
  Controller,
  Get,
  INestApplication,
  Param,
  Post,
  ValidationPipe,
} from "@nestjs/common";
import { METHOD_METADATA, PATH_METADATA } from "@nestjs/common/constants";
import { APP_GUARD, APP_INTERCEPTOR, Reflector } from "@nestjs/core";
import { JwtService } from "@nestjs/jwt";
import { Test } from "@nestjs/testing";
import { UserRole } from "@prisma/client";
import { AdminAccountDeletionController } from "../src/account-deletion/account-deletion.controllers";
import { AdminController } from "../src/admin/admin.controller";
import { CustomerHistoryController } from "../src/admin/customer-history.controller";
import { AdminAssistantController } from "../src/assistant/admin-assistant.controller";
import { CampaignsController } from "../src/campaigns/campaigns.controller";
import { AdminMerchantTeamController } from "../src/merchant/merchant-team.controller";
import { AdminEngagementController } from "../src/engagement/engagement.controllers";
import {
  ADMIN_PERMISSIONS,
  ADMIN_PERMISSION_KEY,
  AnyAdmin,
  ROLE_PERMISSIONS,
  RequirePermission,
  effectivePermissions,
} from "../src/auth/admin-permissions";
import { ROLES_KEY } from "../src/auth/auth.constants";
import { Roles } from "../src/auth/decorators/roles.decorator";
import { JwtAuthGuard } from "../src/auth/guards/jwt-auth.guard";
import { RolesGuard } from "../src/auth/guards/roles.guard";
import { AdminDiscoveryController } from "../src/discovery/admin-discovery.controller";
import { CrmController, FinanceController } from "../src/insights/insights.controller";
import { AdminMembershipController } from "../src/membership/admin-membership.controller";
import { AdminOffersController } from "../src/offers/admin-offers.controller";
import { PrismaService } from "../src/prisma/prisma.service";
import { AdminProximityController } from "../src/proximity/proximity.controllers";
import { AdminAccess, AdminAccessService } from "../src/staff/admin-access.service";
import { AdminAuditInterceptor } from "../src/staff/admin-audit.interceptor";
import { AdminAuditService, AuditEntry, sanitizeForAudit } from "../src/staff/admin-audit.service";
import { AdminPermissionGuard } from "../src/staff/admin-permission.guard";
import { Audited } from "../src/staff/audited.decorator";
import { StaffController } from "../src/staff/staff.controller";

/**
 * Admin staff permissions: every admin route is annotated (or deliberately
 * Super Admin only), and the guard enforces roles over real HTTP requests,
 * with refusals and changes written to the audit log.
 */

const ADMIN_CONTROLLERS = [
  AdminController,
  CustomerHistoryController,
  AdminAssistantController,
  AdminDiscoveryController,
  AdminMembershipController,
  AdminOffersController,
  AdminAccountDeletionController,
  AdminProximityController,
  CrmController,
  FinanceController,
  StaffController,
  CampaignsController,
  AdminMerchantTeamController,
  AdminEngagementController,
];

/** Routes intentionally left to Super Admins (team management). */
const SUPER_ADMIN_ONLY = new Set(["StaffController.list", "StaffController.create", "StaffController.update"]);

describe("permission annotations", () => {
  const reflector = new Reflector();

  it("every admin route declares its permission (or is a known Super Admin route)", () => {
    const unannotated: string[] = [];
    let routes = 0;
    for (const controller of ADMIN_CONTROLLERS) {
      expect(reflector.get(ROLES_KEY, controller)).toEqual([UserRole.ADMIN]);
      for (const name of Object.getOwnPropertyNames(controller.prototype)) {
        const handler = (controller.prototype as unknown as Record<string, unknown>)[name];
        if (name === "constructor" || typeof handler !== "function") continue;
        if (Reflect.getMetadata(METHOD_METADATA, handler) === undefined) continue;
        routes++;
        const permissions = reflector.get<string[]>(ADMIN_PERMISSION_KEY, handler as never);
        const id = `${controller.name}.${name}`;
        if (!permissions?.length && !SUPER_ADMIN_ONLY.has(id)) unannotated.push(id);
        for (const p of permissions ?? []) {
          expect(["any-admin", ...ADMIN_PERMISSIONS]).toContain(p);
        }
        expect(Reflect.getMetadata(PATH_METADATA, handler)).toBeDefined();
      }
    }
    expect(unannotated).toEqual([]);
    expect(routes).toBeGreaterThan(120);
  });

  it("role presets only use known permissions; extras are filtered", () => {
    for (const list of Object.values(ROLE_PERMISSIONS)) {
      for (const p of list) expect(ADMIN_PERMISSIONS).toContain(p);
    }
    expect(effectivePermissions("READ_ONLY", ["finance.settle", "bogus"])).toContain("finance.settle");
    expect(effectivePermissions("READ_ONLY", ["bogus"])).not.toContain("bogus");
    expect(effectivePermissions("UNKNOWN")).toEqual([]);
    // Read-only can change nothing.
    for (const p of ROLE_PERMISSIONS.READ_ONLY) expect(p).toMatch(/\.view$/);
  });

  it("the audit sanitizer removes secrets and converts BigInt", () => {
    expect(
      sanitizeForAudit({ password: "x", temporaryPassword: "y", refreshToken: "z", amount: 5n, nested: { otpCode: 1, ok: true } }),
    ).toEqual({ password: "[redacted]", temporaryPassword: "[redacted]", refreshToken: "[redacted]", amount: "5", nested: { otpCode: "[redacted]", ok: true } });
  });
});

// ---- HTTP: the real guard chain on a probe controller ----

@Roles(UserRole.ADMIN)
@Controller("admin/probe")
class ProbeController {
  @RequirePermission("finance.view")
  @Get("finance")
  finance() {
    return { ok: "finance" };
  }

  @RequirePermission("customers.points")
  @Audited({ action: "points.grant", entityType: "customer", idParam: "id", snapshot: async (_p, id) => ({ balance: balances[id!] }) })
  @Post("points/:id")
  grant(@Param("id") id: string, @Body() body: { amount: number; reason?: string }) {
    balances[id] += body.amount;
    return { balance: balances[id] };
  }

  @Get("unannotated")
  unannotated() {
    return { ok: "super" };
  }

  @AnyAdmin()
  @Get("any")
  any() {
    return { ok: "any" };
  }

  @RequirePermission("finance.settle")
  @Post("explode")
  explode() {
    throw new Error("boom");
  }
}

@Roles(UserRole.CUSTOMER)
@Controller("customer/probe")
class CustomerProbeController {
  @Get()
  get() {
    return { ok: "customer" };
  }
}

const balances: Record<string, number> = {};
const IDS = {
  super: "00000000-0000-4000-8000-000000000001",
  finance: "00000000-0000-4000-8000-000000000002",
  readonly: "00000000-0000-4000-8000-000000000003",
  marketing: "00000000-0000-4000-8000-000000000004",
  customer: "00000000-0000-4000-8000-000000000005",
};
const ROLE_OF: Record<string, AdminAccess["staffRole"]> = {
  [IDS.super]: "SUPER_ADMIN",
  [IDS.finance]: "FINANCE",
  [IDS.readonly]: "READ_ONLY",
  [IDS.marketing]: "MARKETING",
};

describe("HTTP: AdminPermissionGuard and audit", () => {
  let app: INestApplication;
  let baseUrl: string;
  let audit: AuditEntry[];

  beforeEach(async () => {
    audit = [];
    balances["c1"] = 100;
    const prisma = {
      user: {
        findUnique: jest.fn(async ({ where }: any) => ({
          id: where.id,
          role: where.id === IDS.customer ? UserRole.CUSTOMER : UserRole.ADMIN,
          isActive: true,
        })),
      },
    };
    const access = {
      resolve: jest.fn(async (userId: string): Promise<AdminAccess> => {
        const staffRole = ROLE_OF[userId];
        return {
          userId,
          displayName: `staff ${staffRole}`,
          email: null,
          staffRole,
          permissions: staffRole === "SUPER_ADMIN" ? [...ADMIN_PERMISSIONS] : effectivePermissions(staffRole),
          isOwner: userId === IDS.super,
        };
      }),
    };
    const moduleRef = await Test.createTestingModule({
      controllers: [ProbeController, CustomerProbeController],
      providers: [
        { provide: PrismaService, useValue: prisma },
        { provide: AdminAccessService, useValue: access },
        { provide: AdminAuditService, useValue: { record: async (e: AuditEntry) => void audit.push(e) } },
        {
          provide: JwtService,
          useValue: { verifyAsync: async (token: string) => ({ sub: token, role: token === IDS.customer ? "CUSTOMER" : "ADMIN" }) },
        },
        { provide: APP_GUARD, useClass: JwtAuthGuard },
        { provide: APP_GUARD, useClass: RolesGuard },
        { provide: APP_GUARD, useClass: AdminPermissionGuard },
        { provide: APP_INTERCEPTOR, useClass: AdminAuditInterceptor },
      ],
    }).compile();
    app = moduleRef.createNestApplication();
    app.useGlobalPipes(new ValidationPipe({ transform: true }));
    await app.listen(0, "127.0.0.1");
    baseUrl = (await app.getUrl()).replace("[::1]", "127.0.0.1");
  });
  afterEach(() => app.close());

  const call = async (method: string, path: string, who: string, body?: unknown) => {
    const res = await fetch(`${baseUrl}${path}`, {
      method,
      headers: { authorization: `Bearer ${who}`, "content-type": "application/json" },
      body: body ? JSON.stringify(body) : undefined,
    });
    return { status: res.status, body: (await res.json()) as any };
  };

  it("grants by permission and refuses everything else (403, audited)", async () => {
    expect((await call("GET", "/admin/probe/finance", IDS.finance)).status).toBe(200);
    expect((await call("GET", "/admin/probe/finance", IDS.readonly)).status).toBe(200);
    expect((await call("GET", "/admin/probe/finance", IDS.marketing)).status).toBe(403);
    expect((await call("POST", "/admin/probe/points/c1", IDS.readonly, { amount: 5 })).status).toBe(403);
    expect(balances["c1"]).toBe(100); // nothing changed
    const denied = audit.filter((e) => e.result === "DENIED");
    expect(denied).toHaveLength(2);
    expect(denied[1]).toMatchObject({ actorUserId: IDS.readonly, action: "permission.denied", path: "/admin/probe/points/c1", statusCode: 403 });
  });

  it("a route without an annotation is Super Admin only (fail closed)", async () => {
    expect((await call("GET", "/admin/probe/unannotated", IDS.finance)).status).toBe(403);
    expect((await call("GET", "/admin/probe/unannotated", IDS.super)).status).toBe(200);
    expect((await call("GET", "/admin/probe/any", IDS.readonly)).status).toBe(200);
  });

  it("non-admin routes are not affected; customers stay out of admin routes", async () => {
    expect((await call("GET", "/customer/probe", IDS.customer)).status).toBe(200);
    expect((await call("GET", "/admin/probe/any", IDS.customer)).status).toBe(403);
    expect(audit).toEqual([]);
  });

  it("a change is audited with actor, before/after, input, reason and result", async () => {
    const res = await call("POST", "/admin/probe/points/c1", IDS.finance, { amount: 25, reason: "تعويض" });
    expect(res.status).toBe(201);
    expect(audit).toHaveLength(1);
    expect(audit[0]).toMatchObject({
      actorUserId: IDS.finance,
      actorName: "staff FINANCE",
      actorRole: "FINANCE",
      action: "points.grant",
      entityType: "customer",
      entityId: "c1",
      before: { balance: 100 },
      after: { balance: 125 },
      input: { amount: 25, reason: "تعويض" },
      reason: "تعويض",
      result: "SUCCESS",
      statusCode: 201,
      method: "POST",
    });
  });

  it("a failed change is audited as FAILURE and the error is unchanged", async () => {
    const res = await call("POST", "/admin/probe/explode", IDS.finance, {});
    expect(res.status).toBe(500);
    expect(audit).toEqual([expect.objectContaining({ result: "FAILURE", statusCode: 500, action: "POST probe/explode" })]);
  });

  it("reads are not audited", async () => {
    await call("GET", "/admin/probe/finance", IDS.finance);
    expect(audit).toEqual([]);
  });
});
