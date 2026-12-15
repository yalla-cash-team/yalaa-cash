import { Module } from "@nestjs/common";
import { CrmService } from "./crm.service";
import { FinanceService } from "./finance.service";
import { InsightSettingsService } from "./insight-settings.service";
import { CrmController, FinanceController } from "./insights.controller";
import { ReportExportService } from "./report-export.service";
import { AlertScanScheduler } from "./alert-scan.scheduler";

@Module({
  controllers: [CrmController, FinanceController],
  providers: [InsightSettingsService, CrmService, FinanceService, ReportExportService, AlertScanScheduler],
  exports: [InsightSettingsService, CrmService, FinanceService],
})
export class InsightsModule {}
