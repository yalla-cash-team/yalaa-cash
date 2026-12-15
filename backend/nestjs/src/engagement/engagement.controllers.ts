import {
  BadRequestException,
  Body,
  Controller,
  Get,
  HttpCode,
  HttpStatus,
  Param,
  ParseUUIDPipe,
  Patch,
  Post,
  Put,
  Query,
} from "@nestjs/common";
import { UserRole } from "@prisma/client";
import { Type } from "class-transformer";
import {
  ArrayMaxSize,
  ArrayMinSize,
  IsArray,
  IsBoolean,
  IsDateString,
  IsIn,
  IsInt,
  IsOptional,
  IsString,
  IsUUID,
  Matches,
  Max,
  MaxLength,
  Min,
  ValidateNested,
} from "class-validator";
import { RequirePermission } from "../auth/admin-permissions";
import { CurrentUser } from "../auth/decorators/current-user.decorator";
import type { AuthenticatedUser } from "../auth/decorators/current-user.decorator";
import { Public } from "../auth/decorators/public.decorator";
import { Roles } from "../auth/decorators/roles.decorator";
import { AUDIENCE_SEGMENTS } from "../insights/crm.service";
import { Audited } from "../staff/audited.decorator";
import { APP_EVENT_NAMES, AppEventName, EngagementService } from "./engagement.service";

export class AppEventDto {
  @IsUUID()
  eventId!: string;

  @IsIn(APP_EVENT_NAMES as unknown as string[])
  name!: AppEventName;

  /** Screen identifiers only (e.g. "home", "store_detail"); never text. */
  @IsOptional()
  @Matches(/^[a-z][a-z0-9_]{1,39}$/)
  screen?: string;

  @IsOptional()
  @IsUUID()
  storeId?: string;

  @IsOptional()
  @IsUUID()
  offerId?: string;

  @IsOptional()
  @IsUUID()
  broadcastId?: string;

  @IsDateString()
  occurredAt!: string;
}

export class AppEventBatchDto {
  @Matches(/^[A-Za-z0-9-]{8,64}$/)
  sessionId!: string;

  @IsOptional()
  @Matches(/^[0-9A-Za-z.+-]{1,32}$/)
  appVersion?: string;

  @IsOptional()
  @IsIn(["android", "ios", "web"])
  platform?: string;

  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(50)
  @ValidateNested({ each: true })
  @Type(() => AppEventDto)
  events!: AppEventDto[];
}

export class RateStoreDto {
  @IsInt()
  @Min(1)
  @Max(5)
  rating!: number;
}

export class FeatureFlagsDto {
  @IsOptional() @IsBoolean() analytics?: boolean;
  @IsOptional() @IsBoolean() storeRatings?: boolean;
  @IsOptional() @IsBoolean() personalizedOffers?: boolean;
  @IsOptional() @IsBoolean() merchantTeams?: boolean;
  @IsOptional() @IsString() @MaxLength(500) reason?: string;
}

export class OfferAudienceDto {
  @IsArray()
  @ArrayMaxSize(4)
  @IsIn(AUDIENCE_SEGMENTS, { each: true })
  segments!: string[];
}

export class AnalyticsRangeDto {
  @IsDateString()
  from!: string;

  @IsDateString()
  to!: string;
}

/** Which optional features are on (apps read this; no sign-in needed). */
@Controller("app")
export class AppFeaturesController {
  constructor(private readonly engagement: EngagementService) {}

  @Public()
  @Get("features")
  features() {
    return this.engagement.flags();
  }
}

@Roles(UserRole.CUSTOMER)
@Controller("customer")
export class CustomerEngagementController {
  constructor(private readonly engagement: EngagementService) {}

  @Post("events")
  @HttpCode(HttpStatus.ACCEPTED)
  events(@CurrentUser() user: AuthenticatedUser, @Body() dto: AppEventBatchDto) {
    return this.engagement.ingest(user.id, dto);
  }

  @Get("stores/:storeId/rating")
  rating(@CurrentUser() user: AuthenticatedUser, @Param("storeId", ParseUUIDPipe) storeId: string) {
    return this.engagement.storeRating(user.id, storeId);
  }

  @Put("stores/:storeId/rating")
  rate(
    @CurrentUser() user: AuthenticatedUser,
    @Param("storeId", ParseUUIDPipe) storeId: string,
    @Body() dto: RateStoreDto,
  ) {
    return this.engagement.rate(user.id, storeId, dto.rating);
  }

  @Get("offers/for-you")
  forYou(@CurrentUser() user: AuthenticatedUser) {
    return this.engagement.forYou(user.id);
  }
}

@Roles(UserRole.ADMIN)
@Controller("admin")
export class AdminEngagementController {
  constructor(private readonly engagement: EngagementService) {}

  @RequirePermission("dashboard.view")
  @Get("features")
  features() {
    return this.engagement.flags();
  }

  @RequirePermission("settings.manage")
  @Audited({
    action: "features.update",
    entityType: "features",
    snapshot: (prisma) => prisma.featureFlag.findMany({ select: { key: true, enabled: true } }),
  })
  @Patch("features")
  setFeatures(@CurrentUser() user: AuthenticatedUser, @Body() dto: FeatureFlagsDto) {
    const { reason: _reason, ...flags } = dto;
    return this.engagement.setFlags(user.id, flags);
  }

  @RequirePermission("dashboard.view")
  @Get("analytics/summary")
  analytics(@Query() dto: AnalyticsRangeDto) {
    const from = new Date(dto.from);
    const to = new Date(dto.to);
    if (to <= from) throw new BadRequestException("Invalid period.");
    return this.engagement.analyticsSummary({ from, to });
  }

  @RequirePermission("stores.view")
  @Get("ratings")
  ratings() {
    return this.engagement.adminRatings();
  }

  @RequirePermission("content.manage")
  @Audited({
    action: "offer.audience",
    entityType: "offer",
    idParam: "offerId",
    snapshot: (prisma, id) =>
      id ? prisma.storeOffer.findUnique({ where: { id }, select: { audienceSegments: true } }) : Promise.resolve(null),
  })
  @Put("offers/:offerId/audience")
  setAudience(@Param("offerId", ParseUUIDPipe) offerId: string, @Body() dto: OfferAudienceDto) {
    return this.engagement.setOfferAudience(offerId, dto.segments);
  }
}
