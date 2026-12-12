import { PrismaService } from "../prisma/prisma.service";

/// Each customer's membership journey starts with their FIRST eligible
/// invoice (amount strictly above the threshold). The instant is stored once
/// in CustomerMembershipStart and is never updated or removed: it does not
/// move with the rolling window or with later rule changes. Customers without
/// an eligible invoice have no row.

/// The stored start, or (before it is stored) the customer's earliest eligible
/// invoice. Read-only.
export async function membershipStart(
  prisma: PrismaService,
  customerId: string,
  eligibleAmountAboveSyp: bigint,
): Promise<{ startedAt: Date | null; stored: boolean }> {
  const row = await prisma.customerMembershipStart.findUnique({ where: { customerId } });
  if (row) return { startedAt: row.startedAt, stored: true };
  const first = await prisma.loyaltyTransaction.findFirst({
    where: { customerId, amountSyp: { gt: eligibleAmountAboveSyp } },
    orderBy: { createdAt: "asc" },
    select: { createdAt: true },
  });
  return { startedAt: first?.createdAt ?? null, stored: false };
}

/// Stores one customer's start if it is due, and returns the stored instant.
export async function ensureMembershipStart(
  prisma: PrismaService,
  customerId: string,
  eligibleAmountAboveSyp: bigint,
): Promise<Date | null> {
  const found = await membershipStart(prisma, customerId, eligibleAmountAboveSyp);
  if (found.stored || !found.startedAt) return found.startedAt;
  await prisma.customerMembershipStart.createMany({
    data: [{ customerId, startedAt: found.startedAt, eligibleAmountAboveSyp }],
    skipDuplicates: true,
  });
  // Whoever wrote first wins.
  const row = await prisma.customerMembershipStart.findUnique({ where: { customerId } });
  return row?.startedAt ?? found.startedAt;
}

/// Stores the start of every customer who has an eligible invoice and none
/// yet: existing customers on the first run, new ones afterwards. Returns how
/// many were stored.
export async function establishMembershipStarts(
  prisma: PrismaService,
  eligibleAmountAboveSyp: bigint,
): Promise<number> {
  const firsts = await prisma.loyaltyTransaction.groupBy({
    by: ["customerId"],
    where: { amountSyp: { gt: eligibleAmountAboveSyp }, customer: { membershipStart: { is: null } } },
    _min: { createdAt: true },
  });
  if (firsts.length === 0) return 0;
  const { count } = await prisma.customerMembershipStart.createMany({
    data: firsts.map((f) => ({ customerId: f.customerId, startedAt: f._min.createdAt!, eligibleAmountAboveSyp })),
    skipDuplicates: true,
  });
  return count;
}
