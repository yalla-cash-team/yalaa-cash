import { ConflictException } from "@nestjs/common";
import { ConfigService } from "@nestjs/config";
import { JwtService } from "@nestjs/jwt";
import { MerchantService } from "../src/merchant/merchant.service";

/**
 * One idempotency key stands for one invoice. Sequential repeats against the
 * real service and calculator with in-memory tables; simultaneous repeats need
 * real transactions and are in integration/invoice-concurrency.pg.spec.ts.
 */
const QR_SECRET = "test-qr-secret-not-real-0123456789abcdef";
const jwt = new JwtService();

function setup() {
  const rows: any[] = [];
  const ledger: any[] = [];
  const accounts = [
    { id: "a1", userId: "m1", storeId: "s1", isActive: true },
    { id: "a2", userId: "m2", storeId: "s2", isActive: true },
  ];
  const stores: Record<string, any> = {
    s1: { isActive: true, commissionRate: 7, name: "one" },
    s2: { isActive: true, commissionRate: 7, name: "two" },
  };
  const profiles: Record<string, any> = {
    c1: { pointsBalance: 0n, pointRemainderSyp: 0, user: { isActive: true } },
    c2: { pointsBalance: 0n, pointRemainderSyp: 0, user: { isActive: true } },
  };
  const tx = {
    loyaltyTransaction: {
      findUnique: async ({ where }: any) => rows.find((r) => r.idempotencyKey === where.idempotencyKey) ?? null,
      create: async ({ data }: any) => {
        const row = { id: `t${rows.length + 1}`, createdAt: new Date(), ...data };
        rows.push(row);
        return row;
      },
    },
    merchantAccount: {
      findFirst: async ({ where }: any) => {
        const account = accounts.find(
          (a) => a.userId === where.userId && (where.isActive === undefined || a.isActive === where.isActive),
        );
        return account ? { ...account, store: stores[account.storeId] } : null;
      },
    },
    customerProfile: {
      findUnique: async ({ where }: any) => profiles[where.userId] ?? null,
      update: async ({ where, data }: any) => {
        const profile = profiles[where.userId];
        profile.pointsBalance += data.pointsBalance.increment;
        profile.pointRemainderSyp = data.pointRemainderSyp;
        return { pointsBalance: profile.pointsBalance };
      },
    },
    platformSettings: { findUniqueOrThrow: async () => ({ pointValueSyp: "3.5000" }) },
    pointsLedgerEntry: { create: async ({ data }: any) => void ledger.push(data) },
  };
  const prisma = { $transaction: async (work: any) => work(tx) };
  const config = { getOrThrow: () => QR_SECRET } as unknown as ConfigService;
  const service = new MerchantService(prisma as never, jwt, config);

  const qr = (sub: string) =>
    `yallacash://customer?token=${jwt.sign({ sub }, { secret: QR_SECRET, audience: "merchant-scan", expiresIn: 120 })}`;
  const submit = (change: { customer?: string; amountSyp?: number; merchant?: string; key?: string } = {}) =>
    service.registerInvoice(change.merchant ?? "m1", {
      customerQrPayload: qr(change.customer ?? "c1"),
      amountSyp: change.amountSyp ?? 6_000,
      idempotencyKey: change.key ?? "key-1",
    });
  const books = () => ({ rows: rows.length, ledger: ledger.length, points: [profiles.c1.pointsBalance, profiles.c2.pointsBalance] });
  return { submit, books, accounts, stores };
}

async function expectConflict(attempt: Promise<unknown>) {
  const error = await attempt.then(
    () => null,
    (e) => e,
  );
  expect(error).toBeInstanceOf(ConflictException);
  expect(error.getStatus()).toBe(409);
}

describe("reusing an invoice idempotency key", () => {
  it("returns the original for identical details, with a fresh QR, and records nothing more", async () => {
    const { submit, books } = setup();
    const original = await submit();
    const before = books();
    expect(before.rows).toBe(1);
    await expect(submit()).resolves.toEqual(original);
    await expect(submit()).resolves.toEqual(original);
    expect(books()).toEqual(before);
  });

  it.each([
    ["a different customer", { customer: "c2" }],
    ["a different amount", { amountSyp: 6_001 }],
    ["both different", { customer: "c2", amountSyp: 9_000 }],
    ["another store", { merchant: "m2" }],
    ["a user with no merchant account", { merchant: "nobody" }],
  ])("is refused with 409 for %s, and changes nothing", async (_name, change) => {
    const { submit, books } = setup();
    await submit();
    const before = books();
    await expectConflict(submit(change));
    expect(books()).toEqual(before);
  });

  it("still answers an identical repeat after the account and store are deactivated", async () => {
    const { submit, books, accounts, stores } = setup();
    const original = await submit();
    accounts[0].isActive = false;
    stores.s1.isActive = false;
    await expect(submit()).resolves.toEqual(original);
    await expectConflict(submit({ amountSyp: 7_000 }));
    expect(books().rows).toBe(1);
  });

  it("leaves a new key free to record the same sale again", async () => {
    const { submit, books } = setup();
    const first = await submit();
    const second = await submit({ key: "key-2" });
    expect(second.id).not.toBe(first.id);
    expect(books().rows).toBe(2);
  });
});
