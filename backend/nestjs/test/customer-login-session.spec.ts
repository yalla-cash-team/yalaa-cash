import { AuthMethod } from "@prisma/client";
import { createHmac } from "crypto";
import { AuthService } from "../src/auth/auth.service";
import { normalizeContactPhone } from "../src/auth/phone";
import { CustomerService } from "../src/customer/customer.service";

/**
 * One-tap sign-in of existing customers, sign-up only when no account exists,
 * long-lived customer sessions and the unverified WhatsApp contact number.
 */

const PEPPER = "test-pepper";
const PHONE = "+963900000001";
const CODE = "123456";

interface TokenRow {
  id: string;
  tokenHash: string;
  userId: string;
  expiresAt: Date;
  revokedAt: Date | null;
  replacedById: string | null;
}

function setup(
  user: Record<string, unknown> | null = {
    id: "user-1",
    role: "CUSTOMER",
    isActive: true,
    customer: { userId: "user-1" },
  },
) {
  const tokens: TokenRow[] = [];
  const refreshToken = {
    create: jest.fn(async ({ data }) => {
      const row = {
        id: `token-${tokens.length + 1}`,
        revokedAt: null,
        replacedById: null,
        ...data,
      };
      tokens.push(row);
      return { ...row };
    }),
    findUnique: jest.fn(async ({ where }) => {
      const row = tokens.find((t) => t.tokenHash === where.tokenHash);
      return row ? { ...row, user } : null;
    }),
    update: jest.fn(async ({ where, data }) =>
      Object.assign(tokens.find((t) => t.id === where.id)!, data),
    ),
    updateMany: jest.fn(async ({ where, data }) => {
      const rows = tokens.filter(
        (t) =>
          (where.id === undefined || t.id === where.id) &&
          (where.tokenHash === undefined || t.tokenHash === where.tokenHash) &&
          t.revokedAt === null,
      );
      rows.forEach((t) => Object.assign(t, data));
      return { count: rows.length };
    }),
  };
  const challenge = {
    id: "challenge-1",
    phone: PHONE,
    consumedAt: null,
    expiresAt: new Date(Date.now() + 60_000),
    attempts: 0,
    codeHash: createHmac("sha256", PEPPER)
      .update(`${PHONE}:${CODE}`)
      .digest("hex"),
  };
  const tx = {
    $queryRaw: jest.fn().mockResolvedValue([]),
    user: {
      findFirst: jest.fn().mockResolvedValue(user),
      upsert: jest.fn().mockResolvedValue({ ...user, id: "user-1" }),
    },
    customerProfile: { upsert: jest.fn().mockResolvedValue({}) },
    otpChallenge: {
      findUnique: jest.fn().mockResolvedValue(challenge),
      aggregate: jest.fn().mockResolvedValue({ _sum: { attempts: null } }),
      update: jest.fn().mockResolvedValue({}),
      updateMany: jest.fn().mockResolvedValue({ count: 0 }),
    },
  };
  const prisma = {
    refreshToken,
    user: {
      findUnique: jest.fn().mockResolvedValue(user),
      upsert: jest.fn().mockResolvedValue({
        id: "user-2",
        role: "CUSTOMER",
        isActive: true,
      }),
    },
    customerProfile: { findUnique: jest.fn().mockResolvedValue(null) },
    $transaction: jest.fn((fn: (t: typeof tx) => unknown) => fn(tx)),
  };
  const service = new AuthService(
    prisma as never,
    {
      get: (_key: string, fallback?: unknown) => fallback,
      getOrThrow: () => PEPPER,
    } as never,
    { signAsync: async () => "access" } as never,
    {} as never,
    {
      verifyCustomerToken: jest
        .fn()
        .mockResolvedValue({ subject: "sub-1", email: "a@b.c", phone: null }),
    } as never,
    {} as never,
  );
  return { service, prisma, tx, tokens };
}

const google = {
  provider: AuthMethod.GOOGLE,
  firebaseIdToken: "x".repeat(40),
};
const reasonOf = (error: { getResponse(): unknown }) =>
  (error.getResponse() as { reason?: string }).reason;

describe("Google sign-in of an existing customer", () => {
  it("restores the account by provider identity and changes nothing", async () => {
    const { service, prisma } = setup();
    const result = await service.loginCustomerOAuth(google);
    expect(result.user.id).toBe("user-1");
    expect(prisma.user.findUnique.mock.calls[0][0].where).toEqual({
      oauthProvider_oauthSubject: {
        oauthProvider: "GOOGLE",
        oauthSubject: "sub-1",
      },
    });
    expect(prisma.user.upsert).not.toHaveBeenCalled();
  });

  it("answers account_not_found for an unknown or non-customer identity", async () => {
    for (const user of [
      null,
      { id: "m", role: "MERCHANT", isActive: true, customer: null },
    ]) {
      const { service, prisma, tokens } = setup(user);
      const error = await service.loginCustomerOAuth(google).catch((e) => e);
      expect(error.getStatus()).toBe(404);
      expect(reasonOf(error)).toBe("account_not_found");
      expect(prisma.user.upsert).not.toHaveBeenCalled();
      expect(tokens).toHaveLength(0);
    }
  });

  it("refuses a disabled account", async () => {
    const { service } = setup({
      id: "u",
      role: "CUSTOMER",
      isActive: false,
      customer: { userId: "u" },
    });
    await expect(service.loginCustomerOAuth(google)).rejects.toThrow(
      "User account is disabled.",
    );
  });

  it("saves the contact number on the profile only, never as an identity", async () => {
    const { service, prisma } = setup();
    await service.verifyCustomerOAuth({
      ...google,
      name: "New",
      contactPhone: "0933 123 456",
    });
    const args = prisma.user.upsert.mock.calls[0][0];
    expect(args.create.customer.create.contactPhone).toBe("+963933123456");
    expect(args.create.phone).toBeNull();
    expect(JSON.stringify(args.where)).not.toContain("933123456");
  });
});

describe("phone sign-in without a name", () => {
  const dto = { challengeId: "challenge-1", phone: PHONE, code: CODE };

  it("signs an existing customer in without touching the profile", async () => {
    const { service, tx } = setup();
    const result = await service.verifyPhoneOtp(dto);
    expect(result.user.id).toBe("user-1");
    expect(tx.user.upsert).not.toHaveBeenCalled();
    expect(tx.customerProfile.upsert).not.toHaveBeenCalled();
    expect(tx.otpChallenge.update.mock.calls[0][0].data.consumedAt).toBeTruthy();
  });

  it("keeps the code usable when there is no account yet", async () => {
    const { service, tx } = setup(null);
    const error = await service.verifyPhoneOtp(dto).catch((e) => e);
    expect(reasonOf(error)).toBe("account_not_found");
    expect(tx.otpChallenge.update).not.toHaveBeenCalled();
    expect(tx.user.upsert).not.toHaveBeenCalled();
  });

  it("never reveals whether an account exists to a wrong code", async () => {
    const { service, tx } = setup(null);
    await expect(
      service.verifyPhoneOtp({ ...dto, code: "000000" }),
    ).rejects.toThrow("OTP code is incorrect.");
    expect(tx.user.findFirst).not.toHaveBeenCalled();
  });
});

describe("sessions", () => {
  const DAY = 86_400_000;
  const lifetime = (t: TokenRow) => (t.expiresAt.getTime() - Date.now()) / DAY;

  it("keeps customers signed in for a year, staff for 30 days", async () => {
    const customer = setup();
    await customer.service.loginCustomerOAuth(google);
    expect(lifetime(customer.tokens[0])).toBeCloseTo(365, 1);

    const merchant = setup({ id: "m", role: "MERCHANT", isActive: true });
    await (
      merchant.service as unknown as {
        issueAuthResponse(u: unknown): Promise<unknown>;
      }
    ).issueAuthResponse({ id: "m", role: "MERCHANT", isActive: true });
    expect(lifetime(merchant.tokens[0])).toBeCloseTo(30, 1);
  });

  it("rotates; a lost answer can be repeated once, revoking its replacement", async () => {
    const { service, tokens } = setup();
    const a = (await service.loginCustomerOAuth(google)).refreshToken;
    const b = (await service.refresh(a)).refreshToken;
    const c = (await service.refresh(a)).refreshToken;
    await expect(service.refresh(b)).rejects.toThrow("invalid");
    const d = (await service.refresh(c)).refreshToken;
    expect(d).toBeTruthy();
    // The chain moved on, so the first token is dead for good.
    await expect(service.refresh(a)).rejects.toThrow("invalid");
    expect(tokens.filter((t) => !t.revokedAt)).toHaveLength(1);
  });

  it("refuses a rotated token later, after logout, and for staff", async () => {
    const late = setup();
    const a = (await late.service.loginCustomerOAuth(google)).refreshToken;
    await late.service.refresh(a);
    late.tokens[0].revokedAt = new Date(Date.now() - 11 * 60_000);
    await expect(late.service.refresh(a)).rejects.toThrow("invalid");

    const out = setup();
    const b = (await out.service.loginCustomerOAuth(google)).refreshToken;
    const c = (await out.service.refresh(b)).refreshToken;
    await out.service.logout(c);
    await expect(out.service.refresh(c)).rejects.toThrow("invalid");
    await expect(out.service.refresh(b)).rejects.toThrow("invalid");

    const staff = setup({
      id: "m",
      role: "MERCHANT",
      isActive: true,
      customer: {},
    });
    const issue = staff.service as unknown as {
      issueAuthResponse(u: unknown): Promise<{ refreshToken: string }>;
    };
    const m = (
      await issue.issueAuthResponse({ id: "m", role: "MERCHANT", isActive: true })
    ).refreshToken;
    await staff.service.refresh(m);
    await expect(staff.service.refresh(m)).rejects.toThrow("invalid");
  });
});

describe("contact number", () => {
  it.each([
    ["0933123456", "+963933123456"],
    ["933 123 456", "+963933123456"],
    ["+963 0933-123-456", "+963933123456"],
    ["00963933123456", "+963933123456"],
    ["963933123456", "+963933123456"],
    ["٠٩٣٣١٢٣٤٥٦", "+963933123456"],
    ["+49 151 23456789", "+4915123456789"],
  ])("normalizes %s", (raw, expected) => {
    expect(normalizeContactPhone(raw)).toBe(expected);
  });

  it.each(["0112345678", "12345678", "+963112345678", "abc09331234", "+0123456789"])(
    "refuses %s",
    (raw) => {
      expect(() => normalizeContactPhone(raw)).toThrow();
    },
  );

  it("is updated on the profile without touching the sign-in phone", async () => {
    const update = jest.fn().mockResolvedValue({
      userId: "user-1",
      name: "N",
      contactPhone: "+963933123456",
      governorate: "",
      governorateId: null,
      pointsBalance: 5n,
      createdAt: new Date(0),
      user: { phone: PHONE, authMethod: "PHONE" },
    });
    const service = new CustomerService(
      { customerProfile: { update } } as never,
      {} as never,
      {} as never,
      {} as never,
    );
    const profile = await service.updateContactPhone("user-1", {
      contactPhone: "0933123456",
    });
    expect(update.mock.calls[0][0].data).toEqual({
      contactPhone: "+963933123456",
    });
    expect(profile).toMatchObject({
      phone: PHONE,
      contactPhone: "+963933123456",
      pointsBalance: 5,
    });
  });
});
