import { AuthService } from "../src/auth/auth.service";
import { VerifyPhoneOtpDto } from "../src/auth/dto/auth.dto";
import { normalizePhone } from "../src/auth/phone";
import { CustomerService } from "../src/customer/customer.service";
import { createFakeOtpPrisma } from "./support/fake-otp-prisma";

/** One mobile is one account and one set of OTP limits, however it is typed. */

const CANONICAL = "+963991234567";
const SPELLINGS = [
  "0991234567",
  "991234567",
  "963991234567",
  "+963991234567",
  "00963991234567",
  "+963 099-123-4567",
  "(099) 123 4567",
  "٠٩٩١٢٣٤٥٦٧",
  "\u200E+963 99 123 4567",
];

describe("normalizePhone", () => {
  it.each(SPELLINGS)("%j is +963991234567", (raw) => {
    expect(normalizePhone(raw)).toBe(CANONICAL);
  });

  it.each([
    "",
    "099123456",
    "09912345678",
    "0111234567",
    "+963111234567",
    "+491512345678",
    "+9639912345670",
    "++963991234567",
    "099123456a",
    "099123456+7",
  ])("refuses %j", (raw) => {
    expect(() => normalizePhone(raw)).toThrow("رقم موبايل سوري");
  });
});

describe("phone sign-in across spellings", () => {
  beforeEach(() => {
    jest.spyOn(Date, "now").mockReturnValue(Date.UTC(2026, 0, 1, 12));
  });
  afterEach(() => jest.restoreAllMocks());

  function setup(config: Record<string, unknown> = {}) {
    const fake = createFakeOtpPrisma();
    const values: Record<string, unknown> = {
      PHONE_AUTH_ENABLED: true,
      ...config,
    };
    const sent: { phone: string; code: string }[] = [];
    const service = new AuthService(
      fake.prisma as never,
      {
        get: (key: string, fallback?: unknown) => values[key] ?? fallback,
        getOrThrow: () => "test-pepper-0123456789",
      } as never,
      {} as never,
      {} as never,
      {} as never,
      {
        isConfigured: () => true,
        sendOtp: async (phone: string, code: string) =>
          void sent.push({ phone, code }),
      } as never,
    );
    jest
      .spyOn(service as never, "issueAuthResponse" as never)
      .mockImplementation((async (user: unknown) => ({ user })) as never);
    const start = (phone: string) => service.requestPhoneOtp({ phone });
    const verify = (challengeId: string, phone: string, code: string) =>
      service.verifyPhoneOtp({
        challengeId,
        phone,
        code,
        name: "Customer",
      } as VerifyPhoneOtpDto);
    return { fake, sent, start, verify };
  }
  const OPEN = {
    OTP_RESEND_COOLDOWN_SECONDS: 0,
    OTP_MAX_SENDS_PER_HOUR: 100,
    OTP_MAX_SENDS_PER_DAY: 100,
  };

  it("the cooldown allows one SMS, also for simultaneous requests", async () => {
    const t = setup();
    const results = await Promise.allSettled(SPELLINGS.map(t.start));
    expect(results.filter((r) => r.status === "fulfilled")).toHaveLength(1);
    expect(t.sent.map((s) => s.phone)).toEqual([CANONICAL]);
    expect(new Set(t.fake.lockKeys).size).toBe(1);
  });

  it.each([
    ["hourly", { OTP_MAX_SENDS_PER_HOUR: 3 }],
    ["daily", { OTP_MAX_SENDS_PER_DAY: 3 }],
  ])("the %s cap counts every spelling", async (_name, cap) => {
    const t = setup({ ...OPEN, ...cap });
    for (const raw of SPELLINGS.slice(0, 3)) await t.start(raw);
    await expect(t.start(SPELLINGS[3])).rejects.toMatchObject({ status: 429 });
    expect(t.sent).toHaveLength(3);
  });

  it("wrong guesses add up across spellings", async () => {
    const t = setup(OPEN);
    const { challengeId } = await t.start("0991234567");
    const { code } = t.sent[0];
    const wrong = code === "000000" ? "111111" : "000000";
    for (const raw of SPELLINGS.slice(0, 5)) {
      await expect(t.verify(challengeId, raw, wrong)).rejects.toThrow(
        "OTP code is incorrect.",
      );
    }
    await expect(t.verify(challengeId, CANONICAL, code)).rejects.toThrow(
      "Too many OTP attempts.",
    );
    await expect(t.start("963991234567")).rejects.toMatchObject({
      status: 429,
    });
  });

  it("every spelling reaches the same single account", async () => {
    const t = setup(OPEN);
    const ids = new Set<string>();
    for (const [i, raw] of SPELLINGS.entries()) {
      const { challengeId } = await t.start(raw);
      // The code is confirmed with yet another spelling.
      const other = SPELLINGS[(i + 1) % SPELLINGS.length];
      const { user } = (await t.verify(
        challengeId,
        other,
        t.sent.at(-1)!.code,
      )) as unknown as { user: { id: string } };
      ids.add(user.id);
    }
    expect(ids.size).toBe(1);
    expect(t.fake.users.map((u) => u.phone)).toEqual([CANONICAL]);
    expect(new Set(t.fake.challenges.map((c) => c.phone))).toEqual(
      new Set([CANONICAL]),
    );
  });

  it("an invalid number creates no code and sends nothing", async () => {
    const t = setup();
    await expect(t.start("+491512345678")).rejects.toMatchObject({
      status: 400,
    });
    expect(t.fake.challenges).toHaveLength(0);
    expect(t.sent).toHaveLength(0);
  });
});

describe("profile update from older apps", () => {
  const update = (phone: string) => {
    const prisma = {
      user: { findUnique: async () => ({ phone: CANONICAL }) },
      customerProfile: {
        update: async () => ({
          pointsBalance: 0n,
          createdAt: new Date(0),
          user: { phone: CANONICAL, authMethod: "PHONE" },
        }),
      },
    };
    const none = {} as never;
    return new CustomerService(
      prisma as never,
      none,
      none,
      none,
    ).updateProfile("u", { name: "Customer", governorate: "إدلب", phone });
  };

  it("accepts the own number in its local form, and no other", async () => {
    await expect(update("0991234567")).resolves.toBeDefined();
    await expect(update("0991234568")).rejects.toThrow("require verification");
    await expect(update("12345678")).rejects.toThrow("require verification");
  });
});
