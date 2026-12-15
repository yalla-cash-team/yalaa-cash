import { Global, Module } from "@nestjs/common";
import { AuthModule } from "../auth/auth.module";
import { AdminAccessService } from "./admin-access.service";
import { AdminAuditInterceptor } from "./admin-audit.interceptor";
import { AdminAuditService } from "./admin-audit.service";
import { AdminPermissionGuard } from "./admin-permission.guard";
import { StaffController } from "./staff.controller";
import { StaffService } from "./staff.service";

/**
 * Admin staff roles, permission enforcement and the audit log. Global so
 * other modules can write explicit audit entries. The guard and the
 * interceptor are registered as app-wide providers in AppModule (after the
 * JWT and role guards).
 */
@Global()
@Module({
  imports: [AuthModule],
  controllers: [StaffController],
  providers: [
    AdminAccessService,
    AdminAuditService,
    StaffService,
    AdminPermissionGuard,
    AdminAuditInterceptor,
  ],
  exports: [AdminAccessService, AdminAuditService, AdminPermissionGuard, AdminAuditInterceptor],
})
export class StaffModule {}
