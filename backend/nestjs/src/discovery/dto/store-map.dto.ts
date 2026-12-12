import { Transform } from "class-transformer";
import {
  IsBoolean,
  IsInt,
  IsOptional,
  IsString,
  IsUUID,
  Max,
  MaxLength,
  Min,
  ValidateIf,
} from "class-validator";

const trim = ({ value }: { value: unknown }) =>
  typeof value === "string" ? value.trim() : value;

/// Optional, but never null: null fails validation instead of being skipped.
const IfPresent = () => ValidateIf((_object, value) => value !== undefined);

/// Same filters as GET /stores, by id.
export class ListMapStoresDto {
  @IsOptional()
  @IsUUID()
  governorateId?: string;

  @IsOptional()
  @IsUUID()
  cityId?: string;

  @IsOptional()
  @IsString()
  @MaxLength(80)
  category?: string;
}

/// Partial update: an absent field is unchanged; null clears a text field.
export class UpdateDiscoverySettingsDto {
  @IfPresent()
  @IsBoolean()
  homeAdsEnabled?: boolean;

  @IfPresent()
  @IsBoolean()
  mapEnabled?: boolean;

  @IfPresent()
  @IsBoolean()
  tilesEnabled?: boolean;

  @IsOptional()
  @Transform(trim)
  @IsString()
  @MaxLength(500)
  tileUrlTemplate?: string | null;

  @IsOptional()
  @Transform(trim)
  @IsString()
  @MaxLength(200)
  tileAttribution?: string | null;

  @IsOptional()
  @Transform(trim)
  @IsString()
  @MaxLength(300)
  tileAttributionUrl?: string | null;

  @IfPresent()
  @IsInt()
  @Min(10)
  @Max(20)
  tileMaxZoom?: number;
}
