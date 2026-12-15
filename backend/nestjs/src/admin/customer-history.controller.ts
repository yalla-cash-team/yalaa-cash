import { Controller, Get, Param, ParseUUIDPipe, Query } from "@nestjs/common";
import { UserRole } from "@prisma/client";
import { Transform } from "class-transformer";
import {
  IsInt,
  IsISO8601,
  IsOptional,
  IsString,
  IsUUID,
  Matches,
  Max,
  MaxLength,
  Min,
} from "class-validator";
import { Roles } from "../auth/decorators/roles.decorator";
import {
  CustomerHistoryService,
  HISTORY_MAX_LIMIT,
} from "./customer-history.service";
import { RequirePermission } from "../auth/admin-permissions";

export class CustomerHistoryQueryDto {
  @Transform(({ value }) => Number(value))
  @IsOptional()
  @IsInt()
  @Min(1)
  @Max(HISTORY_MAX_LIMIT)
  limit?: number;

  @IsOptional()
  @IsString()
  @MaxLength(200)
  cursor?: string;

  /** Inclusive start (ISO 8601). */
  @IsOptional()
  @IsISO8601({ strict: true })
  from?: string;

  /** Exclusive end (ISO 8601). */
  @IsOptional()
  @IsISO8601({ strict: true })
  to?: string;
}

export class CustomerTransactionsQueryDto extends CustomerHistoryQueryDto {
  @IsOptional()
  @IsUUID()
  storeId?: string;
}

export class CustomerLedgerQueryDto extends CustomerHistoryQueryDto {
  /** Comma-separated entry types, for example `ADMIN_GRANT,ADMIN_DEDUCT`. */
  @IsOptional()
  @Matches(/^[A-Za-z_]+(,[A-Za-z_]+)*$/)
  @MaxLength(200)
  type?: string;
}

/** Read-only customer profile and history. Administrators only. */
@Roles(UserRole.ADMIN)
@Controller("admin/customers")
export class CustomerHistoryController {
  constructor(private readonly history: CustomerHistoryService) {}

  @RequirePermission("customers.view")
  @Get(":customerId")
  profile(@Param("customerId", new ParseUUIDPipe()) customerId: string) {
    return this.history.profile(customerId);
  }

  @RequirePermission("customers.view")
  @Get(":customerId/transactions")
  transactions(
    @Param("customerId", new ParseUUIDPipe()) customerId: string,
    @Query() query: CustomerTransactionsQueryDto,
  ) {
    return this.history.transactions(customerId, query);
  }

  @RequirePermission("customers.view")
  @Get(":customerId/points-ledger")
  pointsLedger(
    @Param("customerId", new ParseUUIDPipe()) customerId: string,
    @Query() query: CustomerLedgerQueryDto,
  ) {
    return this.history.pointsLedger(customerId, query);
  }
}
