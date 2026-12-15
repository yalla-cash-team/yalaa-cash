import { Injectable, NotFoundException } from "@nestjs/common";
import { Prisma, UserRole } from "@prisma/client";
import { PrismaService } from "../prisma/prisma.service";

/// Rows per createMany call, keeping each insert statement small.
export const INBOX_INSERT_CHUNK = 1000;

/// Marketing notifications leave the inbox (and the unread badge) this long
/// after delivery, read or not. Only the inbox copy is hidden: the row, the
/// broadcast record and its open statistics are kept.
export const MARKETING_INBOX_TTL_MS = 24 * 60 * 60 * 1000;

/**
 * Which inbox rows a customer can still see at [now]:
 * - never one delivered before the account was registered;
 * - never one that has expired. Rows written before expiresAt existed (the
 *   column is null) are admin broadcasts, so they get the same 24 hours
 *   counted from their delivery (createdAt);
 * - with [unreadOnly], only rows not yet opened.
 */
export function visibleInboxWhere(
  userId: string,
  registeredAt: Date,
  now: Date,
  unreadOnly: boolean,
): Prisma.CustomerNotificationWhereInput {
  return {
    userId,
    ...(unreadOnly ? { readAt: null } : {}),
    createdAt: { gte: registeredAt },
    OR: [
      { expiresAt: { gt: now } },
      {
        expiresAt: null,
        OR: [
          { broadcastId: null },
          { createdAt: { gt: new Date(now.getTime() - MARKETING_INBOX_TTL_MS) } },
        ],
      },
    ],
  };
}

const INBOX_SELECT = {
  id: true,
  broadcastId: true,
  title: true,
  body: true,
  createdAt: true,
  readAt: true,
  expiresAt: true,
} as const;

interface InboxRow {
  id: string;
  broadcastId: string | null;
  title: string;
  body: string;
  createdAt: Date;
  readAt: Date | null;
  expiresAt?: Date | null;
}

export function presentCustomerNotification(row: InboxRow) {
  return {
    id: row.id,
    broadcastId: row.broadcastId,
    title: row.title,
    body: row.body,
    createdAt: row.createdAt.toISOString(),
    readAt: row.readAt?.toISOString() ?? null,
    // Additive field: older apps ignore it; newer ones hide the item on time.
    expiresAt: (
      row.expiresAt ??
      (row.broadcastId
        ? new Date(row.createdAt.getTime() + MARKETING_INBOX_TTL_MS)
        : null)
    )?.toISOString() ?? null,
  };
}

/**
 * The customer notification inbox. Every query is scoped by the signed-in
 * customer's own userId, so a customer can never read or mark another
 * customer's notifications.
 */
@Injectable()
export class CustomerNotificationService {
  constructor(private readonly prisma: PrismaService) {}

  /**
   * Saves [broadcast] in the inbox of every active customer, including
   * customers without a push token. Idempotent: the unique
   * (broadcastId, userId) pair plus skipDuplicates means a retry never
   * creates a second entry. Returns the number of intended customers.
   * Admin broadcasts are marketing: each copy expires 24 hours after it is
   * delivered. [userIds] narrows delivery to a resolved campaign audience.
   */
  async deliverBroadcast(
    broadcast: { id: string; title: string; body: string },
    options: { userIds?: string[]; now?: Date } = {},
  ): Promise<number> {
    const deliveredAt = options.now ?? new Date();
    const expiresAt = new Date(deliveredAt.getTime() + MARKETING_INBOX_TTL_MS);
    const customers: { id: string }[] = [];
    const idChunks = options.userIds
      ? Array.from({ length: Math.ceil(options.userIds.length / 5000) }, (_, i) =>
          options.userIds!.slice(i * 5000, (i + 1) * 5000),
        )
      : [null];
    for (const ids of idChunks) {
      customers.push(
        ...(await this.prisma.user.findMany({
          where: {
            role: UserRole.CUSTOMER,
            isActive: true,
            ...(ids ? { id: { in: ids } } : {}),
          },
          select: { id: true },
        })),
      );
    }
    for (let i = 0; i < customers.length; i += INBOX_INSERT_CHUNK) {
      await this.prisma.customerNotification.createMany({
        data: customers.slice(i, i + INBOX_INSERT_CHUNK).map((customer) => ({
          userId: customer.id,
          broadcastId: broadcast.id,
          title: broadcast.title,
          body: broadcast.body,
          expiresAt,
        })),
        skipDuplicates: true,
      });
    }
    return customers.length;
  }

  /**
   * The customer's visible notifications, newest first, plus the unread
   * count shown on the badge. Both use the same visibility rule, so the
   * badge never counts an item the list cannot show.
   */
  async list(
    userId: string,
    options: { unreadOnly: boolean; limit: number },
    now = new Date(),
  ) {
    const registeredAt = await this.registeredAt(userId);
    const [rows, unreadCount] = await Promise.all([
      this.prisma.customerNotification.findMany({
        where: visibleInboxWhere(userId, registeredAt, now, options.unreadOnly),
        orderBy: [{ createdAt: "desc" }, { id: "desc" }],
        take: options.limit,
        select: INBOX_SELECT,
      }),
      this.unreadCount(userId, registeredAt, now),
    ]);
    return { items: rows.map(presentCustomerNotification), unreadCount };
  }

  /**
   * Marks exactly one of the customer's own notifications as read. Reading
   * an already-read notification keeps its original readAt. 404 when the id
   * does not exist or belongs to someone else (no existence leak).
   */
  async markRead(userId: string, notificationId: string, now = new Date()) {
    await this.prisma.customerNotification.updateMany({
      where: { id: notificationId, userId, readAt: null },
      data: { readAt: now },
    });
    const row = await this.prisma.customerNotification.findFirst({
      where: { id: notificationId, userId },
      select: INBOX_SELECT,
    });
    if (!row) throw new NotFoundException("Notification was not found.");
    return {
      ...presentCustomerNotification(row),
      unreadCount: await this.unreadCount(
        userId,
        await this.registeredAt(userId),
        now,
      ),
    };
  }

  private unreadCount(userId: string, registeredAt: Date, now: Date) {
    return this.prisma.customerNotification.count({
      where: visibleInboxWhere(userId, registeredAt, now, true),
    });
  }

  /** When the account was created; nothing older is ever shown to it. */
  private async registeredAt(userId: string): Promise<Date> {
    const user = await this.prisma.user.findUnique({
      where: { id: userId },
      select: { createdAt: true },
    });
    // The guard already rejected unknown users; epoch keeps this total.
    return user?.createdAt ?? new Date(0);
  }
}
