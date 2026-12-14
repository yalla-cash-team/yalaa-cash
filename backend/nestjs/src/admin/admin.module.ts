import { Module } from "@nestjs/common";
import { AuthModule } from "../auth/auth.module";
import { NotificationsModule } from "../notifications/notifications.module";
import { AdminController } from "./admin.controller";
import { AdminService } from "./admin.service";
import { CustomerHistoryController } from "./customer-history.controller";
import { CustomerHistoryService } from "./customer-history.service";

@Module({
  imports: [AuthModule, NotificationsModule],
  controllers: [AdminController, CustomerHistoryController],
  providers: [AdminService, CustomerHistoryService],
})
export class AdminModule {}
