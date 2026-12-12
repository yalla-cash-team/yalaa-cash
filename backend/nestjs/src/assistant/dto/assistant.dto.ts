import { Transform } from "class-transformer";
import {
  ArrayMaxSize,
  ArrayMinSize,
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
} from "class-validator";
import { CATEGORY_KEYS, INTENT_KEY_PATTERN, RESOLVER_KEYS } from "../assistant-constants";

const trim = ({ value }: { value: unknown }) => (typeof value === "string" ? value.trim() : value);
const trimEach = ({ value }: { value: unknown }) =>
  Array.isArray(value) ? value.map((v) => (typeof v === "string" ? v.trim() : v)) : value;
const IfPresent = () => ValidateIf((_object, value) => value !== undefined);

export const MAX_QUESTION_LENGTH = 300;

/// A customer question: free text, OR a topic/suggestion tap by intent key.
export class AskAssistantDto {
  @IfPresent()
  @Transform(trim)
  @IsString()
  @MinLength(1)
  @MaxLength(MAX_QUESTION_LENGTH)
  message?: string;

  @IfPresent()
  @IsString()
  @MaxLength(60)
  @Matches(INTENT_KEY_PATTERN)
  intentKey?: string;
}

export class AssistantFeedbackDto {
  @IsUUID()
  queryId!: string;

  @IsBoolean()
  helpful!: boolean;
}

export class CreateAssistantIntentDto {
  @IsString()
  @MaxLength(60)
  @Matches(INTENT_KEY_PATTERN, { message: "key must look like category.topic (lower-case)." })
  key!: string;

  @IsIn(CATEGORY_KEYS)
  category!: string;

  @Transform(trim)
  @IsString()
  @MinLength(2)
  @MaxLength(120)
  titleAr!: string;

  @Transform(trim)
  @IsString()
  @MinLength(2)
  @MaxLength(1000)
  answerAr!: string;

  @IsOptional()
  @IsIn(RESOLVER_KEYS)
  resolver?: string | null;

  @Transform(trimEach)
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(50)
  @IsString({ each: true })
  @MinLength(2, { each: true })
  @MaxLength(200, { each: true })
  phrases!: string[];

  @IfPresent()
  @Transform(trimEach)
  @IsArray()
  @ArrayMaxSize(20)
  @IsString({ each: true })
  @MinLength(2, { each: true })
  @MaxLength(40, { each: true })
  keywords?: string[];

  @IfPresent()
  @IsArray()
  @ArrayMaxSize(5)
  @Matches(INTENT_KEY_PATTERN, { each: true })
  followUpKeys?: string[];

  @IfPresent()
  @IsInt()
  @Min(0)
  @Max(999)
  displayOrder?: number;
}

/// Partial update; the key never changes. Any change returns the intent to
/// DRAFT (it must be approved again before customers see it).
export class UpdateAssistantIntentDto {
  @IfPresent()
  @IsIn(CATEGORY_KEYS)
  category?: string;

  @IfPresent()
  @Transform(trim)
  @IsString()
  @MinLength(2)
  @MaxLength(120)
  titleAr?: string;

  @IfPresent()
  @Transform(trim)
  @IsString()
  @MinLength(2)
  @MaxLength(1000)
  answerAr?: string;

  @IsOptional()
  @IsIn(RESOLVER_KEYS)
  resolver?: string | null;

  @IfPresent()
  @Transform(trimEach)
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(50)
  @IsString({ each: true })
  @MinLength(2, { each: true })
  @MaxLength(200, { each: true })
  phrases?: string[];

  @IfPresent()
  @Transform(trimEach)
  @IsArray()
  @ArrayMaxSize(20)
  @IsString({ each: true })
  @MinLength(2, { each: true })
  @MaxLength(40, { each: true })
  keywords?: string[];

  @IfPresent()
  @IsArray()
  @ArrayMaxSize(5)
  @Matches(INTENT_KEY_PATTERN, { each: true })
  followUpKeys?: string[];

  @IfPresent()
  @IsInt()
  @Min(0)
  @Max(999)
  displayOrder?: number;
}

export class CreateAssistantSynonymDto {
  @Transform(trim)
  @IsString()
  @MinLength(2)
  @MaxLength(40)
  term!: string;

  @Transform(trim)
  @IsString()
  @MinLength(2)
  @MaxLength(40)
  canonical!: string;
}

export class AssistantTestDto {
  @Transform(trim)
  @IsString()
  @MinLength(1)
  @MaxLength(MAX_QUESTION_LENGTH)
  message!: string;

  @IfPresent()
  @IsBoolean()
  includeDrafts?: boolean;
}

export class AssistantListQueryDto {
  @IsOptional()
  @Transform(({ value }) => Number(value))
  @IsInt()
  @Min(1)
  @Max(200)
  limit = 50;

  @IsOptional()
  @IsIn(["ANSWER", "SUGGESTIONS", "FALLBACK"])
  outcome?: string;

  @IsOptional()
  @IsIn(["DRAFT", "APPROVED", "ARCHIVED"])
  status?: "DRAFT" | "APPROVED" | "ARCHIVED";
}
