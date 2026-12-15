import { Module } from "@nestjs/common";
import { InsightsModule } from "../insights/insights.module";
import {
  AdminEngagementController,
  AppFeaturesController,
  CustomerEngagementController,
} from "./engagement.controllers";
import { AnalyticsRetentionScheduler, AnalyticsRetentionService } from "./analytics-retention.service";
import { EngagementService } from "./engagement.service";

@Module({
  imports: [InsightsModule],
  controllers: [AppFeaturesController, CustomerEngagementController, AdminEngagementController],
  providers: [EngagementService, AnalyticsRetentionService, AnalyticsRetentionScheduler],
  exports: [EngagementService, AnalyticsRetentionService],
})
export class EngagementModule {}
