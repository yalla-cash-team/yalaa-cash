import { Module } from "@nestjs/common";
import { InsightsModule } from "../insights/insights.module";
import { NotificationsModule } from "../notifications/notifications.module";
import { CampaignScheduler } from "./campaign.scheduler";
import { CampaignService } from "./campaign.service";
import { CampaignsController } from "./campaigns.controller";

@Module({
  imports: [NotificationsModule, InsightsModule],
  controllers: [CampaignsController],
  providers: [CampaignService, CampaignScheduler],
  exports: [CampaignService],
})
export class CampaignsModule {}
