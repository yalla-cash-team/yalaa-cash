import {
  BadRequestException,
  Body,
  Controller,
  Get,
  Header,
  HttpCode,
  HttpStatus,
  Param,
  ParseUUIDPipe,
  Patch,
  Post,
  Query,
  Res,
  StreamableFile,
} from "@nestjs/common";
import { MerchantRole, MerchantSettlementRequestStatus, UserRole } from "@prisma/client";
import type { Response } from "express";
import {
  IsBoolean,
  IsDateString,
  IsEmail,
  IsEnum,
  IsIn,
  IsOptional,
  IsString,
  IsUUID,
  Length,
  MaxLength,
  MinLength,
} from "class-validator";
import { RequirePermission } from "../auth/admin-permissions";
import { CurrentUser } from "../auth/decorators/current-user.decorator";
import type { AuthenticatedUser } from "../auth/decorators/current-user.decorator";
import { Roles } from "../auth/decorators/roles.decorator";
import { XLSX_CONTENT_TYPE } from "../common/xlsx";
import { Audited } from "../staff/audited.decorator";
import { MerchantTeamService, Period } from "./merchant-team.service";

export class AddTeamMemberDto {
  @IsString()
  @Length(2, 80)
  displayLabel!: string;

  @IsEmail()
  @MaxLength(200)
  email!: string;

  @IsOptional()
  @IsString()
  @MinLength(8)
  @MaxLength(128)
  password?: string;

  @IsIn([MerchantRole.CASHIER, MerchantRole.EMPLOYEE])
  role!: MerchantRole;
}

export class UpdateTeamMemberDto {
  @IsOptional()
  @IsString()
  @Length(2, 80)
  displayLabel?: string;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;

  @IsOptional()
  @IsIn([MerchantRole.CASHIER, MerchantRole.EMPLOYEE])
  role?: MerchantRole;
}

export class AdminUpdateMerchantAccountDto {
  @IsOptional()
  @IsString()
  @Length(2, 80)
  displayLabel?: string;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;

  @IsOptional()
  @IsEnum(MerchantRole)
  role?: MerchantRole;

  @IsOptional()
  @IsString()
  @MaxLength(500)
  reason?: string;
}

export class AdminCreateTeamAccountDto extends AddTeamMemberDto {
  @IsUUID()
  storeId!: string;
}

export class TeamPeriodDto {
  @IsDateString()
  from!: string;

  @IsDateString()
  to!: string;
}

export class SettlementRequestDto {
  @IsOptional()
  @IsString()
  @MaxLength(500)
  note?: string;
}

export class AnswerSettlementRequestDto {
  @IsIn(["RESOLVED", "DECLINED"])
  status!: "RESOLVED" | "DECLINED";

  @IsOptional()
  @IsString()
  @MaxLength(500)
  adminNote?: string;
}

export class SettlementRequestQueryDto {
  @IsOptional()
  @IsEnum(MerchantSettlementRequestStatus)
  status?: MerchantSettlementRequestStatus;
}

function period(dto: TeamPeriodDto): Period {
  const from = new Date(dto.from);
  const to = new Date(dto.to);
  if (to <= from) throw new BadRequestException("Invalid reporting period.");
  if (to.getTime() - from.getTime() > 400 * 86_400_000) {
    throw new BadRequestException("The period can be at most 400 days.");
  }
  return { from, to };
}

function xlsx(res: Response, file: { buffer: Buffer; filename: string }) {
  res.setHeader("Content-Type", XLSX_CONTENT_TYPE);
  res.setHeader("Content-Disposition", `attachment; filename="${file.filename}"`);
  return new StreamableFile(file.buffer);
}

/**
 * Store team (owner only unless noted): members, per-account sales,
 * settlement history and statements, settlement requests and the inbox.
 */
@Roles(UserRole.MERCHANT)
@Controller("merchant")
export class MerchantTeamController {
  constructor(private readonly team: MerchantTeamService) {}

  @Get("team")
  list(@CurrentUser() user: AuthenticatedUser) {
    return this.team.team(user.id);
  }

  @Post("team")
  add(@CurrentUser() user: AuthenticatedUser, @Body() dto: AddTeamMemberDto) {
    return this.team.addMember(user.id, dto);
  }

  @Patch("team/:accountId")
  update(
    @CurrentUser() user: AuthenticatedUser,
    @Param("accountId", ParseUUIDPipe) accountId: string,
    @Body() dto: UpdateTeamMemberDto,
  ) {
    return this.team.updateMember(user.id, accountId, dto);
  }

  @Post("team/:accountId/password")
  @HttpCode(HttpStatus.OK)
  resetPassword(
    @CurrentUser() user: AuthenticatedUser,
    @Param("accountId", ParseUUIDPipe) accountId: string,
  ) {
    return this.team.resetMemberPassword(user.id, accountId);
  }

  @Get("team/report")
  report(@CurrentUser() user: AuthenticatedUser, @Query() dto: TeamPeriodDto) {
    return this.team.report(user.id, period(dto));
  }

  /** Owner only: one account's unsettled sales of the current month. */
  @Get("team/:accountId/open-transactions")
  openTransactions(
    @CurrentUser() user: AuthenticatedUser,
    @Param("accountId", ParseUUIDPipe) accountId: string,
  ) {
    return this.team.accountOpenTransactions(user.id, accountId);
  }

  @Get("settlements")
  settlements(@CurrentUser() user: AuthenticatedUser) {
    return this.team.settlements(user.id);
  }

  @Get("settlements/:settlementId/statement")
  @Header("Cache-Control", "no-store")
  async statement(
    @CurrentUser() user: AuthenticatedUser,
    @Param("settlementId", ParseUUIDPipe) settlementId: string,
    @Res({ passthrough: true }) res: Response,
  ) {
    return xlsx(res, await this.team.settlementStatement(user.id, settlementId));
  }

  /** Any account: owners get the whole store, others their own sales. */
  @Get("transactions/export")
  @Header("Cache-Control", "no-store")
  async export(
    @CurrentUser() user: AuthenticatedUser,
    @Query() dto: TeamPeriodDto,
    @Res({ passthrough: true }) res: Response,
  ) {
    return xlsx(res, await this.team.exportTransactions(user.id, period(dto)));
  }

  @Post("settlement-requests")
  requestSettlement(@CurrentUser() user: AuthenticatedUser, @Body() dto: SettlementRequestDto) {
    return this.team.requestSettlement(user.id, dto.note);
  }

  @Get("settlement-requests")
  myRequests(@CurrentUser() user: AuthenticatedUser) {
    return this.team.myRequests(user.id);
  }

  /** Any account: its own inbox. */
  @Get("notifications")
  notifications(@CurrentUser() user: AuthenticatedUser) {
    return this.team.notifications(user.id);
  }

  @Post("notifications/:notificationId/read")
  @HttpCode(HttpStatus.OK)
  read(
    @CurrentUser() user: AuthenticatedUser,
    @Param("notificationId", ParseUUIDPipe) id: string,
  ) {
    return this.team.markNotificationRead(user.id, id);
  }
}

/** Admin side of store teams and settlement requests. */
@Roles(UserRole.ADMIN)
@Controller("admin")
export class AdminMerchantTeamController {
  constructor(private readonly team: MerchantTeamService) {}

  @RequirePermission("stores.manage")
  @Audited({ action: "merchant-account.create", entityType: "merchant-account" })
  @Post("merchant-accounts/team")
  create(@CurrentUser() user: AuthenticatedUser, @Body() dto: AdminCreateTeamAccountDto) {
    const { storeId, ...input } = dto;
    return this.team.createAccount(storeId, input, user.id);
  }

  @RequirePermission("stores.manage")
  @Audited({
    action: "merchant-account.update",
    entityType: "merchant-account",
    idParam: "accountId",
    snapshot: (prisma, id) =>
      id
        ? prisma.merchantAccount.findUnique({
            where: { id },
            select: { displayLabel: true, role: true, isActive: true, storeId: true },
          })
        : Promise.resolve(null),
  })
  @Patch("merchant-accounts/:accountId")
  update(@Param("accountId", ParseUUIDPipe) accountId: string, @Body() dto: AdminUpdateMerchantAccountDto) {
    const { reason: _reason, ...changes } = dto;
    return this.team.adminUpdate(accountId, changes);
  }

  @RequirePermission("stores.manage")
  @Audited({ action: "merchant-account.password", entityType: "merchant-account", idParam: "accountId" })
  @Post("merchant-accounts/:accountId/password")
  @HttpCode(HttpStatus.OK)
  resetPassword(@Param("accountId", ParseUUIDPipe) accountId: string) {
    return this.team.resetPassword(accountId);
  }

  @RequirePermission("finance.view")
  @Get("settlement-requests")
  requests(@Query() query: SettlementRequestQueryDto) {
    return this.team.adminRequests(query.status);
  }

  @RequirePermission("finance.settle")
  @Audited({ action: "settlement-request.answer", entityType: "settlement-request", idParam: "requestId" })
  @Patch("settlement-requests/:requestId")
  answer(
    @CurrentUser() user: AuthenticatedUser,
    @Param("requestId", ParseUUIDPipe) requestId: string,
    @Body() dto: AnswerSettlementRequestDto,
  ) {
    return this.team.answerRequest(user.id, requestId, dto);
  }
}
