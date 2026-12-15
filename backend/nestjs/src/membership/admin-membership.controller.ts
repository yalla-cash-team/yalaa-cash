import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  HttpStatus,
  Param,
  ParseUUIDPipe,
  Patch,
  Post,
  Query,
} from "@nestjs/common";
import { UserRole } from "@prisma/client";
import { AuthenticatedUser, CurrentUser } from "../auth/decorators/current-user.decorator";
import { Roles } from "../auth/decorators/roles.decorator";
import {
  ActivateMembershipDto,
  CreateBenefitDto,
  CreateMembershipDraftDto,
  DisableMembershipDto,
  ListQueryDto,
  ReviewFraudFlagDto,
  UpdateBenefitDto,
  UpdateLevelDisplayDto,
} from "./dto/membership.dto";
import { MembershipAdminService } from "./membership-admin.service";
import { RequirePermission } from "../auth/admin-permissions";
import { Audited } from "../staff/audited.decorator";

/// Admin-only membership management (class-level ADMIN role, nothing public).
@Roles(UserRole.ADMIN)
@Controller("admin/loyalty")
export class AdminMembershipController {
  constructor(private readonly admin: MembershipAdminService) {}

  @RequirePermission("dashboard.view")
  @Get("config")
  config() {
    return this.admin.config();
  }

  @RequirePermission("settings.manage", "finance.view")
  @Get("reference-value-stats")
  referenceStats() {
    return this.admin.referenceStats();
  }

  @RequirePermission("settings.manage")
  @Post("drafts")
  createDraft(@CurrentUser() user: AuthenticatedUser, @Body() dto: CreateMembershipDraftDto) {
    return this.admin.createDraft(user.id, dto);
  }

  @RequirePermission("settings.manage")
  @Post("drafts/:id/simulate")
  @HttpCode(HttpStatus.OK)
  simulate(@CurrentUser() user: AuthenticatedUser, @Param("id", ParseUUIDPipe) id: string) {
    return this.admin.simulate(user.id, id);
  }

  @RequirePermission("settings.manage")
  @Audited({ action: "loyalty.activate", entityType: "loyalty-draft", idParam: "id" })
  @Post("drafts/:id/activate")
  @HttpCode(HttpStatus.OK)
  activate(
    @CurrentUser() user: AuthenticatedUser,
    @Param("id", ParseUUIDPipe) id: string,
    @Body() dto: ActivateMembershipDto,
  ) {
    return this.admin.activate(user.id, id, dto);
  }

  @RequirePermission("settings.manage")
  @Post("drafts/:id/discard")
  @HttpCode(HttpStatus.OK)
  discard(@CurrentUser() user: AuthenticatedUser, @Param("id", ParseUUIDPipe) id: string) {
    return this.admin.discard(user.id, id);
  }

  @RequirePermission("settings.manage")
  @Audited({ action: "loyalty.disable", entityType: "loyalty" })
  @Post("disable")
  @HttpCode(HttpStatus.OK)
  disable(@CurrentUser() user: AuthenticatedUser, @Body() dto: DisableMembershipDto) {
    return this.admin.disable(user.id, dto);
  }

  @RequirePermission("settings.manage")
  @Patch("levels/:key")
  updateLevel(
    @CurrentUser() user: AuthenticatedUser,
    @Param("key") key: string,
    @Body() dto: UpdateLevelDisplayDto,
  ) {
    return this.admin.updateLevelDisplay(user.id, key, dto);
  }

  @RequirePermission("settings.manage")
  @Post("levels/:key/benefits")
  createBenefit(
    @CurrentUser() user: AuthenticatedUser,
    @Param("key") key: string,
    @Body() dto: CreateBenefitDto,
  ) {
    return this.admin.createBenefit(user.id, key, dto);
  }

  @RequirePermission("settings.manage")
  @Patch("benefits/:id")
  updateBenefit(
    @CurrentUser() user: AuthenticatedUser,
    @Param("id", ParseUUIDPipe) id: string,
    @Body() dto: UpdateBenefitDto,
  ) {
    return this.admin.updateBenefit(user.id, id, dto);
  }

  @RequirePermission("settings.manage")
  @Delete("benefits/:id")
  deleteBenefit(@CurrentUser() user: AuthenticatedUser, @Param("id", ParseUUIDPipe) id: string) {
    return this.admin.deleteBenefit(user.id, id);
  }

  @RequirePermission("customers.view")
  @Get("customers/:customerId")
  customer(@Param("customerId", ParseUUIDPipe) customerId: string) {
    return this.admin.customerDetails(customerId);
  }

  @RequirePermission("audit.view", "settings.manage")
  @Get("audit-logs")
  auditLogs(@Query() query: ListQueryDto) {
    return this.admin.auditLogs(query);
  }

  @RequirePermission("finance.view")
  @Get("fraud-flags")
  fraudFlags(@Query() query: ListQueryDto) {
    return this.admin.fraudFlags(query);
  }

  @RequirePermission("finance.review")
  @Post("fraud-flags/scan")
  @HttpCode(HttpStatus.OK)
  scanFraud(@CurrentUser() user: AuthenticatedUser) {
    return this.admin.scanFraud(user.id);
  }

  @RequirePermission("finance.review")
  @Patch("fraud-flags/:id")
  reviewFraudFlag(
    @CurrentUser() user: AuthenticatedUser,
    @Param("id", ParseUUIDPipe) id: string,
    @Body() dto: ReviewFraudFlagDto,
  ) {
    return this.admin.reviewFraudFlag(user.id, id, dto);
  }
}
