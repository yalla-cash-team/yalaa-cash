import {
  Body,
  Controller,
  Get,
  HttpCode,
  HttpStatus,
  Param,
  ParseUUIDPipe,
  Post,
  Query,
} from "@nestjs/common";
import { BroadcastStatus, UserRole } from "@prisma/client";
import { Transform, Type } from "class-transformer";
import {
  ArrayMaxSize,
  IsArray,
  IsDateString,
  IsEnum,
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
  ValidateNested,
} from "class-validator";
import { RequirePermission } from "../auth/admin-permissions";
import { CurrentUser } from "../auth/decorators/current-user.decorator";
import type { AuthenticatedUser } from "../auth/decorators/current-user.decorator";
import { Roles } from "../auth/decorators/roles.decorator";
import { AUDIENCE_SEGMENTS } from "../insights/crm.service";
import type { AudienceSegment } from "../insights/crm.service";
import { Audited } from "../staff/audited.decorator";
import { AudienceKind, CampaignService } from "./campaign.service";

export class AudienceDto {
  @IsIn(["ALL", "CUSTOMER", "SEGMENTS"])
  kind!: AudienceKind;

  @IsOptional()
  @IsUUID()
  customerId?: string;

  @IsOptional()
  @IsArray()
  @ArrayMaxSize(4)
  @IsIn(AUDIENCE_SEGMENTS, { each: true })
  segments?: AudienceSegment[];

  @IsOptional()
  @IsUUID()
  governorateId?: string;

  @IsOptional()
  @IsUUID()
  cityId?: string;
}

export class PreviewCampaignDto {
  @ValidateNested()
  @Type(() => AudienceDto)
  audience!: AudienceDto;
}

export class CreateCampaignDto extends PreviewCampaignDto {
  @IsString()
  @Length(2, 80)
  title!: string;

  @IsString()
  @Length(2, 500)
  body!: string;

  @IsOptional()
  @IsDateString()
  scheduledAt?: string;

  @IsString()
  @MinLength(16)
  @MaxLength(100)
  idempotencyKey!: string;
}

export class CampaignListQueryDto {
  @IsOptional()
  @IsEnum(BroadcastStatus)
  status?: BroadcastStatus;

  @IsOptional()
  @Transform(({ value }) => Number(value))
  @IsInt()
  @Min(1)
  page = 1;

  @IsOptional()
  @Transform(({ value }) => Number(value))
  @IsInt()
  @Min(1)
  @Max(100)
  pageSize = 20;
}

/** Notification campaign center (Admin). */
@Roles(UserRole.ADMIN)
@Controller("admin/campaigns")
export class CampaignsController {
  constructor(private readonly campaigns: CampaignService) {}

  /** How many customers the audience reaches now (nothing is sent). */
  @RequirePermission("notifications.view", "notifications.send")
  @Post("preview")
  @HttpCode(HttpStatus.OK)
  preview(@Body() dto: PreviewCampaignDto) {
    return this.campaigns.preview(dto.audience);
  }

  @RequirePermission("notifications.send")
  @Audited({ action: "campaign.create", entityType: "campaign" })
  @Post()
  create(@CurrentUser() user: AuthenticatedUser, @Body() dto: CreateCampaignDto) {
    return this.campaigns.create(user.id, dto);
  }

  @RequirePermission("notifications.view")
  @Get()
  list(@Query() query: CampaignListQueryDto) {
    return this.campaigns.list(query);
  }

  @RequirePermission("notifications.view")
  @Get(":campaignId")
  detail(@Param("campaignId", ParseUUIDPipe) id: string) {
    return this.campaigns.detail(id);
  }

  @RequirePermission("notifications.send")
  @Audited({
    action: "campaign.cancel",
    entityType: "campaign",
    idParam: "campaignId",
    snapshot: (prisma, id) =>
      id
        ? prisma.notificationBroadcast.findUnique({
            where: { id },
            select: { status: true, scheduledAt: true, cancelledAt: true },
          })
        : Promise.resolve(null),
  })
  @Post(":campaignId/cancel")
  @HttpCode(HttpStatus.OK)
  cancel(@CurrentUser() user: AuthenticatedUser, @Param("campaignId", ParseUUIDPipe) id: string) {
    return this.campaigns.cancel(user.id, id);
  }
}
