import { Transform } from "class-transformer";
import {
  IsBoolean,
  IsDateString,
  IsEmail,
  IsEnum,
  IsInt,
  IsNumber,
  IsOptional,
  IsString,
  IsUrl,
  IsUUID,
  Matches,
  Max,
  MaxLength,
  Min,
  MinLength,
} from "class-validator";
import { BannerPlacement, BannerStyle } from "@prisma/client";

export class AdminListCashRequestsDto {
  @IsOptional()
  @IsString()
  status?: string;
}

export class AdminListTransactionsDto {
  @Transform(({ value }) => Number(value))
  @IsOptional()
  @IsInt()
  @Min(1)
  @Max(50)
  limit?: number = 8;
}

export class AdjustCustomerPointsDto {
  @IsInt()
  @Min(1)
  @Max(1000000000)
  points!: number;

  @IsString()
  @MinLength(3)
  @MaxLength(200)
  note!: string;
}

export class CreateStoreDto {
  @IsString()
  @MinLength(2)
  @MaxLength(100)
  name!: string;

  @IsString()
  @MinLength(2)
  @MaxLength(80)
  category!: string;

  // Legacy free-text city (older admin builds). Prefer [cityId].
  @IsOptional()
  @IsString()
  @MinLength(2)
  @MaxLength(80)
  city?: string;

  @IsOptional()
  @IsUUID()
  cityId?: string;

  // 1-based position in the city's list; omitted = end of the list.
  @IsOptional()
  @IsInt()
  @Min(1)
  @Max(10000)
  displayOrder?: number;

  @Transform(({ value }) => Number(value))
  @IsNumber()
  @Min(0)
  @Max(100)
  commissionRate!: number;

  @IsOptional()
  @IsString()
  @MaxLength(500)
  description?: string;

  @IsOptional()
  @IsString()
  @MaxLength(160)
  location?: string;

  @IsOptional()
  @IsString()
  @MaxLength(500)
  imageUrl?: string;

  @IsOptional()
  @IsInt()
  @Min(0)
  iconSeed?: number;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;

  @IsString()
  governorateId!: string;

  // GPS position, always sent together (checked in the service). Omitted =
  // unchanged, so older admin builds never erase it; null on both = cleared.
  @IsOptional()
  @IsNumber()
  @Min(-90)
  @Max(90)
  latitude?: number | null;

  @IsOptional()
  @IsNumber()
  @Min(-180)
  @Max(180)
  longitude?: number | null;
}

export class UpdateStoreDto {
  @IsOptional()
  @IsString()
  @MinLength(2)
  @MaxLength(100)
  name?: string;

  @IsOptional()
  @IsString()
  @MinLength(2)
  @MaxLength(80)
  category?: string;

  @IsOptional()
  @IsString()
  @MinLength(2)
  @MaxLength(80)
  city?: string;

  @IsOptional()
  @IsUUID()
  cityId?: string;

  @IsOptional()
  @IsInt()
  @Min(1)
  @Max(10000)
  displayOrder?: number;

  @IsOptional()
  @Transform(({ value }) => Number(value))
  @IsNumber()
  @Min(0)
  @Max(100)
  commissionRate?: number;

  @IsOptional()
  @IsString()
  @MaxLength(500)
  description?: string;

  @IsOptional()
  @IsString()
  @MaxLength(160)
  location?: string;

  @IsOptional()
  @IsString()
  @MaxLength(500)
  imageUrl?: string;

  @IsOptional()
  @IsInt()
  @Min(0)
  iconSeed?: number;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;

  @IsOptional()
  @IsString()
  governorateId?: string;

  // GPS position, always sent together (checked in the service). Omitted =
  // unchanged, so older admin builds never erase it; null on both = cleared.
  @IsOptional()
  @IsNumber()
  @Min(-90)
  @Max(90)
  latitude?: number | null;

  @IsOptional()
  @IsNumber()
  @Min(-180)
  @Max(180)
  longitude?: number | null;
}

export class CreateDigitalProductDto {
  @IsString()
  @MinLength(2)
  @MaxLength(100)
  name!: string;

  @IsInt()
  @Min(1)
  @Max(1000000000)
  costInPoints!: number;

  @IsOptional()
  @IsString()
  @MaxLength(500)
  imageUrl?: string;

  @IsOptional()
  @IsInt()
  @Min(0)
  iconSeed?: number;

  @IsOptional()
  @IsBoolean()
  requiresPhoneNumber?: boolean;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;
}

export class UpdateDigitalProductDto {
  @IsOptional()
  @IsString()
  @MinLength(2)
  @MaxLength(100)
  name?: string;

  @IsOptional()
  @IsInt()
  @Min(1)
  @Max(1000000000)
  costInPoints?: number;

  @IsOptional()
  @IsString()
  @MaxLength(500)
  imageUrl?: string;

  @IsOptional()
  @IsInt()
  @Min(0)
  iconSeed?: number;

  @IsOptional()
  @IsBoolean()
  requiresPhoneNumber?: boolean;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;
}

export class CreateMerchantAccountDto {
  @IsString()
  storeId!: string;

  @IsEmail()
  email!: string;

  @IsOptional()
  @IsString()
  @MinLength(8)
  @MaxLength(128)
  password?: string;

  @IsOptional()
  @IsString()
  @MaxLength(80)
  displayLabel?: string;
}

export class UpdateStoreLogoDto {
  @IsString()
  @MaxLength(40)
  contentType!: string;

  // Base64 of the image file; the decoded size is capped in decodeStoreLogo.
  @IsString()
  @MaxLength(420000)
  dataBase64!: string;
}

export class UpdateMinCashWithdrawalDto {
  @IsInt()
  @Min(0)
  @Max(1000000000)
  minCashWithdrawalSyp!: number;
}

export class UpdateShareRewardDto {
  // 0 disables the share reward.
  @IsInt()
  @Min(0)
  @Max(100000)
  shareRewardPoints!: number;
}

export class MonthlySettlementDto {
  // Calendar month in YYYY-MM form. Completeness is checked in the service.
  @IsString()
  @Matches(/^\d{4}-(0[1-9]|1[0-2])$/, { message: "month must be YYYY-MM." })
  month!: string;
}

export class UpdatePointSettingsDto {
  @IsNumber({ allowNaN: false, allowInfinity: false, maxDecimalPlaces: 4 })
  @Min(0.0001)
  @Max(1000000)
  pointValueSyp!: number;
}

export class ResolveCashRequestDto {
  @IsBoolean()
  approve!: boolean;
}

export class AdminListProductRedemptionsDto {
  @IsOptional()
  @IsString()
  status?: string;
}

export class ResolveProductRedemptionDto {
  @IsBoolean()
  approve!: boolean;
}

export class SendNotificationDto {
  @IsString()
  @MinLength(2)
  @MaxLength(120)
  title!: string;

  @IsString()
  @MinLength(2)
  @MaxLength(500)
  body!: string;

  // Generated by the admin app once per compose-and-confirm, so retries and
  // double taps cannot send the same broadcast twice.
  @IsString()
  @MinLength(16)
  @MaxLength(100)
  idempotencyKey!: string;
}

export class SettlementQueryDto {
  @IsOptional()
  @IsDateString()
  periodStart?: string;

  @IsOptional()
  @IsDateString()
  periodEnd?: string;
}

export class SettleStoreDto {
  @IsString()
  storeId!: string;

  @IsDateString()
  periodStart!: string;

  @IsDateString()
  periodEnd!: string;
}

export class CreateGovernorateDto {
  @IsString()
  @MinLength(2)
  @MaxLength(80)
  nameAr!: string;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;

  @IsInt()
  @Min(0)
  displayOrder!: number;
}

export class UpdateGovernorateDto {
  @IsOptional()
  @IsString()
  @MinLength(2)
  @MaxLength(80)
  nameAr?: string;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;

  @IsOptional()
  @IsInt()
  @Min(0)
  displayOrder?: number;
}

/// Structural URL rules for banner links: http/https with a host only. No
/// file extension is required, and query strings (including signed CDN
/// parameters) are kept as-is. Unsafe schemes such as javascript: or file:
/// are rejected by the protocol allow-list.
const BANNER_URL_OPTIONS = {
  protocols: ["http", "https"],
  require_protocol: true,
  require_tld: false,
};

export class CreateBannerDto {
  @IsString()
  @MinLength(2)
  @MaxLength(120)
  title!: string;

  @IsOptional()
  @IsString()
  @MaxLength(180)
  subtitle?: string;

  @IsString()
  @MaxLength(2048)
  // Structural validation only (scheme http/https + non-empty host) — never
  // requires a file extension, matching the Admin Flutter validation.
  @IsUrl(BANNER_URL_OPTIONS, {
    message: "imageUrl must be a valid http:// or https:// URL.",
  })
  imageUrl!: string;

  @IsOptional()
  @IsString()
  @MaxLength(2048)
  @IsUrl(BANNER_URL_OPTIONS, {
    message: "targetUrl must be a valid http:// or https:// URL.",
  })
  targetUrl?: string;

  @IsOptional()
  @IsEnum(BannerPlacement)
  placement?: BannerPlacement;

  @IsOptional()
  @IsEnum(BannerStyle)
  style?: BannerStyle;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;

  @IsInt()
  @Min(0)
  displayOrder!: number;

  @IsOptional()
  @IsDateString()
  startsAt?: string;

  @IsOptional()
  @IsDateString()
  endsAt?: string;

  @IsOptional()
  @IsString()
  governorateId?: string;
}

export class UpdateBannerDto {
  @IsOptional()
  @IsString()
  @MinLength(2)
  @MaxLength(120)
  title?: string;

  @IsOptional()
  @IsString()
  @MaxLength(180)
  subtitle?: string;

  @IsOptional()
  @IsString()
  @MaxLength(2048)
  @IsUrl(
    { protocols: ["http", "https"], require_protocol: true, require_tld: false },
    { message: "imageUrl must be a valid http:// or https:// URL." },
  )
  imageUrl?: string;

  @IsOptional()
  @IsString()
  @MaxLength(2048)
  @IsUrl(BANNER_URL_OPTIONS, {
    message: "targetUrl must be a valid http:// or https:// URL.",
  })
  targetUrl?: string;

  @IsOptional()
  @IsEnum(BannerPlacement)
  placement?: BannerPlacement;

  @IsOptional()
  @IsEnum(BannerStyle)
  style?: BannerStyle;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;

  @IsOptional()
  @IsInt()
  @Min(0)
  displayOrder?: number;

  @IsOptional()
  @IsDateString()
  startsAt?: string;

  @IsOptional()
  @IsDateString()
  endsAt?: string;

  @IsOptional()
  @IsString()
  governorateId?: string;
}

export class CreateCityDto {
  @IsUUID()
  governorateId!: string;

  @IsString()
  @MinLength(2)
  @MaxLength(80)
  nameAr!: string;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;

  @IsOptional()
  @IsInt()
  @Min(0)
  displayOrder?: number;
}

export class UpdateCityDto {
  @IsOptional()
  @IsString()
  @MinLength(2)
  @MaxLength(80)
  nameAr?: string;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;

  @IsOptional()
  @IsInt()
  @Min(0)
  displayOrder?: number;
}
