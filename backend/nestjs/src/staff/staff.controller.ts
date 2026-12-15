import {
  Body,
  Controller,
  Get,
  HttpCode,
  HttpStatus,
  Param,
  ParseUUIDPipe,
  Patch,
  Post,
  Query,
  Req,
} from "@nestjs/common";
import { UserRole } from "@prisma/client";
import { Transform, Type } from "class-transformer";
import {
  ArrayMaxSize,
  IsArray,
  IsBoolean,
  IsDateString,
  IsEmail,
  IsIn,
  IsInt,
  IsOptional,
  IsString,
  IsUUID,
  Length,
  Max,
  MaxLength,
  Min,
  MinLength,
} from "class-validator";
import { ADMIN_ROLES, AnyAdmin, RequirePermission } from "../auth/admin-permissions";
import type { AdminRoleName } from "../auth/admin-permissions";
import { Roles } from "../auth/decorators/roles.decorator";
import { AdminAccess } from "./admin-access.service";
import { AdminAuditService } from "./admin-audit.service";
import { Audited, AuditSnapshots } from "./audited.decorator";
import { StaffService } from "./staff.service";

export class CreateStaffDto {
  @IsEmail()
  @MaxLength(200)
  email!: string;

  @IsString()
  @MinLength(10)
  @MaxLength(128)
  password!: string;

  @IsString()
  @Length(2, 80)
  displayName!: string;

  @IsIn(ADMIN_ROLES as unknown as string[])
  staffRole!: AdminRoleName;

  @IsOptional()
  @IsArray()
  @ArrayMaxSize(30)
  @IsString({ each: true })
  extraPermissions?: string[];
}

export class UpdateStaffDto {
  @IsOptional()
  @IsString()
  @Length(2, 80)
  displayName?: string;

  @IsOptional()
  @IsIn(ADMIN_ROLES as unknown as string[])
  staffRole?: AdminRoleName;

  @IsOptional()
  @IsArray()
  @ArrayMaxSize(30)
  @IsString({ each: true })
  extraPermissions?: string[];

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;

  /** Why the change was made; stored in the audit log. */
  @IsOptional()
  @IsString()
  @MaxLength(500)
  reason?: string;
}

export class ResetStaffPasswordDto {
  @IsString()
  @MinLength(10)
  @MaxLength(128)
  password!: string;

  @IsOptional()
  @IsString()
  @MaxLength(500)
  reason?: string;
}

export class AuditLogQueryDto {
  @IsOptional()
  @IsUUID()
  actorUserId?: string;

  @IsOptional()
  @IsString()
  @MaxLength(100)
  action?: string;

  @IsOptional()
  @IsString()
  @MaxLength(60)
  entityType?: string;

  @IsOptional()
  @IsString()
  @MaxLength(100)
  entityId?: string;

  @IsOptional()
  @IsIn(["SUCCESS", "FAILURE", "DENIED"])
  result?: string;

  @IsOptional()
  @IsDateString()
  from?: string;

  @IsOptional()
  @IsDateString()
  to?: string;

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(1)
  page = 1;

  @IsOptional()
  @Transform(({ value }) => Number(value))
  @IsInt()
  @Min(1)
  @Max(100)
  pageSize = 50;
}

type AccessRequest = { adminAccess: AdminAccess };

/**
 * Admin team, permissions and the audit log. Team changes are Super Admin
 * only: these routes carry no @RequirePermission (fail closed), and the
 * service checks the role again.
 */
@Roles(UserRole.ADMIN)
@Controller("admin")
export class StaffController {
  constructor(
    private readonly staff: StaffService,
    private readonly audit: AdminAuditService,
  ) {}

  /** The signed-in admin's role and permissions (drives the Admin menu). */
  @AnyAdmin()
  @Get("me")
  me(@Req() request: AccessRequest) {
    return this.staff.me(request.adminAccess);
  }

  @AnyAdmin()
  @Get("staff/catalog")
  catalog() {
    return this.staff.catalog();
  }

  @Get("staff")
  list() {
    return this.staff.list();
  }

  @Audited({ action: "staff.create", entityType: "staff" })
  @Post("staff")
  create(@Req() request: AccessRequest, @Body() dto: CreateStaffDto) {
    return this.staff.create(request.adminAccess, dto);
  }

  @Audited({ action: "staff.update", entityType: "staff", idParam: "userId", snapshot: AuditSnapshots.staff })
  @Patch("staff/:userId")
  update(
    @Req() request: AccessRequest,
    @Param("userId", ParseUUIDPipe) userId: string,
    @Body() dto: UpdateStaffDto,
  ) {
    const { reason: _reason, ...changes } = dto;
    return this.staff.update(request.adminAccess, userId, changes);
  }

  /** A Super Admin resets a staff password; anyone may change their own. */
  @AnyAdmin()
  @Audited({ action: "staff.password", entityType: "staff", idParam: "userId" })
  @Post("staff/:userId/password")
  @HttpCode(HttpStatus.OK)
  resetPassword(
    @Req() request: AccessRequest,
    @Param("userId", ParseUUIDPipe) userId: string,
    @Body() dto: ResetStaffPasswordDto,
  ) {
    return this.staff.resetPassword(request.adminAccess, userId, dto.password);
  }

  @RequirePermission("audit.view")
  @Get("audit-logs")
  auditLogs(@Query() query: AuditLogQueryDto) {
    return this.audit.list({
      ...query,
      from: query.from ? new Date(query.from) : undefined,
      to: query.to ? new Date(query.to) : undefined,
    });
  }
}
