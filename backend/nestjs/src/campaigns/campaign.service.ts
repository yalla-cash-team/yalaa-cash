import {
  BadRequestException,
  ConflictException,
  Injectable,
  Logger,
  NotFoundException,
} from "@nestjs/common";
import { BroadcastStatus, NotificationBroadcast, Prisma, UserRole } from "@prisma/client";
import { AUDIENCE_SEGMENTS, AudienceSegment, CrmService } from "../insights/crm.service";
import { InsightSettingsService } from "../insights/insight-settings.service";
import { CustomerNotificationService } from "../notifications/customer-notification.service";
import { FcmService } from "../notifications/fcm.service";
import { BROADCAST_PUSH_TYPE } from "../notifications/notification-broadcast.service";
import { PrismaService } from "../prisma/prisma.service";

export type AudienceKind = "ALL" | "CUSTOMER" | "SEGMENTS";

export interface CampaignAudience {
  kind: AudienceKind;
  customerId?: string;
  segments?: AudienceSegment[];
  governorateId?: string;
  cityId?: string;
}

export interface CreateCampaignInput {
  title: string;
  body: string;
  audience: CampaignAudience;
  /// ISO time; omitted = send now.
  scheduledAt?: string;
  idempotencyKey: string;
}

/// The same title, body and audience inside this window is refused as an
/// accidental double send.
export const DUPLICATE_WINDOW_MS = 10 * 60 * 1000;
/// A send that has been running this long was interrupted (crash/restart).
export const STALE_SENDING_MS = 15 * 60 * 1000;
export const MAX_SCHEDULE_AHEAD_MS = 60 * 24 * 60 * 60 * 1000;

const SEGMENT_LABELS: Record<AudienceSegment, string> = {
  never: "لم يشتروا بعد",
  low: "قليلو الشراء",
  high: "كثيرو الشراء",
  declining: "نشاطهم يتراجع",
};

const FINISHED: BroadcastStatus[] = [
  BroadcastStatus.SENT,
  BroadcastStatus.PARTIAL,
  BroadcastStatus.FAILED,
  BroadcastStatus.CANCELLED,
];

/**
 * Admin notification campaigns: audience resolution (deduplicated, active
 * customers only), immediate or scheduled sending with an atomic claim so a
 * campaign is sent at most once, cancellation, and statistics.
 *
 * Statistics:
 * - recipients: customers in the audience at send time;
 * - delivered: in-app inbox copies written (one per customer);
 * - pushAccepted / pushFailed: devices Firebase accepted / refused;
 * - opened: inbox copies the customer opened (tapping the push or opening
 *   it in the inbox sets readAt);
 * - conversion: customers who made at least one purchase within N days
 *   (InsightSettings.conversionWindowDays) AFTER opening it. Purchases
 *   before the open, or by customers who never opened it, are not
 *   attributed. A purchase can be attributed to more than one campaign the
 *   customer opened in the window (last-touch is not applied).
 */
@Injectable()
export class CampaignService {
  private readonly logger = new Logger(CampaignService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly crm: CrmService,
    private readonly settings: InsightSettingsService,
    private readonly inbox: CustomerNotificationService,
    private readonly fcm: FcmService,
  ) {}

  // ---- audience ----

  normaliseAudience(audience: CampaignAudience | null | undefined): CampaignAudience {
    const a = audience ?? { kind: "ALL" };
    if (!["ALL", "CUSTOMER", "SEGMENTS"].includes(a.kind)) {
      throw new BadRequestException("Unknown audience.");
    }
    const out: CampaignAudience = { kind: a.kind };
    if (a.kind === "CUSTOMER") {
      if (!a.customerId) throw new BadRequestException("Choose the customer.");
      out.customerId = a.customerId;
      return out;
    }
    if (a.kind === "SEGMENTS") {
      const segments = [...new Set(a.segments ?? [])].sort() as AudienceSegment[];
      if (!segments.length || segments.some((s) => !AUDIENCE_SEGMENTS.includes(s))) {
        throw new BadRequestException("Choose at least one valid segment.");
      }
      out.segments = segments;
    }
    if (a.cityId) out.cityId = a.cityId;
    else if (a.governorateId) out.governorateId = a.governorateId;
    return out;
  }

  audienceKey(audience: CampaignAudience): string {
    return JSON.stringify([
      audience.kind,
      audience.customerId ?? null,
      audience.segments ?? [],
      audience.governorateId ?? null,
      audience.cityId ?? null,
    ]);
  }

  /** Active, non-deleted customers in the audience, each once. */
  async resolve(audienceInput: CampaignAudience | null, now = new Date()): Promise<string[]> {
    const audience = this.normaliseAudience(audienceInput);
    const where: Prisma.UserWhereInput = {
      role: UserRole.CUSTOMER,
      isActive: true,
      deletedAt: null,
      ...(audience.customerId ? { id: audience.customerId } : {}),
      ...(audience.cityId ? { customer: { cityId: audience.cityId } } : {}),
      ...(audience.governorateId ? { customer: { governorateId: audience.governorateId } } : {}),
    };
    const eligible = await this.prisma.user.findMany({ where, select: { id: true } });
    let ids = eligible.map((u) => u.id);
    if (audience.kind === "SEGMENTS") {
      const members = new Set(await this.crm.segmentMembers(audience.segments!, now));
      ids = ids.filter((id) => members.has(id));
    }
    return [...new Set(ids)];
  }

  async describe(audienceInput: CampaignAudience | null): Promise<string> {
    const audience = this.normaliseAudience(audienceInput);
    const parts: string[] = [];
    if (audience.kind === "ALL") parts.push("كل العملاء");
    if (audience.kind === "CUSTOMER") {
      const profile = await this.prisma.customerProfile.findUnique({
        where: { userId: audience.customerId! },
        select: { name: true },
      });
      parts.push(`عميل واحد: ${profile?.name ?? "غير معروف"}`);
    }
    if (audience.kind === "SEGMENTS") {
      parts.push(audience.segments!.map((s) => SEGMENT_LABELS[s]).join(" + "));
    }
    if (audience.cityId) {
      const city = await this.prisma.city.findUnique({ where: { id: audience.cityId }, select: { nameAr: true } });
      parts.push(`مدينة ${city?.nameAr ?? "غير معروفة"}`);
    } else if (audience.governorateId) {
      const gov = await this.prisma.governorate.findUnique({ where: { id: audience.governorateId }, select: { nameAr: true } });
      parts.push(`محافظة ${gov?.nameAr ?? "غير معروفة"}`);
    }
    return parts.join(" — ");
  }

  async preview(audienceInput: CampaignAudience) {
    const ids = await this.resolve(audienceInput);
    let withDevice = 0;
    for (let i = 0; i < ids.length; i += 5000) {
      const rows = await this.prisma.deviceToken.findMany({
        where: { userId: { in: ids.slice(i, i + 5000) } },
        select: { userId: true },
        distinct: ["userId"],
      });
      withDevice += rows.length;
    }
    return {
      recipients: ids.length,
      withDevice,
      label: await this.describe(audienceInput),
    };
  }

  // ---- create / send / cancel ----

  async create(adminUserId: string, input: CreateCampaignInput, now = new Date()) {
    const existing = await this.prisma.notificationBroadcast.findUnique({
      where: { idempotencyKey: input.idempotencyKey },
    });
    if (existing) return this.present(existing);

    const audience = this.normaliseAudience(input.audience);
    if (audience.kind === "CUSTOMER") {
      const customer = await this.prisma.user.findFirst({
        where: { id: audience.customerId, role: UserRole.CUSTOMER, isActive: true, deletedAt: null },
        select: { id: true },
      });
      if (!customer) throw new NotFoundException("Customer was not found.");
    }
    let scheduledAt: Date | null = null;
    if (input.scheduledAt) {
      scheduledAt = new Date(input.scheduledAt);
      if (Number.isNaN(scheduledAt.getTime())) throw new BadRequestException("Invalid schedule time.");
      if (scheduledAt.getTime() < now.getTime() + 60_000) {
        throw new BadRequestException("Schedule the campaign at least one minute ahead.");
      }
      if (scheduledAt.getTime() > now.getTime() + MAX_SCHEDULE_AHEAD_MS) {
        throw new BadRequestException("A campaign can be scheduled up to 60 days ahead.");
      }
    }
    const title = input.title.trim();
    const body = input.body.trim();
    const audienceKey = this.audienceKey(audience);
    const duplicate = await this.prisma.notificationBroadcast.findFirst({
      where: {
        title,
        body,
        audienceKey,
        status: { notIn: [BroadcastStatus.CANCELLED, BroadcastStatus.FAILED] },
        createdAt: { gt: new Date(now.getTime() - DUPLICATE_WINDOW_MS) },
      },
      select: { id: true },
    });
    if (duplicate) {
      throw new ConflictException("An identical campaign to the same audience was just created.");
    }
    if (!scheduledAt && (await this.resolve(audience, now)).length === 0) {
      throw new BadRequestException("No customers match this audience.");
    }

    let record: NotificationBroadcast;
    try {
      record = await this.prisma.notificationBroadcast.create({
        data: {
          idempotencyKey: input.idempotencyKey,
          title,
          body,
          createdByUserId: adminUserId,
          status: scheduledAt ? BroadcastStatus.SCHEDULED : BroadcastStatus.PENDING,
          audience: audience as unknown as Prisma.InputJsonValue,
          audienceKey,
          audienceLabel: await this.describe(audience),
          scheduledAt,
        },
      });
    } catch (error) {
      if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === "P2002") {
        const raced = await this.prisma.notificationBroadcast.findUnique({
          where: { idempotencyKey: input.idempotencyKey },
        });
        if (raced) return this.present(raced);
      }
      throw error;
    }
    if (scheduledAt) return this.present(record);
    return this.present(await this.send(record.id, now));
  }

  /**
   * Sends one campaign if it is due and nobody else has claimed it. The
   * claim (PENDING/SCHEDULED -> SENDING in a single conditional update)
   * guarantees at most one sender, even with several app instances.
   */
  async send(id: string, now = new Date()): Promise<NotificationBroadcast> {
    const claimed = await this.prisma.notificationBroadcast.updateMany({
      where: {
        id,
        OR: [
          { status: BroadcastStatus.PENDING },
          { status: BroadcastStatus.SCHEDULED, scheduledAt: { lte: now } },
        ],
      },
      data: { status: BroadcastStatus.SENDING, sendStartedAt: now },
    });
    const record = await this.prisma.notificationBroadcast.findUniqueOrThrow({ where: { id } });
    if (claimed.count === 0) return record;

    let userIds: string[];
    try {
      userIds = await this.resolve(record.audience as unknown as CampaignAudience | null, now);
      await this.inbox.deliverBroadcast(record, { userIds, now });
    } catch (error) {
      this.logger.warn(`Campaign ${id} inbox delivery failed: ${error instanceof Error ? error.name : "unknown"}`);
      return this.complete(id, {
        status: BroadcastStatus.FAILED,
        recipientCount: 0,
        sentCount: 0,
        failedCount: 0,
        staleTokensRemoved: 0,
        errorMessage: "Saving the notification to customer inboxes failed; nothing was sent.",
      });
    }
    try {
      const stats = await this.fcm.sendToCustomers(userIds, {
        title: record.title,
        body: record.body,
        data: { type: BROADCAST_PUSH_TYPE, broadcastId: record.id },
      });
      return this.complete(id, {
        // Inbox delivery succeeded for every recipient; push is best-effort.
        status: stats.recipients > 0 && stats.sent === 0 ? BroadcastStatus.PARTIAL : stats.failed > 0 ? BroadcastStatus.PARTIAL : BroadcastStatus.SENT,
        recipientCount: userIds.length,
        sentCount: stats.sent,
        failedCount: stats.failed,
        staleTokensRemoved: stats.staleRemoved,
        errorMessage: null,
      });
    } catch (error) {
      this.logger.warn(`Campaign ${id} push failed: ${error instanceof Error ? error.name : "unknown"}`);
      return this.complete(id, {
        status: BroadcastStatus.PARTIAL,
        recipientCount: userIds.length,
        sentCount: 0,
        failedCount: 0,
        staleTokensRemoved: 0,
        errorMessage: "Saved in customer inboxes; push sending failed.",
      });
    }
  }

  /** Sends every scheduled campaign that is due; returns how many ran. */
  async runDue(now = new Date()): Promise<number> {
    await this.prisma.notificationBroadcast.updateMany({
      where: {
        status: BroadcastStatus.SENDING,
        sendStartedAt: { lt: new Date(now.getTime() - STALE_SENDING_MS) },
      },
      data: {
        status: BroadcastStatus.FAILED,
        completedAt: now,
        errorMessage: "Sending was interrupted; it was not retried to avoid duplicates.",
      },
    });
    const due = await this.prisma.notificationBroadcast.findMany({
      where: { status: BroadcastStatus.SCHEDULED, scheduledAt: { lte: now } },
      orderBy: { scheduledAt: "asc" },
      take: 10,
      select: { id: true },
    });
    for (const { id } of due) await this.send(id, now);
    return due.length;
  }

  async cancel(adminUserId: string, id: string, now = new Date()) {
    const result = await this.prisma.notificationBroadcast.updateMany({
      where: { id, status: BroadcastStatus.SCHEDULED },
      data: { status: BroadcastStatus.CANCELLED, cancelledAt: now, cancelledByUserId: adminUserId, completedAt: now },
    });
    const record = await this.prisma.notificationBroadcast.findUnique({ where: { id } });
    if (!record) throw new NotFoundException("Campaign was not found.");
    if (result.count === 0) {
      throw new ConflictException("Only a scheduled campaign that has not started can be cancelled.");
    }
    return this.present(record);
  }

  // ---- history and statistics ----

  async list(query: { status?: BroadcastStatus; page: number; pageSize: number }) {
    const where: Prisma.NotificationBroadcastWhereInput = query.status ? { status: query.status } : {};
    const [total, rows] = await Promise.all([
      this.prisma.notificationBroadcast.count({ where }),
      this.prisma.notificationBroadcast.findMany({
        where,
        orderBy: [{ createdAt: "desc" }, { id: "desc" }],
        skip: (query.page - 1) * query.pageSize,
        take: query.pageSize,
      }),
    ]);
    const stats = await this.inboxStats(rows.map((r) => r.id));
    return {
      total,
      page: query.page,
      pageSize: query.pageSize,
      items: rows.map((r) => ({ ...this.present(r), ...stats.get(r.id) ?? { delivered: 0, opened: 0 } })),
    };
  }

  async detail(id: string) {
    const record = await this.prisma.notificationBroadcast.findUnique({ where: { id } });
    if (!record) throw new NotFoundException("Campaign was not found.");
    const stats = (await this.inboxStats([id])).get(id) ?? { delivered: 0, opened: 0 };
    // Push taps reported by newer apps (one per customer; separate from
    // app launches). Zero while the analytics flag is off.
    // Taps older than 90 days live on only as anonymous daily totals.
    const [recentOpens, archivedOpens] = await Promise.all([
      this.prisma.appEvent.count({ where: { broadcastId: id, name: "notification_open" } }),
      this.prisma.appEventDailyStat.aggregate({
        where: { name: "notification_open", dimension: "broadcast", ref: id },
        _sum: { events: true },
      }),
    ]);
    const openEvents = recentOpens + (archivedOpens._sum.events ?? 0);
    const { conversionWindowDays } = await this.settings.get();
    const [conversion] = await this.prisma.$queryRaw<
      { converted: bigint; purchases: bigint; amount: bigint | null; anyAfterDelivery: bigint }[]
    >`
      SELECT
        (SELECT COUNT(DISTINCT n."userId") FROM "CustomerNotification" n
           JOIN "LoyaltyTransaction" t ON t."customerId" = n."userId"
            AND t."createdAt" > n."readAt"
            AND t."createdAt" <= n."readAt" + make_interval(days => ${conversionWindowDays}::int)
          WHERE n."broadcastId" = ${id}::uuid AND n."readAt" IS NOT NULL) AS "converted",
        (SELECT COUNT(t.id) FROM "CustomerNotification" n
           JOIN "LoyaltyTransaction" t ON t."customerId" = n."userId"
            AND t."createdAt" > n."readAt"
            AND t."createdAt" <= n."readAt" + make_interval(days => ${conversionWindowDays}::int)
          WHERE n."broadcastId" = ${id}::uuid AND n."readAt" IS NOT NULL) AS "purchases",
        (SELECT SUM(t."amountSyp") FROM "CustomerNotification" n
           JOIN "LoyaltyTransaction" t ON t."customerId" = n."userId"
            AND t."createdAt" > n."readAt"
            AND t."createdAt" <= n."readAt" + make_interval(days => ${conversionWindowDays}::int)
          WHERE n."broadcastId" = ${id}::uuid AND n."readAt" IS NOT NULL) AS "amount",
        (SELECT COUNT(DISTINCT n."userId") FROM "CustomerNotification" n
           JOIN "LoyaltyTransaction" t ON t."customerId" = n."userId"
            AND t."createdAt" > n."createdAt"
            AND t."createdAt" <= n."createdAt" + make_interval(days => ${conversionWindowDays}::int)
          WHERE n."broadcastId" = ${id}::uuid) AS "anyAfterDelivery"
    `;
    return {
      ...this.present(record),
      ...stats,
      openEvents,
      conversion: {
        windowDays: conversionWindowDays,
        method: "purchase within the window after opening",
        convertedCustomers: Number(conversion.converted),
        purchases: Number(conversion.purchases),
        amountSyp: Number(conversion.amount ?? 0n),
        recipientsWhoPurchased: Number(conversion.anyAfterDelivery),
      },
    };
  }

  private async inboxStats(ids: string[]) {
    const map = new Map<string, { delivered: number; opened: number }>();
    if (!ids.length) return map;
    const [delivered, opened] = await Promise.all([
      this.prisma.customerNotification.groupBy({
        by: ["broadcastId"],
        where: { broadcastId: { in: ids } },
        _count: { _all: true },
      }),
      this.prisma.customerNotification.groupBy({
        by: ["broadcastId"],
        where: { broadcastId: { in: ids }, readAt: { not: null } },
        _count: { _all: true },
      }),
    ]);
    for (const row of delivered) map.set(row.broadcastId!, { delivered: row._count._all, opened: 0 });
    for (const row of opened) {
      const entry = map.get(row.broadcastId!) ?? { delivered: 0, opened: 0 };
      entry.opened = row._count._all;
      map.set(row.broadcastId!, entry);
    }
    return map;
  }

  present(r: NotificationBroadcast) {
    return {
      id: r.id,
      title: r.title,
      body: r.body,
      status: r.status,
      audience: (r.audience as unknown as CampaignAudience | null) ?? { kind: "ALL" },
      audienceLabel: r.audienceLabel ?? "كل العملاء",
      scheduledAt: r.scheduledAt?.toISOString() ?? null,
      sendStartedAt: r.sendStartedAt?.toISOString() ?? null,
      completedAt: r.completedAt?.toISOString() ?? null,
      cancelledAt: r.cancelledAt?.toISOString() ?? null,
      createdAt: r.createdAt.toISOString(),
      recipientCount: r.recipientCount,
      pushAccepted: r.sentCount,
      pushFailed: r.failedCount,
      staleTokensRemoved: r.staleTokensRemoved,
      errorMessage: r.errorMessage,
      finished: FINISHED.includes(r.status),
    };
  }

  private complete(
    id: string,
    data: {
      status: BroadcastStatus;
      recipientCount: number;
      sentCount: number;
      failedCount: number;
      staleTokensRemoved: number;
      errorMessage: string | null;
    },
  ) {
    return this.prisma.notificationBroadcast.update({
      where: { id },
      data: { ...data, completedAt: new Date() },
    });
  }
}
