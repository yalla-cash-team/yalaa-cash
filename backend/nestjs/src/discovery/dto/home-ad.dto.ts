import { HomeAdDestination } from "@prisma/client";
import { Transform } from "class-transformer";
import {
  IsBoolean,
  IsEnum,
  IsInt,
  IsOptional,
  IsString,
  IsUUID,
  Max,
  MaxLength,
  Min,
  MinLength,
  ValidateIf,
} from "class-validator";

const trim = ({ value }: { value: unknown }) =>
  typeof value === "string" ? value.trim() : value;

/// Optional, but never null: null fails validation instead of being skipped.
const IfPresent = () => ValidateIf((_object, value) => value !== undefined);

export class ListHomeAdsDto {
  @IsOptional()
  @IsUUID()
  governorateId?: string;
}

/// New ads start inactive: an ad can only be switched on once it has an image.
export class CreateHomeAdDto {
  @Transform(trim)
  @IsString()
  @MinLength(2)
  @MaxLength(120)
  title!: string;

  @IsEnum(HomeAdDestination)
  destination!: HomeAdDestination;

  /// Required for STORE, rejected for anything else.
  @IsOptional()
  @IsUUID()
  storeId?: string | null;

  /// Required for OFFER, rejected for anything else.
  @IsOptional()
  @IsUUID()
  offerId?: string | null;

  /// Null or omitted = every governorate.
  @IsOptional()
  @IsUUID()
  governorateId?: string | null;

  @IfPresent()
  @IsInt()
  @Min(0)
  @Max(9999)
  displayOrder?: number;
}

/// Partial update: an absent field is unchanged.
export class UpdateHomeAdDto {
  @IfPresent()
  @Transform(trim)
  @IsString()
  @MinLength(2)
  @MaxLength(120)
  title?: string;

  @IfPresent()
  @IsEnum(HomeAdDestination)
  destination?: HomeAdDestination;

  @IsOptional()
  @IsUUID()
  storeId?: string | null;

  @IsOptional()
  @IsUUID()
  offerId?: string | null;

  @IsOptional()
  @IsUUID()
  governorateId?: string | null;

  @IfPresent()
  @IsBoolean()
  isActive?: boolean;

  @IfPresent()
  @IsInt()
  @Min(0)
  @Max(9999)
  displayOrder?: number;
}
