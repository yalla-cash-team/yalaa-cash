import { ForbiddenException } from "@nestjs/common";
import { MerchantController } from "../src/merchant/merchant.controller";
import { MerchantService } from "../src/merchant/merchant.service";

/**
 * Regression tests for the security audit finding
 * merchant-qr-resolve-skips-active-account-check: an inactive merchant
 * account, or a merchant of an inactive (soft-deleted) store, must not be
 * able to read customer details from a QR code.
 */

const MERCHANT_USER = "22222222-2222-4222-8222-222222222222";
const CUSTOMER_ID = "33333333-3333-4333-8333-333333333333";
const QR = `yallacash://customer/${CUSTOMER_ID}?v=2&token=dummy.jwt.token`;

function setup(account: { storeActive: boolean } | null) {
  const prisma = {
    merchantAccount: {
      findFirst: jest.fn().mockResolvedValue(
        account
          ? {
              id: "acct-1",
              storeId: "store-1",
              isActive: true,
              store: { id: "store-1", isActive: account.storeActive },
            }
          : null,
      ),
    },
    customerProfile: {
      findUnique: jest.fn().mockResolvedValue({
        userId: CUSTOMER_ID,
        name: "Dummy Customer",
        governorate: "",
        governorateId: null,
        cityId: null,
        pointsBalance: 10n,
        createdAt: new Date(0),
        user: { phone: "+963900000001", authMethod: "PHONE", isActive: true },
      }),
    },
  };
  const jwt = {
    verifyAsync: jest.fn().mockResolvedValue({ sub: CUSTOMER_ID, aud: "merchant-scan" }),
  };
  const config = { getOrThrow: jest.fn(() => "q".repeat(32)) };
  const service = new MerchantService(prisma as never, jwt as never, config as never);
  return { prisma, jwt, service };
}

describe("Finding merchant-qr-resolve-skips-active-account-check", () => {
  it("blocks an inactive merchant account before the QR is even decoded", async () => {
    const t = setup(null);
    await expect(
      t.service.resolveCustomerQr(MERCHANT_USER, { payload: QR }),
    ).rejects.toBeInstanceOf(ForbiddenException);
    expect(t.prisma.merchantAccount.findFirst).toHaveBeenCalledWith(
      expect.objectContaining({ where: { userId: MERCHANT_USER, isActive: true } }),
    );
    expect(t.jwt.verifyAsync).not.toHaveBeenCalled();
    expect(t.prisma.customerProfile.findUnique).not.toHaveBeenCalled();
  });

  it("blocks a merchant whose store is inactive or soft-deleted", async () => {
    const t = setup({ storeActive: false });
    await expect(
      t.service.resolveCustomerQr(MERCHANT_USER, { payload: QR }),
    ).rejects.toThrow("Store is not active.");
    expect(t.jwt.verifyAsync).not.toHaveBeenCalled();
    expect(t.prisma.customerProfile.findUnique).not.toHaveBeenCalled();
  });

  it("still resolves the customer for an active merchant of an active store", async () => {
    const t = setup({ storeActive: true });
    const customer = await t.service.resolveCustomerQr(MERCHANT_USER, { payload: QR });
    expect(customer).toMatchObject({ id: CUSTOMER_ID, name: "Dummy Customer" });
    expect(t.jwt.verifyAsync).toHaveBeenCalledWith("dummy.jwt.token", {
      secret: "q".repeat(32),
      audience: "merchant-scan",
    });
  });

  it("sends the merchant only what the scan screen needs", async () => {
    const t = setup({ storeActive: true });
    // The database returns more than the scan may expose: simulate every
    // sensitive field so a regression cannot hide behind a narrow fake.
    t.prisma.customerProfile.findUnique.mockResolvedValue({
      userId: CUSTOMER_ID,
      name: "Dummy Customer",
      governorate: "Damascus",
      governorateId: "gov-1",
      cityId: "city-1",
      pointsBalance: 4321n,
      pointRemainderSyp: 777n,
      createdAt: new Date("2026-03-04T05:06:07Z"),
      user: {
        isActive: true,
        phone: "+963900000001",
        email: "secret@example.com",
        passwordHash: "HASH",
        authMethod: "GOOGLE",
        oauthSubject: "firebase-uid-secret",
      },
    });
    const response = await t.service.resolveCustomerQr(MERCHANT_USER, { payload: QR });
    expect(Object.keys(response).sort()).toEqual(
      ["createdAt", "governorate", "id", "name", "pointsBalance"].sort(),
    );
    expect(response).toEqual({
      id: CUSTOMER_ID,
      name: "Dummy Customer",
      governorate: "Damascus",
      // Placeholders kept only for already installed Merchant apps.
      pointsBalance: 0,
      createdAt: "1970-01-01T00:00:00.000Z",
    });
    const text = JSON.stringify(response);
    for (const secret of [
      "+963900000001",
      "secret@example.com",
      "HASH",
      "firebase-uid-secret",
      "4321",
      "777",
      "city-1",
      "gov-1",
      "2026-03-04",
      "google",
      "GOOGLE",
    ]) {
      expect(text).not.toContain(secret);
    }
  });

  it("asks the database only for the fields the scan shows", async () => {
    const t = setup({ storeActive: true });
    await t.service.resolveCustomerQr(MERCHANT_USER, { payload: QR });
    expect(t.prisma.customerProfile.findUnique).toHaveBeenCalledWith({
      where: { userId: CUSTOMER_ID },
      select: {
        userId: true,
        name: true,
        governorate: true,
        user: { select: { isActive: true } },
      },
    });
  });

  it("passes the authenticated merchant's id from the controller", async () => {
    const service = { resolveCustomerQr: jest.fn().mockResolvedValue({}) };
    const controller = new MerchantController(service as never);
    await controller.resolveCustomerQr(
      { id: MERCHANT_USER, role: "MERCHANT" } as never,
      { payload: QR },
    );
    expect(service.resolveCustomerQr).toHaveBeenCalledWith(MERCHANT_USER, { payload: QR });
  });
});
