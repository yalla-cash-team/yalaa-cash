import { Module } from "@nestjs/common";
import { InsightsModule } from "../insights/insights.module";
import {
  AdminEngagementController,
  AppFeaturesController,
  CustomerEngagementController,
} from "./engagement.controllers";
import { EngagementService } from "./engagement.service";

@Module({
  imports: [InsightsModule],
  controllers: [AppFeaturesController, CustomerEngagementController, AdminEngagementController],
  providers: [EngagementService],
  exports: [EngagementService],
})
export class EngagementModule {}
