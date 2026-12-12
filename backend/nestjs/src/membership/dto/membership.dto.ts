import { Transform, Type } from "class-transformer";
import {
  ArrayMaxSize,
  ArrayMinSize,
  Equals,
  IsArray,
  IsBoolean,
  IsIn,
  IsInt,
  IsOptional,
  IsString,
  IsUUID,
  Matches,
  Max,
  MaxLength,
  Min,
  MinLength,
  ValidateIf,
  ValidateNested,
} from "class-validator";
import { LEVEL_KEYS, RULE_LIMITS } from "../membership-rules";

/// Request bodies of the admin membership endpoints. The global ValidationPipe
/// (whitelist + forbidNonWhitelisted) rejects any other field with 400.
/// Money amounts are whole SYP sent as digit strings (BigInt-safe).

const trim = ({ value }: { value: unknown }) => (typeof value === "string" ? value.trim() : value);
const IfPresent = () => ValidateIf((_object, value) => value !== undefined);
const SYP_DIGITS = /^\d{1,13}$/;

export class DraftLevelDto {
  @IsIn(LEVEL_KEYS)
  key!: string;

  @IsInt()
  @Min(1)
  @Max(RULE_LIMITS.maxPurchaseCount)
  minPurchaseCount!: number;

  @IsInt()
  @Min(1)
  @Max(53)
  minActiveWeeks!: number;

  @IsInt()
  @Min(1)
  @Max(RULE_LIMITS.maxValueMultiplier)
  valueMultiplier!: number;
}

/// A proposed rules change. Omitted fields keep the live value.
export class CreateMembershipDraftDto {
  @IfPresent()
  @IsInt()
  @Min(RULE_LIMITS.minWindowDays)
  @Max(RULE_LIMITS.maxWindowDays)
  windowDays?: number;

  @IfPresent()
  @IsInt()
  @Min(RULE_LIMITS.minBlockDays)
  @Max(RULE_LIMITS.maxBlockDays)
  activityBlockDays?: number;

  /// STRICT: invoices count only when amountSyp > this value.
  @IfPresent()
  @IsString()
  @Matches(SYP_DIGITS, { message: "eligibleAmountAboveSyp must be whole SYP as a digit string." })
  eligibleAmountAboveSyp?: string;

  /// B, whole SYP as a digit string.
  @IfPresent()
  @IsString()
  @Matches(SYP_DIGITS, { message: "referenceValueSyp must be whole SYP as a digit string." })
  referenceValueSyp?: string;

  @IfPresent()
  @IsInt()
  @Min(RULE_LIMITS.minValidityHours)
  @Max(RULE_LIMITS.maxValidityHours)
  simulationValidityHours?: number;

  /// All four levels, when the targets change.
  @IfPresent()
  @IsArray()
  @ArrayMinSize(4)
  @ArrayMaxSize(4)
  @ValidateNested({ each: true })
  @Type(() => DraftLevelDto)
  levels?: DraftLevelDto[];
}

export class ActivateMembershipDto {
  @Equals(true, { message: "confirm must be true." })
  confirm!: boolean;

  @IsUUID()
  simulationId!: string;

  @IsString()
  @Matches(/^[0-9a-f]{64}$/, { message: "rulesFingerprint must be the 64-character fingerprint of the simulated rules." })
  rulesFingerprint!: string;
}

export class DisableMembershipDto {
  @Equals(true, { message: "confirm must be true." })
  confirm!: boolean;

  @IsOptional()
  @Transform(trim)
  @IsString()
  @MaxLength(500)
  reason?: string;
}

export class UpdateLevelDisplayDto {
  @Transform(trim)
  @IsString()
  @MinLength(2)
  @MaxLength(40)
  nameAr!: string;
}

export class CreateBenefitDto {
  @Transform(trim)
  @IsString()
  @MinLength(2)
  @MaxLength(200)
  textAr!: string;

  @IfPresent()
  @IsInt()
  @Min(0)
  @Max(999)
  displayOrder?: number;

  /// Customers only see active (approved) benefits. Defaults to false.
  @IfPresent()
  @IsBoolean()
  isActive?: boolean;
}

export class UpdateBenefitDto {
  @IfPresent()
  @Transform(trim)
  @IsString()
  @MinLength(2)
  @MaxLength(200)
  textAr?: string;

  @IfPresent()
  @IsInt()
  @Min(0)
  @Max(999)
  displayOrder?: number;

  @IfPresent()
  @IsBoolean()
  isActive?: boolean;
}

export class ReviewFraudFlagDto {
  @IsIn(["REVIEWED_OK", "REVIEWED_SUSPICIOUS"])
  status!: "REVIEWED_OK" | "REVIEWED_SUSPICIOUS";

  @IsOptional()
  @Transform(trim)
  @IsString()
  @MaxLength(500)
  note?: string;
}

export class ListQueryDto {
  @IsOptional()
  @Transform(({ value }) => Number(value))
  @IsInt()
  @Min(1)
  @Max(100)
  limit = 50;

  @IsOptional()
  @IsIn(["OPEN", "REVIEWED_OK", "REVIEWED_SUSPICIOUS"])
  status?: "OPEN" | "REVIEWED_OK" | "REVIEWED_SUSPICIOUS";

  @IsOptional()
  @IsString()
  @MaxLength(60)
  action?: string;
}
