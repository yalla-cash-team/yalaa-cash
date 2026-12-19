import { Logger } from "@nestjs/common";
import { AuthService } from "../src/auth/auth.service";
import { LinkSyriaOtpService } from "../src/auth/linksyria/linksyria-otp.service";
import { MsgPlusOtpService } from "../src/auth/msgplus/msgplus-otp.service";
import { OtpSmsService } from "../src/auth/otp-sms.service";
import { envValidationSchema } from "../src/config/env.validation";
import { createFakeOtpPrisma } from "./support/fake-otp-prisma";

/** MsgPlus OTP delivery. `fetch` is mocked: no SMS and no network. */

const KEY = "msgplus-secret-key";
const CODE = "482916";
const PHONE = "+963991234567";
const SETTINGS = {
  MSGPLUS_API_KEY: KEY,
  MSGPLUS_SENDER: 221,
  MSGPLUS_TEMPLATE_ID: 3,
  MSGPLUS_CODE_VARIABLE: "P3",
};

const fetchMock = jest.fn();
const logged: string[] = [];
const realFetch = global.fetch;

beforeEach(() => {
  fetchMock.mockReset();
  global.fetch = fetchMock as never;
  logged.length = 0;
  for (const level of ["log", "warn", "error"] as const) {
    jest
      .spyOn(Logger.prototype, level)
      .mockImplementation((...args: unknown[]) => {
        logged.push(args.map(String).join(" "));
      });
  }
});
afterEach(() => {
  global.fetch = realFetch;
  jest.restoreAllMocks();
});

function configOf(values: Record<string, unknown>) {
  return {
    get: (key: string, fallback?: unknown) => values[key] ?? fallback,
    getOrThrow: () => "test-pepper-0123456789",
  } as never;
}
const adapter = (values: Record<string, unknown> = SETTINGS) =>
  new MsgPlusOtpService(configOf(values));
const answer = (status: number, body: unknown) =>
  fetchMock.mockResolvedValue(
    new Response(typeof body === "string" ? body : JSON.stringify(body), {
      status,
    }),
  );
const queued = () =>
  answer(202, { success: true, sms_log_id: 42, queued: true });

async function failureOf(send: Promise<unknown>) {
  const error = await send.then(
    () => undefined,
    (e: unknown) => e as { getStatus(): number; getResponse(): unknown },
  );
  if (!error) throw new Error("expected a failure");
  return {
    status: error.getStatus(),
    body: error.getResponse() as { message: string; reason: string },
  };
}

function expectNoSecrets(extra: unknown = "") {
  const text = logged.join("\n") + JSON.stringify(extra);
  for (const secret of [KEY, CODE, "991234567"]) {
    expect(text).not.toContain(secret);
  }
}

describe("MsgPlus request", () => {
  it("matches API v1 and the approved template", async () => {
    queued();
    await adapter().sendOtp(PHONE, CODE);

    expect(fetchMock).toHaveBeenCalledTimes(1);
    const [url, init] = fetchMock.mock.calls[0];
    expect(url).toBe("https://sms.msgplus.tech/api/v1/send");
    expect(init.method).toBe("POST");
    expect(init.redirect).toBe("error");
    expect(init.headers.Authorization).toBe(`Bearer ${KEY}`);
    expect(
      Math.abs(Number(init.headers["X-Timestamp"]) - Date.now() / 1000),
    ).toBeLessThan(5);
    expect(JSON.parse(init.body)).toEqual({
      sender_id: 221,
      template_id: 3,
      numbers: ["963991234567"],
      vars: { P1: "العميل", P2: "يلا كاش", P3: CODE },
    });
    expect(logged.join()).toContain("sms_log_id=42");
    expectNoSecrets();
  });

  it.each([
    "0991234567",
    "991234567",
    "963991234567",
    "+963 99 123 4567",
    "00963991234567",
    "+9630991234567",
  ])("sends %s as 963991234567", async (phone) => {
    queued();
    await adapter().sendOtp(phone, CODE);
    expect(JSON.parse(fetchMock.mock.calls[0][1].body).numbers).toEqual([
      "963991234567",
    ]);
  });

  it.each(["+491701234567", "0111234567", "99123456"])(
    "refuses %s without a request",
    async (phone) => {
      expect((await failureOf(adapter().sendOtp(phone, CODE))).status).toBe(400);
      expect(fetchMock).not.toHaveBeenCalled();
    },
  );

  it.each(["MSGPLUS_API_KEY", "MSGPLUS_SENDER", "MSGPLUS_TEMPLATE_ID"])(
    "is not configured without %s",
    async (name) => {
      const service = adapter({ ...SETTINGS, [name]: undefined });
      expect(service.isConfigured()).toBe(false);
      expect((await failureOf(service.sendOtp(PHONE, CODE))).status).toBe(503);
      expect(fetchMock).not.toHaveBeenCalled();
    },
  );
});

describe("MsgPlus failures: one request, a safe answer, the cause in the log", () => {
  it.each([
    [400, { code: "INSUFFICIENT_BALANCE" }, "INSUFFICIENT BALANCE"],
    [422, { message: "رصيد غير كافٍ" }, "INSUFFICIENT BALANCE"],
    [400, { code: "TIMESTAMP_REQUIRED" }, "server clock"],
    [401, { error: `bad key ${KEY}` }, "MSGPLUS_API_KEY"],
    [403, {}, "not approved"],
    [422, { message: `vars P3=${CODE} for 963991234567` }, "not accepted"],
    [429, {}, "rate limit"],
    [200, { success: false, error: `refused ${CODE}` }, "not accepted"],
  ])("HTTP %s %j", async (status, body, cause) => {
    answer(status, body);
    const failure = await failureOf(adapter().sendOtp(PHONE, CODE));
    expect(failure.status).toBe(503);
    expect(failure.body.reason).toBe("sms_unavailable");
    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(logged.join()).toContain(cause);
    expectNoSecrets(failure.body);
  });

  it.each([
    ["a timeout", new DOMException("aborted", "TimeoutError"), "timed out"],
    [
      "a lost connection",
      new TypeError("fetch failed", { cause: { code: "ECONNRESET" } }),
      "ECONNRESET",
    ],
  ])("%s is unconfirmed and never retried", async (_name, error, cause) => {
    fetchMock.mockRejectedValue(error);
    const failure = await failureOf(adapter().sendOtp(PHONE, CODE));
    expect(failure).toMatchObject({
      status: 503,
      body: { reason: "sms_unconfirmed" },
    });
    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(logged.join()).toContain(cause);
    expectNoSecrets(failure.body);
  });

  it("a server error is unconfirmed and never retried", async () => {
    answer(502, "<html>bad gateway</html>");
    const failure = await failureOf(adapter().sendOtp(PHONE, CODE));
    expect(failure.body.reason).toBe("sms_unconfirmed");
    expect(fetchMock).toHaveBeenCalledTimes(1);
  });

  it("really stops waiting after MSGPLUS_TIMEOUT_MS", async () => {
    fetchMock.mockImplementation(
      (_url, init: RequestInit) =>
        new Promise((_resolve, reject) => {
          // Keeps the process alive; the timeout's own timer does not.
          const alive = setTimeout(() => reject(new Error("no timeout")), 3000);
          init.signal!.addEventListener("abort", () => {
            clearTimeout(alive);
            reject(init.signal!.reason);
          });
        }),
    );
    await failureOf(
      adapter({ ...SETTINGS, MSGPLUS_TIMEOUT_MS: 20 }).sendOtp(PHONE, CODE),
    );
    expect(logged.join()).toContain("timed out");
  });
});

describe("phone sign-in with MsgPlus", () => {
  function auth(values: Record<string, unknown>) {
    const config = configOf({ NODE_ENV: "production", ...SETTINGS, ...values });
    const linkSyria = { isConfigured: () => true, sendOtp: jest.fn() };
    const sms = new OtpSmsService(
      config,
      new MsgPlusOtpService(config),
      linkSyria as unknown as LinkSyriaOtpService,
    );
    const fake = createFakeOtpPrisma({});
    const none = {} as never;
    return {
      linkSyria,
      fake,
      service: new AuthService(
        fake.prisma as never,
        config,
        none,
        none,
        none,
        sms,
      ),
    };
  }

  it("sends the generated code and keeps the client contract", async () => {
    queued();
    const { service, linkSyria } = auth({ PHONE_AUTH_ENABLED: true });
    const result = await service.requestPhoneOtp({ phone: PHONE });
    const { P3 } = JSON.parse(fetchMock.mock.calls[0][1].body).vars;
    expect(P3).toMatch(/^\d{6}$/);
    expect(Object.keys(result).sort()).toEqual([
      "challengeId",
      "expiresInSeconds",
    ]);
    expect(JSON.stringify(result) + logged.join()).not.toContain(P3);
    expect(linkSyria.sendOtp).not.toHaveBeenCalled();

    // The cooldown holds: no second SMS.
    expect(
      (await failureOf(service.requestPhoneOtp({ phone: PHONE }))).status,
    ).toBe(429);
    expect(fetchMock).toHaveBeenCalledTimes(1);
  });

  it("a failed send is not repeated with the other provider", async () => {
    answer(500, {});
    const { service, linkSyria } = auth({ PHONE_AUTH_ENABLED: true });
    await failureOf(service.requestPhoneOtp({ phone: PHONE }));
    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(linkSyria.sendOtp).not.toHaveBeenCalled();
  });

  it("stays off with PHONE_AUTH_ENABLED=false: no code, no SMS", async () => {
    const { service, fake } = auth({ PHONE_AUTH_ENABLED: false });
    const failure = await failureOf(service.requestPhoneOtp({ phone: PHONE }));
    expect(failure.body.reason).toBe("phone_auth_unavailable");
    expect(fake.challenges).toHaveLength(0);
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("SMS_PROVIDER=linksyria goes back to LinkSyria", async () => {
    const { service, linkSyria } = auth({
      PHONE_AUTH_ENABLED: true,
      SMS_PROVIDER: "linksyria",
    });
    await service.requestPhoneOtp({ phone: PHONE });
    expect(linkSyria.sendOtp).toHaveBeenCalledTimes(1);
    expect(fetchMock).not.toHaveBeenCalled();
  });
});

describe("environment", () => {
  const of = (values: Record<string, string>) => {
    const { error, value } = envValidationSchema.validate(values, {
      abortEarly: false,
      allowUnknown: true,
    });
    const wrong = (error?.details ?? []).map((d) => String(d.path[0]));
    return { value, wrong: wrong.filter((n) => /MSGPLUS|SMS_|PHONE/.test(n)) };
  };

  it("accepts the values saved in Render; phone sign-in stays off", () => {
    const { value, wrong } = of({
      MSGPLUS_API_KEY: KEY,
      MSGPLUS_SENDER: "221",
      MSGPLUS_TEMPLATE_ID: "3",
      MSGPLUS_CODE_VARIABLE: "P3",
      PHONE_AUTH_ENABLED: "false",
    });
    expect(wrong).toEqual([]);
    expect(value).toMatchObject({
      ...SETTINGS,
      SMS_PROVIDER: "msgplus",
      MSGPLUS_API_URL: "https://sms.msgplus.tech",
      PHONE_AUTH_ENABLED: false,
    });
  });

  it("starts without them and refuses wrong ones", () => {
    expect(of({ MSGPLUS_SENDER: "" }).wrong).toEqual([]);
    expect(
      of({
        MSGPLUS_SENDER: "YallaCash",
        MSGPLUS_API_URL: "http://sms.msgplus.tech",
        SMS_PROVIDER: "other",
      }).wrong.sort(),
    ).toEqual(["MSGPLUS_API_URL", "MSGPLUS_SENDER", "SMS_PROVIDER"]);
  });
});
