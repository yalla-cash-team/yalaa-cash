import { Transform } from "class-transformer";
import {
  IsBoolean,
  IsOptional,
  IsString,
  IsUUID,
  MaxLength,
  MinLength,
  Validate,
  ValidationArguments,
  ValidatorConstraint,
  ValidatorConstraintInterface,
} from "class-validator";
import { combinedTemplateProblem } from "../combined-template";

/// Notification and banner texts are single-line: line breaks and repeated
/// spaces from a copied text become one space.
const text = ({ value }: { value: unknown }) =>
  typeof value === "string" ? value.replace(/\s+/g, " ").trim() : value;

export class UpdateProximityBannerDto {
  @IsBoolean()
  isActive!: boolean;

  @Transform(text)
  @IsString()
  @MinLength(2)
  @MaxLength(60)
  title!: string;

  @Transform(text)
  @IsString()
  @MinLength(2)
  @MaxLength(120)
  description!: string;

  @Transform(text)
  @IsString()
  @MinLength(2)
  @MaxLength(20)
  buttonLabel!: string;
}

@ValidatorConstraint({ name: "combinedTemplate" })
class CombinedTemplateConstraint implements ValidatorConstraintInterface {
  validate(_: unknown, args: ValidationArguments) {
    const { title, body } = args.object as UpdateProximityCombinedDto;
    return (
      typeof title !== "string" ||
      typeof body !== "string" ||
      combinedTemplateProblem(title, body) === null
    );
  }

  defaultMessage(args: ValidationArguments) {
    const { title, body } = args.object as UpdateProximityCombinedDto;
    return combinedTemplateProblem(title, body) ?? "Invalid template.";
  }
}

/// The notification for several stores at once. Same limits as one store's.
export class UpdateProximityCombinedDto {
  @Transform(text)
  @IsString()
  @MinLength(2)
  @MaxLength(80)
  title!: string;

  @Transform(text)
  @IsString()
  @MinLength(2)
  @MaxLength(240)
  @Validate(CombinedTemplateConstraint)
  body!: string;
}

export class UpdateStoreProximityAlertDto {
  @IsBoolean()
  isEnabled!: boolean;

  @Transform(text)
  @IsString()
  @MinLength(2)
  @MaxLength(80)
  title!: string;

  @Transform(text)
  @IsString()
  @MinLength(2)
  @MaxLength(240)
  body!: string;

  /// Set when the text is about this offer of the same store: the alert then
  /// pauses by itself while the offer is not visible. Null = a general text.
  @IsOptional()
  @IsUUID()
  offerId?: string | null;
}
