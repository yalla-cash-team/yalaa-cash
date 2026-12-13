import { Transform } from "class-transformer";
import { IsBoolean, IsOptional } from "class-validator";

export class DeleteCustomerQueryDto {
  /** The admin confirms the customer was told remaining points can no longer be used. */
  @Transform(({ value }) => value === true || value === "true")
  @IsOptional()
  @IsBoolean()
  confirmBalance?: boolean;
}
