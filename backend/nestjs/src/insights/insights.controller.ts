import {
  Body,
  Controller,
  Delete,
  Get,
  Header,
  Param,
  ParseUUIDPipe,
  Patch,
  Post,
  Query,
  Res,
  StreamableFile,
} from "@nestjs/common";
import { FinancialAlertStatus, UserRole } from "@prisma/client";
import { Transform } from "class-transformer";
import {
  IsDateString,
  IsIn,
  IsInt,
  IsOptional,
  IsString,
  IsUUID,
  Max,
  MaxLength,
  Min,
  MinLength,
} from "class-validator";
import type { Response } from "express";
import { RequirePermission } from "../auth/admin-permissions";
import { CurrentUser } from "../auth/decorators/current-user.decorator";
import type { AuthenticatedUser } from "../auth/decorators/current-user.decorator";
import { Roles } from "../auth/decorators/roles.decorator";
import { XLSX_CONTENT_TYPE } from "../common/xlsx";
import { AUDIENCE_SEGMENTS, CrmService } from "./crm.service";
import { FinanceService } from "./finance.service";
import { InsightSettingsService, UpdateInsightSettingsDto } from "./insight-settings.service";
import { ReportExportService, REPORT_KINDS } from "./report-export.service";

const toInt = ({ value }: { value: unknown }) => (value === undefined ? undefined : Number(value));

export class RangeQueryDto {
  @IsOptional() @IsDateString({ strict: true }) from?: string;
  @IsOptional() @IsDateString({ strict: true }) to?: string;
}

export class CrmCustomersQueryDto {
  @IsOptional() @IsIn(AUDIENCE_SEGMENTS) segment?: (typeof AUDIENCE_SEGMENTS)[number];
  @IsOptional() @IsString() @MaxLength(100) q?: string;
  @IsOptional() @IsUUID() governorateId?: string;
  @IsOptional() @IsUUID() cityId?: string;
  @IsOptional() @IsIn(["phone", "google", "facebook"]) authMethod?: string;
  @IsOptional()
  @IsIn(["name", "createdAt", "lastPurchaseAt", "totalAmountSyp", "totalCount", "pointsBalance"])
  sort?: "name" | "createdAt" | "lastPurchaseAt" | "totalAmountSyp" | "totalCount" | "pointsBalance";
  @IsOptional() @IsIn(["asc", "desc"]) order?: "asc" | "desc";
  @IsOptional() @Transform(toInt) @IsInt() @Min(1) @Max(100000) page?: number;
  @IsOptional() @Transform(toInt) @IsInt() @Min(1) @Max(100) pageSize?: number;
}

export class AddNoteDto {
  @IsString() @MinLength(1) @MaxLength(2000) body!: string;
}

export class TimeseriesQueryDto extends RangeQueryDto {
  @IsIn(["day", "week"]) granularity!: "day" | "week";
}

export class MonthlyQueryDto {
  @IsOptional() @Transform(toInt) @IsInt() @Min(1) @Max(24) months?: number;
}

export class SettlementsQueryDto extends RangeQueryDto {
  @IsOptional() @IsIn(["SETTLED", "OPEN"]) status?: "SETTLED" | "OPEN";
  @IsOptional() @Transform(toInt) @IsInt() @Min(1) page?: number;
}

export class AlertsQueryDto {
  @IsOptional() @IsIn(Object.values(FinancialAlertStatus)) status?: FinancialAlertStatus;
  @IsOptional() @IsString() @MaxLength(40) kind?: string;
  @IsOptional() @Transform(toInt) @IsInt() @Min(1) page?: number;
  @IsOptional() @Transform(toInt) @IsInt() @Min(1) @Max(100) pageSize?: number;
}

export class ReviewAlertDto {
  @IsIn(["DISMISSED", "CONFIRMED", "OPEN"]) status!: "DISMISSED" | "CONFIRMED" | "OPEN";
  @IsOptional() @IsString() @MaxLength(500) note?: string;
}

export class ExportQueryDto extends RangeQueryDto {
  @IsIn(REPORT_KINDS) report!: (typeof REPORT_KINDS)[number];
}

function range(q: RangeQueryDto) {
  return { from: q.from ? new Date(q.from) : undefined, to: q.to ? new Date(q.to) : undefined };
}

/** CRM: segments, the customer list, duplicates and internal notes. */
@Roles(UserRole.ADMIN)
@Controller("admin")
export class CrmController {
  constructor(
    private readonly crm: CrmService,
    private readonly settings: InsightSettingsService,
  ) {}

  @Get("crm/segments")
  @RequirePermission("customers.view")
  segments() {
    return this.crm.segments();
  }

  @Get("crm/customers")
  @RequirePermission("customers.view")
  customers(@Query() query: CrmCustomersQueryDto) {
    return this.crm.customers(query);
  }

  @Get("crm/duplicates")
  @RequirePermission("customers.view")
  duplicates() {
    return this.crm.duplicates();
  }

  @Get("customers/:customerId/notes")
  @RequirePermission("customers.view")
  notes(@Param("customerId", new ParseUUIDPipe()) customerId: string) {
    return this.crm.notes(customerId);
  }

  @Post("customers/:customerId/notes")
  @RequirePermission("customers.notes")
  addNote(
    @CurrentUser() user: AuthenticatedUser,
    @Param("customerId", new ParseUUIDPipe()) customerId: string,
    @Body() dto: AddNoteDto,
  ) {
    return this.crm.addNote(user.id, customerId, dto.body);
  }

  @Delete("customers/:customerId/notes/:noteId")
  @RequirePermission("customers.notes")
  deleteNote(
    @Param("customerId", new ParseUUIDPipe()) customerId: string,
    @Param("noteId", new ParseUUIDPipe()) noteId: string,
  ) {
    return this.crm.deleteNote(customerId, noteId);
  }

  @Get("insights/settings")
  @RequirePermission("customers.view", "finance.view", "notifications.view")
  getSettings() {
    return this.settings.get();
  }

  @Patch("insights/settings")
  @RequirePermission("settings.manage")
  updateSettings(@Body() dto: UpdateInsightSettingsDto) {
    return this.settings.update(dto);
  }
}

/** Financial reports, reconciliation, review alerts and exports. */
@Roles(UserRole.ADMIN)
@Controller("admin/finance")
export class FinanceController {
  constructor(
    private readonly finance: FinanceService,
    private readonly exports: ReportExportService,
  ) {}

  @Get("summary")
  @RequirePermission("finance.view")
  summary(@Query() q: RangeQueryDto) {
    return this.finance.summary(range(q));
  }

  @Get("timeseries")
  @RequirePermission("finance.view")
  timeseries(@Query() q: TimeseriesQueryDto) {
    return this.finance.timeseries(q.granularity, range(q));
  }

  @Get("stores")
  @RequirePermission("finance.view")
  stores(@Query() q: RangeQueryDto) {
    return this.finance.stores(range(q));
  }

  @Get("stores/monthly")
  @RequirePermission("finance.view")
  monthly(@Query() q: MonthlyQueryDto) {
    return this.finance.monthly(q.months ?? 6);
  }

  @Get("settlements")
  @RequirePermission("finance.view")
  settlements(@Query() q: SettlementsQueryDto) {
    return this.finance.settlements(q.status, range(q), q.page ?? 1);
  }

  @Get("reconciliation")
  @RequirePermission("finance.view")
  reconciliation() {
    return this.finance.reconciliation();
  }

  @Get("alerts")
  @RequirePermission("finance.view")
  alerts(@Query() q: AlertsQueryDto) {
    return this.finance.alerts(q);
  }

  @Post("alerts/scan")
  @RequirePermission("finance.review")
  scan() {
    return this.finance.scanAlerts();
  }

  @Patch("alerts/:alertId")
  @RequirePermission("finance.review")
  review(
    @CurrentUser() user: AuthenticatedUser,
    @Param("alertId", new ParseUUIDPipe()) alertId: string,
    @Body() dto: ReviewAlertDto,
  ) {
    return this.finance.reviewAlert(user.id, alertId, dto.status, dto.note);
  }

  @Get("export")
  @RequirePermission("finance.view")
  @Header("Cache-Control", "no-store")
  async export(@Query() q: ExportQueryDto, @Res({ passthrough: true }) res: Response) {
    const file = await this.exports.build(q.report, range(q));
    res.setHeader("Content-Type", XLSX_CONTENT_TYPE);
    res.setHeader("Content-Disposition", `attachment; filename="${file.fileName}"`);
    return new StreamableFile(file.data);
  }
}
