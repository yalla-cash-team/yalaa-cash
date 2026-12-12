import { Injectable, Logger, OnApplicationBootstrap, OnModuleDestroy } from "@nestjs/common";
import { LoyaltySyncState, Prisma } from "@prisma/client";
import { businessDateOf } from "../offers/offer-dates";
import { PrismaService } from "../prisma/prisma.service";
import { isProgramLive, MembershipProgramService, ProgramSnapshot } from "./membership-program.service";
import { establishMembershipStarts } from "./membership-start";
import { MembershipStatusService } from "./membership-status.service";

export interface SyncReport {
  live: boolean;
  /// Membership start dates stored in this run (program on or off).
  startDates: number;
  /// Customers re-evaluated because of new eligible invoices.
  fromPurchases: number;
  /// Customers re-evaluated by the full sweep in this run.
  swept: number;
  sweepCompleted: boolean;
  failures: number;
}

export interface SyncOptions {
  batchSize?: number;
  maxBatches?: number;
}

/// Keeps every customer's recorded level up to date without touching invoice
/// registration: it only READS LoyaltyTransaction and writes the membership
/// tables.
///  - Every run stores the start date of customers who just made their first
///    eligible invoice.
///  - Every run re-evaluates customers with new eligible invoices.
///  - A full sweep of all customers runs once per Damascus day (levels can only
///    change by time passing at midnight) and again after a rules change. It is
///    batched and resumes from its stored cursor.
/// Re-evaluating is idempotent (compare-and-set), so overlapping runs, retries
/// and several API instances cannot duplicate history.
@Injectable()
export class MembershipSyncService implements OnApplicationBootstrap, OnModuleDestroy {
  static readonly INTERVAL_MS = 60_000;
  /// An invoice is stamped before its transaction commits, so each run looks
  /// back a little further than the previous one reached.
  static readonly OVERLAP_MS = 10 * 60_000;
  static readonly BATCH_SIZE = 100;
  static readonly MAX_BATCHES_PER_RUN = 10;

  private readonly logger = new Logger(MembershipSyncService.name);
  private timer: NodeJS.Timeout | null = null;
  private running = false;
  private lastError: string | null = null;

  constructor(
    private readonly prisma: PrismaService,
    private readonly program: MembershipProgramService,
    private readonly status: MembershipStatusService,
  ) {}

  onApplicationBootstrap(): void {
    this.timer = setInterval(() => void this.tick(), MembershipSyncService.INTERVAL_MS);
    this.timer.unref();
  }

  onModuleDestroy(): void {
    if (this.timer) clearInterval(this.timer);
    this.timer = null;
  }

  private async tick(): Promise<void> {
    if (this.running) return;
    this.running = true;
    try {
      const report = await this.runOnce();
      if (report.failures > 0) this.logger.warn(`Membership sync: ${report.failures} customer(s) failed; will retry.`);
      this.lastError = null;
    } catch (error) {
      // Logged once per distinct failure, not every minute.
      const code = error instanceof Prisma.PrismaClientKnownRequestError ? error.code : (error as Error).name;
      if (code !== this.lastError) this.logger.warn(`Membership sync failed (${code}); will retry.`);
      this.lastError = code;
    } finally {
      this.running = false;
    }
  }

  async runOnce(now = new Date(), options: SyncOptions = {}): Promise<SyncReport> {
    const report: SyncReport = { live: false, startDates: 0, fromPurchases: 0, swept: 0, sweepCompleted: false, failures: 0 };
    // Fresh, not cached: another instance may just have activated new rules.
    const snapshot = await this.program.snapshot({ fresh: true });
    // A start date is a fact about past invoices, so it is stored whether or
    // not the program is on. Levels are only computed when it is.
    report.startDates = await establishMembershipStarts(this.prisma, snapshot.rules.eligibleAmountAboveSyp);
    if (!isProgramLive(snapshot)) return report;
    report.live = true;

    const state = await this.ensureState();
    await this.syncNewPurchases(state, snapshot, now, report);
    await this.sweep(state, snapshot, now, options, report);
    return report;
  }

  private async syncNewPurchases(
    state: LoyaltySyncState,
    snapshot: ProgramSnapshot,
    now: Date,
    report: SyncReport,
  ): Promise<void> {
    const since = new Date((state.purchaseCursorAt ?? now).getTime() - MembershipSyncService.OVERLAP_MS);
    const buyers = await this.prisma.loyaltyTransaction.groupBy({
      by: ["customerId"],
      where: {
        createdAt: { gte: since, lte: now },
        amountSyp: { gt: snapshot.rules.eligibleAmountAboveSyp },
      },
    });
    const failures = await this.syncCustomers(buyers.map((b) => b.customerId), snapshot, now);
    report.fromPurchases = buyers.length - failures;
    report.failures += failures;
    // Keep the old cursor after a failure so the same invoices are retried.
    if (failures === 0) {
      await this.prisma.loyaltySyncState.update({ where: { id: 1 }, data: { purchaseCursorAt: now } });
    }
  }

  private async sweep(
    state: LoyaltySyncState,
    snapshot: ProgramSnapshot,
    now: Date,
    options: SyncOptions,
    report: SyncReport,
  ): Promise<void> {
    const today = businessDateOf(now);
    const version = snapshot.program.rulesVersion;
    let after = state.sweepAfterCustomerId;
    let failures = state.sweepFailures;

    if (state.sweepDate !== today || state.sweepRulesVersion !== version) {
      after = null;
      failures = 0;
      await this.prisma.loyaltySyncState.update({
        where: { id: 1 },
        data: {
          sweepDate: today,
          sweepRulesVersion: version,
          sweepAfterCustomerId: null,
          sweepFailures: 0,
          sweepCompletedAt: null,
        },
      });
    } else if (state.sweepCompletedAt) {
      report.sweepCompleted = true;
      return;
    }

    const batchSize = options.batchSize ?? MembershipSyncService.BATCH_SIZE;
    const maxBatches = options.maxBatches ?? MembershipSyncService.MAX_BATCHES_PER_RUN;
    for (let batch = 0; batch < maxBatches; batch++) {
      const customers = await this.prisma.customerProfile.findMany({
        where: after ? { userId: { gt: after } } : {},
        orderBy: { userId: "asc" },
        take: batchSize,
        select: { userId: true },
      });
      const failed = await this.syncCustomers(customers.map((c) => c.userId), snapshot, now);
      failures += failed;
      report.failures += failed;
      report.swept += customers.length - failed;
      after = customers.length > 0 ? customers[customers.length - 1].userId : after;

      const finished = customers.length < batchSize;
      // A sweep with failures starts over instead of being marked complete.
      const retry = finished && failures > 0;
      await this.prisma.loyaltySyncState.update({
        where: { id: 1 },
        data: {
          sweepAfterCustomerId: retry ? null : after,
          sweepFailures: retry ? 0 : failures,
          sweepCompletedAt: finished && !retry ? now : null,
        },
      });
      if (finished) {
        report.sweepCompleted = !retry;
        return;
      }
    }
  }

  /// One customer failing never blocks the others. Returns the failure count.
  private async syncCustomers(customerIds: string[], snapshot: ProgramSnapshot, now: Date): Promise<number> {
    let failures = 0;
    for (const customerId of customerIds) {
      try {
        await this.status.sync(customerId, snapshot, now);
      } catch {
        failures++;
      }
    }
    return failures;
  }

  private async ensureState(): Promise<LoyaltySyncState> {
    const existing = await this.prisma.loyaltySyncState.findUnique({ where: { id: 1 } });
    if (existing) return existing;
    try {
      return await this.prisma.loyaltySyncState.create({ data: { id: 1 } });
    } catch (error) {
      if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === "P2002") {
        return this.prisma.loyaltySyncState.findUniqueOrThrow({ where: { id: 1 } });
      }
      throw error;
    }
  }
}
