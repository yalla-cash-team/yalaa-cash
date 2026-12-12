import { Module } from "@nestjs/common";
import { PerUserRateLimitGuard } from "../common/per-user-rate-limit";
import { AdminMembershipController } from "./admin-membership.controller";
import { CustomerMembershipController } from "./customer-membership.controller";
import { MembershipAdminService } from "./membership-admin.service";
import { MembershipProgramService } from "./membership-program.service";
import { MembershipStatusService } from "./membership-status.service";
import { MembershipSyncService } from "./membership-sync.service";

/// Membership levels. Reads LoyaltyTransaction only; never writes purchase,
/// points, wallet, commission or settlement data.
@Module({
  controllers: [CustomerMembershipController, AdminMembershipController],
  providers: [
    MembershipProgramService,
    MembershipStatusService,
    MembershipSyncService,
    MembershipAdminService,
    PerUserRateLimitGuard,
  ],
  exports: [MembershipStatusService, MembershipProgramService],
})
export class MembershipModule {}
