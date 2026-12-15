import { Injectable } from "@nestjs/common";
import { InsightSettings } from "@prisma/client";
import { Transform } from "class-transformer";
import { IsInt, IsOptional, Max, Min, ValidateIf } from "class-validator";
import { PrismaService } from "../prisma/prisma.service";

/** The thresholds the owner can change; defaults are the approved proposal. */
export interface InsightThresholds {
  evaluationDays: number;
  highFrequencyMinPurchases: number;
  declineMinPreviousPurchases: number;
  declineDropPercent: number;
  duplicateWindowMinutes: number;
  /** Null: the large purchase alert is off. */
  largePurchaseSyp: number | null;
  burstCount: number;
  burstWindowMinutes: number;
  conversionWindowDays: number;
}

export const DEFAULT_THRESHOLDS: InsightThresholds = {
  evaluationDays: 90,
  highFrequencyMinPurchases: 4,
  declineMinPreviousPurchases: 2,
  declineDropPercent: 50,
  duplicateWindowMinutes: 10,
  largePurchaseSyp: null,
  burstCount: 5,
  burstWindowMinutes: 60,
  conversionWindowDays: 7,
};

export class UpdateInsightSettingsDto {
  @IsOptional() @IsInt() @Min(7) @Max(730) evaluationDays?: number;
  @IsOptional() @IsInt() @Min(2) @Max(1000) highFrequencyMinPurchases?: number;
  @IsOptional() @IsInt() @Min(1) @Max(1000) declineMinPreviousPurchases?: number;
  @IsOptional() @IsInt() @Min(1) @Max(100) declineDropPercent?: number;
  @IsOptional() @IsInt() @Min(1) @Max(1440) duplicateWindowMinutes?: number;
  /** Send null to switch the large purchase alert off. */
  @IsOptional()
  @ValidateIf((_, v) => v !== null)
  @Transform(({ value }) => (value === null ? null : Number(value)))
  @IsInt()
  @Min(1)
  @Max(1_000_000_000_000)
  largePurchaseSyp?: number | null;
  @IsOptional() @IsInt() @Min(2) @Max(1000) burstCount?: number;
  @IsOptional() @IsInt() @Min(1) @Max(10080) burstWindowMinutes?: number;
  @IsOptional() @IsInt() @Min(1) @Max(90) conversionWindowDays?: number;
}

@Injectable()
export class InsightSettingsService {
  constructor(private readonly prisma: PrismaService) {}

  async get(): Promise<InsightThresholds> {
    const row = await this.prisma.insightSettings.findUnique({ where: { id: 1 } });
    return row ? present(row) : { ...DEFAULT_THRESHOLDS };
  }

  async update(dto: UpdateInsightSettingsDto): Promise<InsightThresholds> {
    const data = {
      ...dto,
      ...(dto.largePurchaseSyp !== undefined
        ? { largePurchaseSyp: dto.largePurchaseSyp === null ? null : BigInt(dto.largePurchaseSyp) }
        : {}),
    };
    const row = await this.prisma.insightSettings.upsert({
      where: { id: 1 },
      create: { id: 1, ...data },
      update: data,
    });
    return present(row);
  }
}

function present(row: InsightSettings): InsightThresholds {
  return {
    evaluationDays: row.evaluationDays,
    highFrequencyMinPurchases: row.highFrequencyMinPurchases,
    declineMinPreviousPurchases: row.declineMinPreviousPurchases,
    declineDropPercent: row.declineDropPercent,
    duplicateWindowMinutes: row.duplicateWindowMinutes,
    largePurchaseSyp: row.largePurchaseSyp === null ? null : Number(row.largePurchaseSyp),
    burstCount: row.burstCount,
    burstWindowMinutes: row.burstWindowMinutes,
    conversionWindowDays: row.conversionWindowDays,
  };
}
