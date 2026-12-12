import { Controller, Get, UseGuards } from "@nestjs/common";
import { UserRole } from "@prisma/client";
import { AuthenticatedUser, CurrentUser } from "../auth/decorators/current-user.decorator";
import { Roles } from "../auth/decorators/roles.decorator";
import { PerUserRateLimit, PerUserRateLimitGuard } from "../common/per-user-rate-limit";
import { MembershipStatusService } from "./membership-status.service";

/// The customer's own membership. The customer id always comes from the JWT
/// (never from the request), so a customer can only read their own data.
@Roles(UserRole.CUSTOMER)
@UseGuards(PerUserRateLimitGuard)
@PerUserRateLimit({ bucket: "loyalty", limit: 30, windowMs: 60_000 })
@Controller("customer/loyalty")
export class CustomerMembershipController {
  constructor(private readonly membership: MembershipStatusService) {}

  @Get("rules")
  rules() {
    return this.membership.rules();
  }

  @Get("status")
  status(@CurrentUser() user: AuthenticatedUser) {
    return this.membership.status(user.id);
  }

  @Get("history")
  history(@CurrentUser() user: AuthenticatedUser) {
    return this.membership.history(user.id);
  }
}
