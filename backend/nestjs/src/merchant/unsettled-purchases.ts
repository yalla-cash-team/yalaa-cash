import { Prisma, SettlementKind, SettlementStatus } from "@prisma/client";
import type { PrismaService } from "../prisma/prisma.service";

/**
 * The purchases of a store that no completed settlement covers yet: after
 * the last SETTLED cycle settlement, outside every SETTLED monthly period.
 * This is exactly what the next Admin cycle settlement covers
 * (AdminService.settleStore: latestSettlement + monthlyExclusions), so the
 * Merchant summary, the linked-account view and the settlement agree.
 * Requests and open settlements change nothing; nothing is ever deleted.
 */
export async function unsettledPurchaseFilter(
  prisma: Pick<PrismaService, "merchantSettlement">,
  storeId: string,
): Promise<{
  since: Date | null;
  createdAt: Prisma.DateTimeFilter | undefined;
  exclusions: Prisma.LoyaltyTransactionWhereInput[] | undefined;
}> {
  const [lastCycle, monthly] = await Promise.all([
    prisma.merchantSettlement.findFirst({
      where: { storeId, kind: SettlementKind.CYCLE, status: SettlementStatus.SETTLED },
      orderBy: { settledAt: "desc" },
      select: { settledAt: true },
    }),
    prisma.merchantSettlement.findMany({
      where: { storeId, kind: SettlementKind.MONTHLY, status: SettlementStatus.SETTLED },
      select: { periodStart: true, periodEnd: true },
    }),
  ]);
  const since = lastCycle?.settledAt ?? null;
  return {
    since,
    createdAt: since ? { gte: since } : undefined,
    exclusions: monthly.length
      ? monthly.map((m) => ({ NOT: { createdAt: { gte: m.periodStart, lt: m.periodEnd } } }))
      : undefined,
  };
}
