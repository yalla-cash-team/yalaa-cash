import { Injectable } from "@nestjs/common";
import { LoyaltyLevel, LoyaltyProgram, Prisma } from "@prisma/client";
import { PrismaService } from "../prisma/prisma.service";
import {
  APPROVED_REFERENCE_VALUE_SYP,
  DEFAULT_LEVEL_NAMES_AR,
  INITIAL_LEVEL_RULES,
  isLevelKey,
  LevelRule,
  MembershipRules,
} from "./membership-rules";

export interface ProgramSnapshot {
  program: LoyaltyProgram;
  levels: LoyaltyLevel[];
  rules: MembershipRules;
}

/// Loads the single program row (id = 1) and the four levels, creating them
/// on first use: program switched OFF, with the approved B and levels
/// (the initial targets). Short in-process cache; every admin
/// write calls invalidate().
@Injectable()
export class MembershipProgramService {
  static readonly CACHE_MS = 15_000;
  private cache: { at: number; value: ProgramSnapshot } | null = null;
  private readonly changeListeners: Array<() => void> = [];

  constructor(private readonly prisma: PrismaService) {}

  /// Called after every admin change made through this instance.
  onChange(listener: () => void): void {
    this.changeListeners.push(listener);
  }

  invalidate(): void {
    this.cache = null;
    for (const listener of this.changeListeners) listener();
  }

  async snapshot(options: { fresh?: boolean } = {}): Promise<ProgramSnapshot> {
    const now = Date.now();
    if (!options.fresh && this.cache && now - this.cache.at < MembershipProgramService.CACHE_MS) {
      return this.cache.value;
    }
    const program = await this.ensureProgram();
    const levels = await this.ensureLevels();
    const value = { program, levels, rules: toRules(program, levels) };
    this.cache = { at: now, value };
    return value;
  }

  private async ensureProgram(): Promise<LoyaltyProgram> {
    const existing = await this.prisma.loyaltyProgram.findUnique({ where: { id: 1 } });
    if (existing) return existing;
    try {
      return await this.prisma.loyaltyProgram.create({
        data: { id: 1, isEnabled: false, referenceValueSyp: APPROVED_REFERENCE_VALUE_SYP },
      });
    } catch (error) {
      if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === "P2002") {
        return this.prisma.loyaltyProgram.findUniqueOrThrow({ where: { id: 1 } });
      }
      throw error;
    }
  }

  private async ensureLevels(): Promise<LoyaltyLevel[]> {
    let levels = await this.prisma.loyaltyLevel.findMany({ orderBy: { rank: "asc" } });
    if (levels.length < INITIAL_LEVEL_RULES.length) {
      await this.prisma.loyaltyLevel.createMany({
        data: INITIAL_LEVEL_RULES.map((l) => ({
          key: l.key,
          rank: l.rank,
          nameAr: DEFAULT_LEVEL_NAMES_AR[l.key],
          minPurchaseCount: l.minPurchaseCount,
          minActiveWeeks: l.minActiveWeeks,
          valueMultiplier: l.valueMultiplier,
        })),
        skipDuplicates: true,
      });
      levels = await this.prisma.loyaltyLevel.findMany({ orderBy: { rank: "asc" } });
    }
    return levels;
  }
}

export function toRules(program: LoyaltyProgram, levels: readonly LoyaltyLevel[]): MembershipRules {
  return {
    windowDays: program.windowDays,
    activityBlockDays: program.activityBlockDays,
    eligibleAmountAboveSyp: program.eligibleAmountAboveSyp,
    referenceValueSyp: program.referenceValueSyp,
    simulationValidityHours: program.simulationValidityHours,
    levels: levels
      .filter((l) => isLevelKey(l.key))
      .map(
        (l): LevelRule => ({
          key: l.key as LevelRule["key"],
          rank: l.rank,
          minPurchaseCount: l.minPurchaseCount,
          minActiveWeeks: l.minActiveWeeks,
          valueMultiplier: l.valueMultiplier,
        }),
      )
      .sort((a, b) => a.rank - b.rank),
  };
}

/// The program is live for customers only when switched on AND complete.
export function isProgramLive(snapshot: ProgramSnapshot): boolean {
  const { program } = snapshot;
  return program.isEnabled && program.referenceValueSyp !== null;
}
