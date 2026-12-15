import { Injectable, Logger, OnApplicationBootstrap, OnModuleDestroy } from "@nestjs/common";
import { PrismaService } from "../prisma/prisma.service";

/** Detailed usage events are kept this many days (Damascus calendar days). */
export const ANALYTICS_RETENTION_DAYS = 90;

/**
 * Keeps detailed usage events for 90 days. Older events are rolled into
 * anonymous daily totals (`AppEventDailyStat`: per event, per screen, store,
 * offer and campaign, with a count of distinct customers) and deleted in the
 * SAME statement, so a total is never written without its rows being removed
 * and no row is removed without being counted.
 *
 * Whole Damascus days only. Events cannot arrive late for a rolled day: the
 * API stores anything older than 7 days with the receive time instead.
 */
@Injectable()
export class AnalyticsRetentionService {
  constructor(private readonly prisma: PrismaService) {}

  /** The first instant that is still kept in detail. */
  async cutoff(now = new Date()): Promise<Date> {
    const [row] = await this.prisma.$queryRaw<{ cutoff: Date }[]>`
      SELECT (((((${now.toISOString()}::timestamptz AT TIME ZONE 'Asia/Damascus')::date
                 - ${ANALYTICS_RETENTION_DAYS}::int)::timestamp) AT TIME ZONE 'Asia/Damascus')
              AT TIME ZONE 'UTC') AS "cutoff"`;
    return row.cutoff;
  }

  /**
   * Rolls up and deletes every event older than the cutoff, one day per
   * statement, oldest first, at most `maxDays` days per call.
   */
  async rollUp(now = new Date(), maxDays = 31): Promise<{ days: string[]; events: number }> {
    const cutoff = await this.cutoff(now);
    const days: string[] = [];
    let events = 0;
    while (days.length < maxDays) {
      const [oldest] = await this.prisma.$queryRaw<{ day: string }[]>`
        SELECT to_char((("occurredAt" AT TIME ZONE 'UTC') AT TIME ZONE 'Asia/Damascus')::date, 'YYYY-MM-DD') AS "day"
        FROM "AppEvent" WHERE "occurredAt" < ${cutoff}
        ORDER BY "occurredAt" LIMIT 1`;
      if (!oldest) break;
      events += await this.rollUpDay(oldest.day, cutoff);
      days.push(oldest.day);
    }
    return { days, events };
  }

  private async rollUpDay(day: string, cutoff: Date): Promise<number> {
    const [result] = await this.prisma.$queryRaw<{ moved: bigint }[]>`
      WITH moved AS (
        DELETE FROM "AppEvent"
        WHERE "occurredAt" >= ((${day}::date)::timestamp AT TIME ZONE 'Asia/Damascus') AT TIME ZONE 'UTC'
          AND "occurredAt" < ((${day}::date + 1)::timestamp AT TIME ZONE 'Asia/Damascus') AT TIME ZONE 'UTC'
          AND "occurredAt" < ${cutoff}
        RETURNING "name", "userId", "screen", "storeId", "offerId", "broadcastId"
      ),
      parts AS (
        SELECT "name", ''::text AS "dimension", ''::text AS "ref", "userId" FROM moved
        UNION ALL SELECT "name", 'screen', "screen", "userId" FROM moved WHERE "screen" IS NOT NULL
        UNION ALL SELECT "name", 'store', "storeId"::text, "userId" FROM moved WHERE "storeId" IS NOT NULL
        UNION ALL SELECT "name", 'offer', "offerId"::text, "userId" FROM moved WHERE "offerId" IS NOT NULL
        UNION ALL SELECT "name", 'broadcast', "broadcastId"::text, "userId" FROM moved WHERE "broadcastId" IS NOT NULL
      ),
      saved AS (
        INSERT INTO "AppEventDailyStat" ("day", "name", "dimension", "ref", "events", "customers")
        SELECT ${day}::date, "name", "dimension", "ref", COUNT(*)::int, COUNT(DISTINCT "userId")::int
        FROM parts GROUP BY "name", "dimension", "ref"
        ON CONFLICT ("day", "name", "dimension", "ref") DO UPDATE
          SET "events" = "AppEventDailyStat"."events" + EXCLUDED."events",
              "customers" = "AppEventDailyStat"."customers" + EXCLUDED."customers"
        RETURNING 1
      )
      SELECT (SELECT COUNT(*) FROM moved) AS "moved"`;
    return Number(result.moved);
  }
}

/**
 * Runs the retention job shortly after start and then every 6 hours. Safe
 * with several instances (a deleted row cannot be counted twice). Disabled
 * with ANALYTICS_RETENTION=off and in tests.
 */
@Injectable()
export class AnalyticsRetentionScheduler implements OnApplicationBootstrap, OnModuleDestroy {
  static readonly INTERVAL_MS = 6 * 3_600_000;
  static readonly FIRST_RUN_MS = 60_000;
  private readonly logger = new Logger(AnalyticsRetentionScheduler.name);
  private timers: NodeJS.Timeout[] = [];
  private running = false;

  constructor(private readonly retention: AnalyticsRetentionService) {}

  onApplicationBootstrap(): void {
    if (process.env.ANALYTICS_RETENTION === "off" || process.env.NODE_ENV === "test") return;
    const first = setTimeout(() => void this.tick(), AnalyticsRetentionScheduler.FIRST_RUN_MS);
    const every = setInterval(() => void this.tick(), AnalyticsRetentionScheduler.INTERVAL_MS);
    first.unref();
    every.unref();
    this.timers = [first, every];
  }

  onModuleDestroy(): void {
    for (const t of this.timers) clearTimeout(t);
    this.timers = [];
  }

  async tick(): Promise<void> {
    if (this.running) return;
    this.running = true;
    try {
      const { days, events } = await this.retention.rollUp();
      if (events) this.logger.log(`Usage events older than ${ANALYTICS_RETENTION_DAYS} days archived: ${events} in ${days.length} day(s).`);
    } catch (error) {
      this.logger.warn(`Analytics retention failed (${(error as Error).name}); will retry.`);
    } finally {
      this.running = false;
    }
  }
}
