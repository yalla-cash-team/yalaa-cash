import { Injectable, Logger, OnApplicationBootstrap, OnModuleDestroy } from "@nestjs/common";
import { CampaignService } from "./campaign.service";

/**
 * Sends scheduled campaigns when they fall due (checked every minute).
 * Safe with several app instances: each campaign is claimed atomically
 * before sending. Disabled with CAMPAIGN_SCHEDULER=off and in tests.
 */
@Injectable()
export class CampaignScheduler implements OnApplicationBootstrap, OnModuleDestroy {
  static readonly INTERVAL_MS = 60_000;
  private readonly logger = new Logger(CampaignScheduler.name);
  private timer: NodeJS.Timeout | null = null;
  private running = false;

  constructor(private readonly campaigns: CampaignService) {}

  onApplicationBootstrap(): void {
    if (process.env.CAMPAIGN_SCHEDULER === "off" || process.env.NODE_ENV === "test") return;
    this.timer = setInterval(() => void this.tick(), CampaignScheduler.INTERVAL_MS);
    this.timer.unref();
  }

  onModuleDestroy(): void {
    if (this.timer) clearInterval(this.timer);
    this.timer = null;
  }

  async tick(): Promise<void> {
    if (this.running) return;
    this.running = true;
    try {
      const sent = await this.campaigns.runDue();
      if (sent) this.logger.log(`Scheduled campaigns sent: ${sent}.`);
    } catch (error) {
      this.logger.warn(`Campaign scheduler failed (${(error as Error).name}); will retry.`);
    } finally {
      this.running = false;
    }
  }
}
