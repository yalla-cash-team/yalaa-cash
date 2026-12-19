import {
  ConflictException,
  Injectable,
  NotFoundException,
} from "@nestjs/common";
import { AuthMethod, Prisma } from "@prisma/client";
import { FirebaseOAuthService } from "../auth/firebase-oauth.service";
import { toNumber } from "../common/presenters";
import { PrismaService } from "../prisma/prisma.service";

/** Name shown on purchase records that are kept after an account deletion. */
export const DELETED_CUSTOMER_NAME = "عميل محذوف";

export type FirebaseAuthRemoval =
  | "DELETED"
  | "NOT_APPLICABLE"
  | "FAILED"
  | "NOT_CONFIGURED";

export interface CustomerDeletionResult {
  customerId: string;
  /** ERASED: nothing had to be kept. ANONYMISED: purchase records kept. */
  mode: "ERASED" | "ANONYMISED";
  pointsBalanceAtDeletion: number;
  firebaseAuth: FirebaseAuthRemoval;
}

/**
 * Account deletion (Google Play "account and associated data deletion").
 *
 * A customer asks in the app; an administrator carries it out after pending
 * requests are finished and, when points remain, after confirming the
 * customer was told they can no longer be used. Nothing is forfeited
 * silently: the balance is recorded on the deletion record.
 *
 * Personal data and sign-in are always removed. When purchase, redemption or
 * points records exist (merchant settlement and accounting), the account is
 * anonymised instead of erased so those records keep their totals.
 */
@Injectable()
export class AccountDeletionService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly firebase: FirebaseOAuthService,
  ) {}

  async status(customerId: string) {
    const open = await this.openRequest(this.prisma, customerId);
    return {
      status: open ? ("REQUESTED" as const) : ("NONE" as const),
      requestedAt: open?.requestedAt.toISOString() ?? null,
    };
  }

  /** Idempotent: asking again returns the request already open. */
  async request(customerId: string) {
    const created = await this.prisma.$transaction(
      async (tx) => {
        const open = await this.openRequest(tx, customerId);
        if (open) return open;
        return tx.accountDeletionRequest.create({
          data: { userId: customerId, source: "IN_APP" },
        });
      },
      { isolationLevel: Prisma.TransactionIsolationLevel.Serializable },
    );
    return { status: "REQUESTED" as const, requestedAt: created.requestedAt.toISOString() };
  }

  /** Open requests for the Admin queue, oldest first. */
  async listOpen() {
    const requests = await this.prisma.accountDeletionRequest.findMany({
      where: { status: "REQUESTED", user: { deletedAt: null } },
      orderBy: { requestedAt: "asc" },
      include: { user: { include: { customer: true } } },
    });
    const items = [];
    for (const request of requests) {
      const user = request.user;
      if (!user?.customer) continue;
      const pending = await this.pendingCounts(this.prisma, user.id);
      items.push({
        id: request.id,
        customerId: user.id,
        name: user.customer.name,
        phone: user.phone,
        email: user.email,
        pointsBalance: toNumber(user.customer.pointsBalance),
        pendingCashRequests: pending.cash,
        pendingProductRedemptions: pending.product,
        requestedAt: request.requestedAt.toISOString(),
      });
    }
    return { items };
  }

  async deleteCustomer(
    adminUserId: string,
    customerId: string,
    confirmBalance: boolean,
  ): Promise<CustomerDeletionResult> {
    const outcome = await this.prisma.$transaction(
      async (tx) => {
        const profile = await tx.customerProfile.findUnique({
          where: { userId: customerId },
          include: { user: true },
        });
        if (!profile || profile.user.deletedAt) {
          throw new NotFoundException("Customer was not found.");
        }

        const pending = await this.pendingCounts(tx, customerId);
        if (pending.cash > 0 || pending.product > 0) {
          throw new ConflictException(
            `Finish the pending requests first (cash: ${pending.cash}, digital products: ${pending.product}).`,
          );
        }
        const balance = toNumber(profile.pointsBalance);
        if (balance > 0 && !confirmBalance) {
          throw new ConflictException(
            `The customer still has ${balance} points. Confirm that the customer was told they can no longer be used.`,
          );
        }

        const user = profile.user;
        const firebaseUid =
          user.oauthSubject &&
          (user.oauthProvider === AuthMethod.GOOGLE ||
            user.oauthProvider === AuthMethod.FACEBOOK)
            ? user.oauthSubject
            : null;

        // Personal data that is never kept.
        await tx.refreshToken.deleteMany({ where: { userId: customerId } });
        await tx.deviceToken.deleteMany({ where: { userId: customerId } });
        await tx.customerNotification.deleteMany({ where: { userId: customerId } });
        await tx.otpChallenge.deleteMany({
          where: user.phone
            ? { OR: [{ userId: customerId }, { phone: user.phone }] }
            : { userId: customerId },
        });
        await tx.assistantQueryLog.deleteMany({ where: { customerId } });
        await tx.customerLoyaltyStatus.deleteMany({ where: { customerId } });
        await tx.customerMembershipStart.deleteMany({ where: { customerId } });
        await tx.loyaltyLevelHistory.deleteMany({ where: { customerId } });
        // Internal admin notes may describe the person: always removed.
        await tx.customerNote.deleteMany({ where: { customerId } });
        // App usage events describe the person's behaviour: always removed.
        await tx.appEvent.deleteMany({ where: { userId: customerId } });
        // A campaign sent to this customer alone names them in its label:
        // the campaign and its statistics stay, the name goes.
        await tx.notificationBroadcast.updateMany({
          where: { audience: { path: ["customerId"], equals: customerId } },
          data: { audienceLabel: `عميل واحد: ${DELETED_CUSTOMER_NAME}` },
        });

        const kept = await this.hasRecordsToKeep(tx, customerId);
        const mode: CustomerDeletionResult["mode"] = kept ? "ANONYMISED" : "ERASED";
        const now = new Date();

        if (kept) {
          await tx.productRedemption.updateMany({
            where: { customerId },
            data: { phoneNumber: null },
          });
          await tx.customerProfile.update({
            where: { userId: customerId },
            data: {
              name: DELETED_CUSTOMER_NAME,
              governorate: "",
              governorateId: null,
              cityId: null,
              contactPhone: null,
            },
          });
          await tx.user.update({
            where: { id: customerId },
            data: {
              email: null,
              phone: null,
              passwordHash: null,
              authMethod: null,
              oauthProvider: null,
              oauthSubject: null,
              isActive: false,
              deletedAt: now,
            },
          });
        }

        const record = {
          status: "COMPLETED" as const,
          completedAt: now,
          completedByUserId: adminUserId,
          pointsBalanceAtDeletion: BigInt(balance),
          mode,
        };
        const open = await this.openRequest(tx, customerId);
        if (open) {
          await tx.accountDeletionRequest.update({ where: { id: open.id }, data: record });
        } else {
          await tx.accountDeletionRequest.create({
            data: { ...record, userId: customerId, source: "ADMIN" },
          });
        }

        // Full erasure last: the deletion record's userId becomes null.
        if (!kept) await tx.user.delete({ where: { id: customerId } });

        return { mode, balance, firebaseUid };
      },
      { isolationLevel: Prisma.TransactionIsolationLevel.Serializable },
    );

    const firebaseAuth: FirebaseAuthRemoval = outcome.firebaseUid
      ? await this.firebase.deleteAuthUser(outcome.firebaseUid)
      : "NOT_APPLICABLE";

    return {
      customerId,
      mode: outcome.mode,
      pointsBalanceAtDeletion: outcome.balance,
      firebaseAuth,
    };
  }

  private openRequest(db: Prisma.TransactionClient, customerId: string) {
    return db.accountDeletionRequest.findFirst({
      where: { userId: customerId, status: "REQUESTED" },
      orderBy: { requestedAt: "asc" },
    });
  }

  private async pendingCounts(db: Prisma.TransactionClient, customerId: string) {
    const [cash, product] = await Promise.all([
      db.cashRedemptionRequest.count({ where: { customerId, status: "PENDING" } }),
      db.productRedemption.count({ where: { customerId, status: "PENDING" } }),
    ]);
    return { cash, product };
  }

  /** Purchase, redemption and points records are kept for settlement. */
  private async hasRecordsToKeep(db: Prisma.TransactionClient, customerId: string) {
    const [transactions, cash, products, ledger] = await Promise.all([
      db.loyaltyTransaction.count({ where: { customerId } }),
      db.cashRedemptionRequest.count({ where: { customerId } }),
      db.productRedemption.count({ where: { customerId } }),
      db.pointsLedgerEntry.count({ where: { customerId } }),
    ]);
    return transactions + cash + products + ledger > 0;
  }
}
