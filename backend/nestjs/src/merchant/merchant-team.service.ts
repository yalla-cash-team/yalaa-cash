import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from "@nestjs/common";
import {
  MerchantRole,
  MerchantSettlementRequestStatus,
  Prisma,
  SettlementKind,
  SettlementStatus,
  UserRole,
} from "@prisma/client";
import { randomInt } from "node:crypto";
import { PasswordService } from "../auth/password.service";
import { buildXlsx } from "../common/xlsx";
import { presentMerchantAccount, toNumber } from "../common/presenters";
import { PrismaService } from "../prisma/prisma.service";

const ACCOUNT_INCLUDE = {
  user: { select: { email: true } },
  store: { select: { name: true } },
  _count: { select: { devices: true } },
} as const;

const ROLE_LABELS: Record<MerchantRole, string> = {
  OWNER: "مالك",
  CASHIER: "كاشير",
  EMPLOYEE: "موظف",
};

export interface Period {
  from: Date;
  to: Date;
}

function previousPeriod({ from, to }: Period): Period {
  const span = to.getTime() - from.getTime();
  return { from: new Date(from.getTime() - span), to: from };
}

/** Start of the Damascus month containing [now] (Syria is UTC+3, no DST since 2022). */
export function damascusMonthStart(now: Date): Date {
  const local = new Date(now.getTime() + 3 * 3_600_000);
  return new Date(Date.UTC(local.getUTCFullYear(), local.getUTCMonth(), 1) - 3 * 3_600_000);
}

function damascusDateTime(date: Date): string {
  return new Intl.DateTimeFormat("en-CA", {
    timeZone: "Asia/Damascus",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    hour12: false,
  })
    .format(date)
    .replace(",", "");
}

/**
 * Multi-account stores: owners manage their cashiers and employees, see
 * per-account sales, ask for settlement and export statements. Every figure
 * comes from stored purchases (their recorded merchantAccountId, set from
 * the server session when the sale was registered). Store totals are the
 * sum over accounts, each purchase counted once.
 */
@Injectable()
export class MerchantTeamService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly passwords: PasswordService,
  ) {}

  // ---- who is asking ----

  async account(userId: string) {
    const account = await this.prisma.merchantAccount.findFirst({
      where: { userId, isActive: true },
      include: ACCOUNT_INCLUDE,
    });
    if (!account) throw new ForbiddenException("Merchant account is not active.");
    return account;
  }

  async owner(userId: string) {
    const account = await this.account(userId);
    if (account.role !== MerchantRole.OWNER) {
      throw new ForbiddenException("Only the store owner can do this.");
    }
    return account;
  }

  // ---- team ----

  async team(ownerUserId: string) {
    const owner = await this.owner(ownerUserId);
    const accounts = await this.prisma.merchantAccount.findMany({
      where: { storeId: owner.storeId },
      include: ACCOUNT_INCLUDE,
      orderBy: [{ role: "asc" }, { createdAt: "asc" }],
    });
    return { items: accounts.map(presentMerchantAccount) };
  }

  /** Owners add cashiers and employees (never another owner). */
  async addMember(
    ownerUserId: string,
    input: { displayLabel: string; email: string; password?: string; role: MerchantRole },
  ) {
    const owner = await this.owner(ownerUserId);
    if (input.role === MerchantRole.OWNER) {
      throw new ForbiddenException("Owner accounts are created by the platform.");
    }
    return this.createAccount(owner.storeId, input, ownerUserId);
  }

  /** Shared by owners and admins. */
  async createAccount(
    storeId: string,
    input: { displayLabel: string; email: string; password?: string; role: MerchantRole },
    createdByUserId: string,
  ) {
    const password = input.password ?? randomInt(10_000_000, 99_999_999).toString();
    const passwordHash = await this.passwords.hash(password);
    try {
      const account = await this.prisma.merchantAccount.create({
        data: {
          displayLabel: input.displayLabel.trim(),
          role: input.role,
          createdByUserId,
          store: { connect: { id: storeId } },
          user: {
            create: { role: UserRole.MERCHANT, email: input.email.trim().toLowerCase(), passwordHash },
          },
        },
        include: ACCOUNT_INCLUDE,
      });
      return { account: presentMerchantAccount(account), temporaryPassword: password };
    } catch (error) {
      if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === "P2002") {
        throw new ConflictException("This email is already used by another account.");
      }
      throw error;
    }
  }

  async updateMember(
    ownerUserId: string,
    accountId: string,
    input: { displayLabel?: string; isActive?: boolean; role?: MerchantRole },
  ) {
    const owner = await this.owner(ownerUserId);
    const target = await this.prisma.merchantAccount.findFirst({
      where: { id: accountId, storeId: owner.storeId },
    });
    if (!target) throw new NotFoundException("Team member was not found.");
    if (target.role === MerchantRole.OWNER || input.role === MerchantRole.OWNER) {
      throw new ForbiddenException("Owner accounts are managed by the platform.");
    }
    return this.applyUpdate(target.id, input);
  }

  /**
   * Admin update of any merchant account. Lockout protection: a store
   * always keeps at least one active owner.
   */
  async adminUpdate(accountId: string, input: { displayLabel?: string; isActive?: boolean; role?: MerchantRole }) {
    const target = await this.prisma.merchantAccount.findUnique({ where: { id: accountId } });
    if (!target) throw new NotFoundException("Merchant account was not found.");
    const losesOwner =
      target.role === MerchantRole.OWNER &&
      target.isActive &&
      ((input.role !== undefined && input.role !== MerchantRole.OWNER) || input.isActive === false);
    if (losesOwner) {
      const owners = await this.prisma.merchantAccount.count({
        where: { storeId: target.storeId, role: MerchantRole.OWNER, isActive: true },
      });
      if (owners <= 1) throw new ConflictException("A store must keep at least one active owner.");
    }
    return this.applyUpdate(target.id, input);
  }

  private async applyUpdate(id: string, input: { displayLabel?: string; isActive?: boolean; role?: MerchantRole }) {
    const label = input.displayLabel?.trim();
    const account = await this.prisma.$transaction(async (tx) => {
      const updated = await tx.merchantAccount.update({
        where: { id },
        data: {
          ...(label ? { displayLabel: label } : {}),
          ...(input.isActive !== undefined ? { isActive: input.isActive } : {}),
          ...(input.role !== undefined ? { role: input.role } : {}),
        },
        include: ACCOUNT_INCLUDE,
      });
      if (input.isActive === false) {
        // Signed out everywhere; the account can no longer register sales.
        await tx.refreshToken.updateMany({
          where: { userId: updated.userId, revokedAt: null },
          data: { revokedAt: new Date() },
        });
      }
      return updated;
    });
    return presentMerchantAccount(account);
  }

  async resetMemberPassword(ownerUserId: string, accountId: string) {
    const owner = await this.owner(ownerUserId);
    const target = await this.prisma.merchantAccount.findFirst({
      where: { id: accountId, storeId: owner.storeId },
    });
    if (!target) throw new NotFoundException("Team member was not found.");
    if (target.role === MerchantRole.OWNER) {
      throw new ForbiddenException("Owner passwords are reset by the platform.");
    }
    return this.resetPassword(target.id);
  }

  async resetPassword(accountId: string) {
    const target = await this.prisma.merchantAccount.findUnique({ where: { id: accountId } });
    if (!target) throw new NotFoundException("Merchant account was not found.");
    const password = randomInt(10_000_000, 99_999_999).toString();
    const passwordHash = await this.passwords.hash(password);
    await this.prisma.$transaction([
      this.prisma.user.update({ where: { id: target.userId }, data: { passwordHash } }),
      this.prisma.refreshToken.updateMany({
        where: { userId: target.userId, revokedAt: null },
        data: { revokedAt: new Date() },
      }),
    ]);
    return { temporaryPassword: password };
  }

  // ---- owner dashboard ----

  /**
   * Sales per account for [period] and the previous period of the same
   * length. Accounts appear even without sales; totals equal the store
   * totals because every purchase belongs to exactly one account.
   */
  async report(ownerUserId: string, period: Period) {
    const owner = await this.owner(ownerUserId);
    const accounts = await this.prisma.merchantAccount.findMany({
      where: { storeId: owner.storeId },
      select: { id: true, displayLabel: true, role: true, isActive: true },
      orderBy: [{ role: "asc" }, { createdAt: "asc" }],
    });
    const group = (p: Period) =>
      this.prisma.loyaltyTransaction.groupBy({
        by: ["merchantAccountId"],
        where: { storeId: owner.storeId, createdAt: { gte: p.from, lt: p.to } },
        _count: { _all: true },
        _sum: { amountSyp: true, commissionAmountSyp: true },
      });
    const previous = previousPeriod(period);
    const [current, before] = await Promise.all([group(period), group(previous)]);
    const pick = (rows: typeof current, id: string) => {
      const row = rows.find((r) => r.merchantAccountId === id);
      return {
        transactionCount: row?._count._all ?? 0,
        salesSyp: toNumber(row?._sum.amountSyp ?? 0n),
        commissionSyp: toNumber(row?._sum.commissionAmountSyp ?? 0n),
      };
    };
    const items = accounts.map((a) => ({
      accountId: a.id,
      displayLabel: a.displayLabel,
      role: a.role.toLowerCase(),
      roleLabel: ROLE_LABELS[a.role],
      isActive: a.isActive,
      current: pick(current, a.id),
      previous: pick(before, a.id),
    }));
    const sum = (key: "current" | "previous") =>
      items.reduce(
        (acc, i) => ({
          transactionCount: acc.transactionCount + i[key].transactionCount,
          salesSyp: acc.salesSyp + i[key].salesSyp,
          commissionSyp: acc.commissionSyp + i[key].commissionSyp,
        }),
        { transactionCount: 0, salesSyp: 0, commissionSyp: 0 },
      );
    return {
      storeId: owner.storeId,
      from: period.from.toISOString(),
      to: period.to.toISOString(),
      previousFrom: previous.from.toISOString(),
      previousTo: previous.to.toISOString(),
      items,
      totals: { current: sum("current"), previous: sum("previous") },
    };
  }

  // ---- settlements ----

  /** Same rules as the admin cycle settlement (AdminService.settleStore). */
  private async cycleStart(storeId: string): Promise<Date | null> {
    return (await this.latestCycleSettlement(storeId))?.settledAt ?? null;
  }

  async latestCycleSettlement(storeId: string) {
    return this.prisma.merchantSettlement.findFirst({
      where: { storeId, kind: SettlementKind.CYCLE, status: SettlementStatus.SETTLED },
      orderBy: { settledAt: "desc" },
      select: { id: true, settledAt: true },
    });
  }

  /**
   * What the next admin cycle settlement would cover now: purchases since
   * the last cycle settlement, minus months a monthly settlement covered.
   */
  private async outstanding(storeId: string) {
    const { since, where } = await this.unsettledWhere(storeId);
    const agg = await this.prisma.loyaltyTransaction.aggregate({
      where,
      _count: { id: true },
      _sum: { amountSyp: true, commissionAmountSyp: true },
    });
    return {
      since: since?.toISOString() ?? null,
      transactionCount: agg._count.id,
      salesSyp: agg._sum.amountSyp ?? 0n,
      commissionSyp: agg._sum.commissionAmountSyp ?? 0n,
    };
  }

  /**
   * The store's purchases no completed settlement covers yet: after the last
   * settled cycle, outside settled monthly periods. Requests and open
   * settlements change nothing; nothing is ever deleted.
   */
  private async unsettledWhere(storeId: string): Promise<{ since: Date | null; where: Prisma.LoyaltyTransactionWhereInput }> {
    const since = await this.cycleStart(storeId);
    const monthly = await this.prisma.merchantSettlement.findMany({
      where: { storeId, kind: SettlementKind.MONTHLY, status: SettlementStatus.SETTLED },
      select: { periodStart: true, periodEnd: true },
    });
    return {
      since,
      where: {
        storeId,
        ...(since ? { createdAt: { gte: since } } : {}),
        ...(monthly.length
          ? { AND: monthly.map((m) => ({ NOT: { createdAt: { gte: m.periodStart, lt: m.periodEnd } } })) }
          : {}),
      },
    };
  }

  /**
   * One store account's sales this (Damascus) month that are not covered by
   * a completed settlement yet, newest first, with their totals. Owner only,
   * and only for accounts of the owner's own store.
   */
  async accountOpenTransactions(ownerUserId: string, accountId: string, now = new Date()) {
    const owner = await this.owner(ownerUserId);
    const account = await this.prisma.merchantAccount.findFirst({
      where: { id: accountId, storeId: owner.storeId },
      select: { id: true, displayLabel: true, role: true, isActive: true },
    });
    if (!account) throw new NotFoundException("Account was not found.");
    const monthStart = damascusMonthStart(now);
    const { where: unsettled } = await this.unsettledWhere(owner.storeId);
    const where: Prisma.LoyaltyTransactionWhereInput = {
      AND: [unsettled, { merchantAccountId: account.id, createdAt: { gte: monthStart } }],
    };
    const [rows, agg] = await Promise.all([
      this.prisma.loyaltyTransaction.findMany({
        where,
        orderBy: { createdAt: "desc" },
        take: 500,
        select: { id: true, createdAt: true, amountSyp: true, commissionAmountSyp: true },
      }),
      this.prisma.loyaltyTransaction.aggregate({
        where,
        _count: { id: true },
        _sum: { amountSyp: true, commissionAmountSyp: true },
      }),
    ]);
    return {
      account: {
        id: account.id,
        displayLabel: account.displayLabel,
        role: account.role.toLowerCase(),
        roleLabel: ROLE_LABELS[account.role],
        isActive: account.isActive,
      },
      from: monthStart.toISOString(),
      totals: {
        transactionCount: agg._count.id,
        salesSyp: toNumber(agg._sum.amountSyp ?? 0n),
        commissionSyp: toNumber(agg._sum.commissionAmountSyp ?? 0n),
      },
      items: rows.map((t) => ({
        id: t.id,
        createdAt: t.createdAt.toISOString(),
        amountSyp: toNumber(t.amountSyp),
        commissionSyp: toNumber(t.commissionAmountSyp),
      })),
    };
  }

  async settlements(ownerUserId: string) {
    const owner = await this.owner(ownerUserId);
    const [rows, outstanding, pending] = await Promise.all([
      this.prisma.merchantSettlement.findMany({
        where: { storeId: owner.storeId },
        orderBy: { createdAt: "desc" },
        take: 60,
      }),
      this.outstanding(owner.storeId),
      this.prisma.merchantSettlementRequest.findFirst({
        where: { storeId: owner.storeId, status: MerchantSettlementRequestStatus.PENDING },
        select: { id: true, createdAt: true },
      }),
    ]);
    return {
      outstanding: {
        since: outstanding.since,
        transactionCount: outstanding.transactionCount,
        salesSyp: toNumber(outstanding.salesSyp),
        commissionSyp: toNumber(outstanding.commissionSyp),
      },
      pendingRequest: pending ? { id: pending.id, createdAt: pending.createdAt.toISOString() } : null,
      items: rows.map((s) => ({
        id: s.id,
        kind: s.kind.toLowerCase(),
        status: s.status.toLowerCase(),
        periodStart: s.periodStart.toISOString(),
        periodEnd: s.periodEnd.toISOString(),
        transactionCount: s.transactionCount,
        totalSalesSyp: toNumber(s.totalSalesSyp),
        commissionDueSyp: toNumber(s.commissionDueSyp),
        settledAt: s.settledAt?.toISOString() ?? null,
      })),
    };
  }

  /** XLSX statement of one settlement: its stored totals and purchases. */
  async settlementStatement(ownerUserId: string, settlementId: string) {
    const owner = await this.owner(ownerUserId);
    const settlement = await this.prisma.merchantSettlement.findFirst({
      where: { id: settlementId, storeId: owner.storeId },
      include: { store: { select: { name: true } } },
    });
    if (!settlement) throw new NotFoundException("Settlement was not found.");
    const purchases = await this.prisma.loyaltyTransaction.findMany({
      where: {
        storeId: owner.storeId,
        createdAt: { gte: settlement.periodStart, lt: settlement.periodEnd },
      },
      orderBy: { createdAt: "asc" },
      include: { merchantAccount: { select: { displayLabel: true } } },
    });
    const buffer = buildXlsx([
      {
        name: "الملخص",
        rows: [
          ["البند", "القيمة"],
          ["المتجر", settlement.store.name],
          ["من", damascusDateTime(settlement.periodStart)],
          ["إلى", damascusDateTime(settlement.periodEnd)],
          ["الحالة", settlement.status === SettlementStatus.SETTLED ? "مسددة" : "مفتوحة"],
          ["عدد العمليات", settlement.transactionCount],
          ["إجمالي المبيعات (ل.س)", toNumber(settlement.totalSalesSyp)],
          ["العمولة المستحقة (ل.س)", toNumber(settlement.commissionDueSyp)],
          ["تاريخ التسوية", settlement.settledAt ? damascusDateTime(settlement.settledAt) : ""],
        ],
        rightToLeft: true,
      },
      {
        name: "العمليات",
        rows: [
          ["التاريخ", "الحساب", "المبلغ (ل.س)", "نسبة العمولة %", "العمولة (ل.س)"],
          ...purchases.map((t) => [
          damascusDateTime(t.createdAt),
          t.merchantAccount.displayLabel,
          toNumber(t.amountSyp),
          Number(t.commissionRateSnapshot),
          toNumber(t.commissionAmountSyp),
          ]),
        ],
        rightToLeft: true,
      },
    ]);
    return { buffer, filename: `statement-${settlement.periodEnd.toISOString().slice(0, 10)}.xlsx` };
  }

  /** XLSX of purchases in a period: the whole store for owners, own sales otherwise. */
  async exportTransactions(userId: string, period: Period) {
    const account = await this.account(userId);
    const purchases = await this.prisma.loyaltyTransaction.findMany({
      where: {
        storeId: account.storeId,
        ...(account.role === MerchantRole.OWNER ? {} : { merchantAccountId: account.id }),
        createdAt: { gte: period.from, lt: period.to },
      },
      orderBy: { createdAt: "asc" },
      take: 50_000,
      include: { merchantAccount: { select: { displayLabel: true } } },
    });
    const buffer = buildXlsx([
      {
        name: "العمليات",
        rows: [
          ["التاريخ", "الحساب", "المبلغ (ل.س)", "العمولة (ل.س)"],
          ...purchases.map((t) => [
          damascusDateTime(t.createdAt),
          t.merchantAccount.displayLabel,
          toNumber(t.amountSyp),
          toNumber(t.commissionAmountSyp),
          ]),
        ],
        rightToLeft: true,
      },
    ]);
    return { buffer, filename: `transactions-${period.from.toISOString().slice(0, 10)}.xlsx` };
  }

  // ---- settlement requests ----

  /** One open request per store; asking again returns the open one. */
  async requestSettlement(ownerUserId: string, note?: string) {
    const owner = await this.owner(ownerUserId);
    return this.prisma.$transaction(
      async (tx) => {
        const open = await tx.merchantSettlementRequest.findFirst({
          where: { storeId: owner.storeId, status: MerchantSettlementRequestStatus.PENDING },
        });
        if (open) return this.presentRequest(open);
        const outstanding = await this.outstanding(owner.storeId);
        if (outstanding.transactionCount === 0) {
          throw new BadRequestException("There is nothing to settle yet.");
        }
        const created = await tx.merchantSettlementRequest.create({
          data: {
            storeId: owner.storeId,
            requestedByAccountId: owner.id,
            note: note?.trim() || null,
            outstandingCountAtRequest: outstanding.transactionCount,
            outstandingSalesSypAtRequest: outstanding.salesSyp,
            outstandingCommissionSypAtRequest: outstanding.commissionSyp,
          },
        });
        return this.presentRequest(created);
      },
      { isolationLevel: Prisma.TransactionIsolationLevel.Serializable },
    );
  }

  async myRequests(ownerUserId: string) {
    const owner = await this.owner(ownerUserId);
    const rows = await this.prisma.merchantSettlementRequest.findMany({
      where: { storeId: owner.storeId },
      orderBy: { createdAt: "desc" },
      take: 50,
    });
    return { items: rows.map((r) => this.presentRequest(r)) };
  }

  async adminRequests(status?: MerchantSettlementRequestStatus) {
    const rows = await this.prisma.merchantSettlementRequest.findMany({
      where: status ? { status } : {},
      orderBy: { createdAt: "desc" },
      take: 200,
      include: { store: { select: { name: true } }, requestedBy: { select: { displayLabel: true } } },
    });
    return {
      items: rows.map((r) => ({
        ...this.presentRequest(r),
        storeName: r.store.name,
        requestedByLabel: r.requestedBy?.displayLabel ?? null,
      })),
    };
  }

  /**
   * Admin answer to a request. Resolving does NOT settle or pay anything:
   * settlement stays the separate admin action. The store's owners are told.
   */
  async answerRequest(
    adminUserId: string,
    requestId: string,
    input: { status: "RESOLVED" | "DECLINED"; adminNote?: string; settlementId?: string },
  ) {
    const updated = await this.prisma.merchantSettlementRequest.updateMany({
      where: { id: requestId, status: MerchantSettlementRequestStatus.PENDING },
      data: {
        status: input.status,
        adminNote: input.adminNote?.trim() || null,
        handledByUserId: adminUserId,
        handledAt: new Date(),
        settlementId: input.settlementId ?? null,
      },
    });
    const request = await this.prisma.merchantSettlementRequest.findUnique({ where: { id: requestId } });
    if (!request) throw new NotFoundException("Settlement request was not found.");
    if (updated.count === 0) throw new ConflictException("This request was already answered.");
    await this.notifyOwners(request.storeId, {
      kind: input.status === "RESOLVED" ? "settlement_request_resolved" : "settlement_request_declined",
      title: input.status === "RESOLVED" ? "تمت معالجة طلب التسوية" : "تم رفض طلب التسوية",
      body: input.adminNote?.trim() || (input.status === "RESOLVED" ? "راجع سجل التسويات." : "تواصل مع الإدارة للتفاصيل."),
      data: { requestId },
    });
    return this.presentRequest(request);
  }

  /** After an admin settles a store: answer its open request and notify. */
  async onStoreSettled(adminUserId: string, storeId: string, settlement: { id: string; commissionDueSyp: number }) {
    const open = await this.prisma.merchantSettlementRequest.findFirst({
      where: { storeId, status: MerchantSettlementRequestStatus.PENDING },
      select: { id: true },
    });
    if (open) {
      await this.prisma.merchantSettlementRequest.updateMany({
        where: { id: open.id, status: MerchantSettlementRequestStatus.PENDING },
        data: {
          status: MerchantSettlementRequestStatus.RESOLVED,
          handledByUserId: adminUserId,
          handledAt: new Date(),
          settlementId: settlement.id,
        },
      });
    }
    await this.notifyOwners(storeId, {
      kind: "store_settled",
      title: "تمت تسوية حساب المتجر",
      body: `العمولة المسددة: ${settlement.commissionDueSyp.toLocaleString("en-US")} ل.س`,
      data: { settlementId: settlement.id },
    });
  }

  private presentRequest(r: {
    id: string;
    storeId: string;
    status: MerchantSettlementRequestStatus;
    note: string | null;
    adminNote: string | null;
    outstandingCountAtRequest: number;
    outstandingSalesSypAtRequest: bigint;
    outstandingCommissionSypAtRequest: bigint;
    settlementId: string | null;
    handledAt: Date | null;
    createdAt: Date;
  }) {
    return {
      id: r.id,
      storeId: r.storeId,
      status: r.status.toLowerCase(),
      note: r.note,
      adminNote: r.adminNote,
      outstandingCountAtRequest: r.outstandingCountAtRequest,
      outstandingSalesSypAtRequest: toNumber(r.outstandingSalesSypAtRequest),
      outstandingCommissionSypAtRequest: toNumber(r.outstandingCommissionSypAtRequest),
      settlementId: r.settlementId,
      handledAt: r.handledAt?.toISOString() ?? null,
      createdAt: r.createdAt.toISOString(),
    };
  }

  // ---- merchant inbox ----

  private async notifyOwners(
    storeId: string,
    message: { kind: string; title: string; body: string; data?: Record<string, string> },
  ) {
    const owners = await this.prisma.merchantAccount.findMany({
      where: { storeId, role: MerchantRole.OWNER, isActive: true },
      select: { id: true },
    });
    if (!owners.length) return;
    await this.prisma.merchantNotification.createMany({
      data: owners.map((o) => ({
        merchantAccountId: o.id,
        kind: message.kind,
        title: message.title,
        body: message.body,
        data: message.data ?? Prisma.DbNull,
      })),
    });
  }

  async notifications(userId: string) {
    const account = await this.account(userId);
    const [items, unreadCount] = await Promise.all([
      this.prisma.merchantNotification.findMany({
        where: { merchantAccountId: account.id },
        orderBy: { createdAt: "desc" },
        take: 50,
      }),
      this.prisma.merchantNotification.count({ where: { merchantAccountId: account.id, readAt: null } }),
    ]);
    return {
      unreadCount,
      items: items.map((n) => ({
        id: n.id,
        kind: n.kind,
        title: n.title,
        body: n.body,
        data: n.data,
        readAt: n.readAt?.toISOString() ?? null,
        createdAt: n.createdAt.toISOString(),
      })),
    };
  }

  async markNotificationRead(userId: string, id: string) {
    const account = await this.account(userId);
    const result = await this.prisma.merchantNotification.updateMany({
      where: { id, merchantAccountId: account.id, readAt: null },
      data: { readAt: new Date() },
    });
    const exists = await this.prisma.merchantNotification.count({ where: { id, merchantAccountId: account.id } });
    if (!exists) throw new NotFoundException("Notification was not found.");
    return {
      updated: result.count,
      unreadCount: await this.prisma.merchantNotification.count({
        where: { merchantAccountId: account.id, readAt: null },
      }),
    };
  }
}
