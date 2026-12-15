import { SetMetadata } from "@nestjs/common";
import type { PrismaService } from "../prisma/prisma.service";

export const AUDITED_KEY = "adminAudited";

/**
 * Describes how an admin change is audited. [snapshot] loads the entity's
 * state; the interceptor calls it before the handler (before) and again
 * after it succeeds (after), so the log shows the real change. Snapshots
 * should hold business fields only, never personal contact details.
 */
export interface AuditSpec {
  action: string;
  entityType: string;
  /// Route parameter holding the entity id (default: the first one).
  idParam?: string;
  snapshot?: (prisma: PrismaService, id: string | null, body: any) => Promise<unknown>;
}

export const Audited = (spec: AuditSpec) => SetMetadata(AUDITED_KEY, spec);

/** Common snapshots for the sensitive admin actions. */
export const AuditSnapshots = {
  customerPoints: (prisma: PrismaService, id: string | null) =>
    id
      ? prisma.customerProfile.findUnique({
          where: { userId: id },
          select: { pointsBalance: true, pointRemainderSyp: true },
        })
      : Promise.resolve(null),
  customerAccount: (prisma: PrismaService, id: string | null) =>
    id
      ? prisma.user.findUnique({
          where: { id },
          select: {
            isActive: true,
            deletedAt: true,
            authMethod: true,
            customer: { select: { pointsBalance: true } },
          },
        })
      : Promise.resolve(null),
  cashRequest: (prisma: PrismaService, id: string | null) =>
    id
      ? prisma.cashRedemptionRequest.findUnique({
          where: { id },
          select: { status: true, pointsRequested: true, cashValueSyp: true, customerId: true, settledAt: true },
        })
      : Promise.resolve(null),
  productRedemption: (prisma: PrismaService, id: string | null) =>
    id
      ? prisma.productRedemption.findUnique({
          where: { id },
          select: { status: true, pointsCostSnapshot: true, productId: true, customerId: true, fulfilledAt: true },
        })
      : Promise.resolve(null),
  store: (prisma: PrismaService, id: string | null) =>
    id
      ? prisma.store.findUnique({
          where: { id },
          select: { name: true, commissionRate: true, isActive: true, governorateId: true, cityId: true },
        })
      : Promise.resolve(null),
  platformSettings: (prisma: PrismaService) =>
    prisma.platformSettings.findUnique({ where: { id: 1 } }),
  storeSettlementState: async (prisma: PrismaService, id: string | null) => {
    const storeId = id;
    if (!storeId) return null;
    const last = await prisma.merchantSettlement.findFirst({
      where: { storeId },
      orderBy: { createdAt: "desc" },
      select: {
        id: true, kind: true, status: true, settledAt: true, periodStart: true,
        periodEnd: true, transactionCount: true, totalSalesSyp: true, commissionDueSyp: true,
      },
    });
    return { lastSettlement: last };
  },
  staff: (prisma: PrismaService, id: string | null) =>
    id
      ? prisma.user.findUnique({
          where: { id },
          select: {
            isActive: true,
            adminProfile: { select: { displayName: true, staffRole: true, extraPermissions: true } },
          },
        })
      : Promise.resolve(null),
};
