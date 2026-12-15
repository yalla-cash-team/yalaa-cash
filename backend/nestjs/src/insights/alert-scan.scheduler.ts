import { Injectable, Logger, OnApplicationBootstrap, OnModuleDestroy } from "@nestjs/common";
import { FinanceService } from "./finance.service";

/**
 * Runs the review-alert detection in the background. Detection only reads
 * financial data and records alerts; it never changes a balance, purchase or
 * settlement. Disabled with FINANCE_ALERT_SCAN=off.
 */
@Injectable()
export class AlertScanScheduler implements OnApplicationBootstrap, OnModuleDestroy {
  static readonly FIRST_RUN_MS = 5 * 60_000;
  static readonly INTERVAL_MS = 6 * 3_600_000;
  private readonly logger = new Logger(AlertScanScheduler.name);
  private timers: NodeJS.Timeout[] = [];
  private running = false;

  constructor(private readonly finance: FinanceService) {}

  onApplicationBootstrap(): void {
    if (process.env.FINANCE_ALERT_SCAN === "off" || process.env.NODE_ENV === "test") return;
    const first = setTimeout(() => void this.run(), AlertScanScheduler.FIRST_RUN_MS);
    const every = setInterval(() => void this.run(), AlertScanScheduler.INTERVAL_MS);
    first.unref();
    every.unref();
    this.timers = [first, every];
  }

  onModuleDestroy(): void {
    this.timers.forEach((t) => clearTimeout(t));
    this.timers = [];
  }

  async run(): Promise<void> {
    if (this.running) return;
    this.running = true;
    try {
      const result = await this.finance.scanAlerts();
      if (result.newAlerts) this.logger.log(`Financial review: ${result.newAlerts} new alert(s).`);
    } catch (error) {
      this.logger.warn(`Financial alert scan failed (${(error as Error).name}); will retry.`);
    } finally {
      this.running = false;
    }
  }
}
