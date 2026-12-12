import { ConflictException, ForbiddenException } from "@nestjs/common";
import { Prisma } from "@prisma/client";
import {
  INVOICE_MAX_ATTEMPTS,
  invoiceContention,
  MerchantController,
} from "../src/merchant/merchant.controller";

const CUSTOMER = "c1c1c1c1-0000-4000-8000-000000000001";
const USER = { id: "m", role: "MERCHANT" } as any;
const qr = (sub: string) =>
  `yallacash://customer?token=h.${Buffer.from(JSON.stringify({ sub })).toString("base64url")}.s`;
const DTO = { customerQrPayload: qr(CUSTOMER), amountSyp: 6_000, idempotencyKey: "k" };
const INVOICE = { id: "t1", customerId: CUSTOMER, amountSyp: 6_000 };

const prismaError = (code: string, target?: unknown) =>
  new Prisma.PrismaClientKnownRequestError(code, {
    code,
    clientVersion: "test",
    meta: target === undefined ? undefined : { target },
  });
const conflict = () => prismaError("P2034");
const sameKey = () => prismaError("P2002", ["idempotencyKey"]);

function setup(...outcomes: unknown[]) {
  const registerInvoice = jest.fn();
  for (const outcome of outcomes) {
    if (outcome instanceof Error) registerInvoice.mockRejectedValueOnce(outcome);
    else registerInvoice.mockResolvedValueOnce(outcome);
  }
  return { registerInvoice, controller: new MerchantController({ registerInvoice } as any) };
}

describe("which invoice errors are retried", () => {
  it("only serialization conflicts and a duplicate idempotency key", () => {
    expect(invoiceContention(conflict())).toBe("conflict");
    expect(invoiceContention(sameKey())).toBe("same-key");
    expect(invoiceContention(prismaError("P2002", "idempotencyKey"))).toBe("same-key");
    for (const error of [
      prismaError("P2002", ["phone"]),
      prismaError("P2002", ["idempotencyKey", "storeId"]),
      prismaError("P2002", "LoyaltyTransaction_pkey"),
      prismaError("P2002"),
      prismaError("P2025"),
      prismaError("P2028"),
      new ForbiddenException("x"),
      new Error("P2034"),
    ]) {
      expect(invoiceContention(error)).toBeNull();
    }
  });
});

describe("invoice retry", () => {
  it("returns the first success without calling again", async () => {
    const { controller, registerInvoice } = setup(INVOICE);
    await expect(controller.registerInvoice(USER, DTO)).resolves.toBe(INVOICE);
    expect(registerInvoice).toHaveBeenCalledTimes(1);
  });

  it("runs again with the same user, QR, amount and key after a conflict", async () => {
    const { controller, registerInvoice } = setup(conflict(), conflict(), INVOICE);
    await expect(controller.registerInvoice(USER, DTO)).resolves.toBe(INVOICE);
    expect(registerInvoice.mock.calls).toEqual([
      ["m", DTO],
      ["m", DTO],
      ["m", DTO],
    ]);
  });

  it("is bounded, and then reports the original error", async () => {
    const errors = Array.from({ length: INVOICE_MAX_ATTEMPTS + 3 }, conflict);
    const { controller, registerInvoice } = setup(...errors);
    await expect(controller.registerInvoice(USER, DTO)).rejects.toBe(errors[INVOICE_MAX_ATTEMPTS - 1]);
    expect(registerInvoice).toHaveBeenCalledTimes(INVOICE_MAX_ATTEMPTS);
  });

  it("retries a duplicate key once; a second one is not contention", async () => {
    const second = sameKey();
    const { controller, registerInvoice } = setup(sameKey(), second, INVOICE);
    await expect(controller.registerInvoice(USER, DTO)).rejects.toBe(second);
    expect(registerInvoice).toHaveBeenCalledTimes(2);
  });

  it("does not retry another unique violation or a business refusal", async () => {
    for (const error of [prismaError("P2002", ["phone"]), new ForbiddenException("Merchant account is not active.")]) {
      const { controller, registerInvoice } = setup(error, INVOICE);
      await expect(controller.registerInvoice(USER, DTO)).rejects.toBe(error);
      expect(registerInvoice).toHaveBeenCalledTimes(1);
    }
  });

  it("passes on the service's 409 from a retried attempt without trying again", async () => {
    const refusal = new ConflictException("This idempotency key was already used for a different invoice.");
    const { controller, registerInvoice } = setup(sameKey(), refusal, INVOICE);
    await expect(controller.registerInvoice(USER, DTO)).rejects.toBe(refusal);
    expect(registerInvoice).toHaveBeenCalledTimes(2);
  });
});
