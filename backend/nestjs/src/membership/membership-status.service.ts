import { Injectable } from "@nestjs/common";
import { CustomerLoyaltyStatus, LoyaltyLevel, Prisma } from "@prisma/client";
import { businessDateOf } from "../offers/offer-dates";
import { PrismaService } from "../prisma/prisma.service";
import { evaluateMembership, evaluationWindow, LevelProgress, MembershipEvaluation } from "./membership-evaluator";
import { isProgramLive, MembershipProgramService, ProgramSnapshot } from "./membership-program.service";
import { activityBlockCount, LevelRule, requiredValueSyp } from "./membership-rules";
import { ensureMembershipStart, membershipStart } from "./membership-start";

export interface CustomerLevelView {
  key: string;
  rank: number;
  nameAr: string;
}

export interface CustomerMembershipStatus {
  enabled: true;
  rulesVersion: number;
  evaluatedAt: string;
  /// Damascus date of the customer's first eligible invoice; null until then.
  membershipStartDate: string | null;
  currentLevel: (CustomerLevelView & { benefits: string[] }) | null;
  levelSince: string | null;
  nextLevel: CustomerLevelView | null;
  progress: LevelProgress | null;
  metrics: { purchaseCount: number; purchaseValueSyp: number; activeWeeks: number; ignoredSmallInvoices: number };
  window: {
    startDate: string;
    endDate: string;
    windowDays: number;
    activityBlockDays: number;
    activityBlockCount: number;
    countsFrom: string;
  };
  eligibleAmountAboveSyp: number;
  oldestEligibleLeavesAt: string | null;
  daysUntilOldestEligibleLeaves: number | null;
}

export type MembershipDisabled = { enabled: false };

/// Customer-facing membership. Always recomputed live from the customer's own
/// LoyaltyTransaction rows (read-only). The stored status/history is written
/// only when the level or the rules version changes.
@Injectable()
export class MembershipStatusService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly program: MembershipProgramService,
  ) {}

  async rules(): Promise<MembershipDisabled | Record<string, unknown>> {
    const snapshot = await this.program.snapshot();
    if (!isProgramLive(snapshot)) return { enabled: false };
    const { program, rules } = snapshot;
    const benefits = await this.benefitsByLevel();
    return {
      enabled: true,
      rulesVersion: program.rulesVersion,
      windowDays: rules.windowDays,
      activityBlockDays: rules.activityBlockDays,
      activityBlockCount: activityBlockCount(rules),
      eligibleAmountAboveSyp: Number(rules.eligibleAmountAboveSyp),
      levels: rules.levels.map((l) => ({
        ...this.levelView(snapshot.levels, l),
        minPurchaseCount: l.minPurchaseCount,
        minActiveWeeks: l.minActiveWeeks,
        minPurchaseValueSyp: Number(requiredValueSyp(l, program.referenceValueSyp!)),
        benefits: benefits.get(l.key) ?? [],
      })),
    };
  }

  async status(customerId: string, now = new Date()): Promise<MembershipDisabled | CustomerMembershipStatus> {
    const snapshot = await this.program.snapshot();
    if (!isProgramLive(snapshot)) return { enabled: false };
    const { evaluation, levelSince, membershipStartAt } = await this.sync(customerId, snapshot, now);
    const current = evaluation.currentLevel;
    const benefits = current ? (await this.benefitsByLevel(current.key)).get(current.key) ?? [] : [];
    const { window, metrics } = evaluation;
    return {
      enabled: true,
      rulesVersion: snapshot.program.rulesVersion,
      evaluatedAt: now.toISOString(),
      membershipStartDate: membershipStartAt ? businessDateOf(membershipStartAt) : null,
      currentLevel: current ? { ...this.levelView(snapshot.levels, current), benefits } : null,
      levelSince: current ? levelSince?.toISOString() ?? null : null,
      nextLevel: evaluation.nextLevel ? this.levelView(snapshot.levels, evaluation.nextLevel) : null,
      progress: evaluation.progress,
      metrics: {
        purchaseCount: metrics.purchaseCount,
        purchaseValueSyp: Number(metrics.purchaseValueSyp),
        activeWeeks: metrics.activeWeeks,
        ignoredSmallInvoices: metrics.ignoredSmallInvoices,
      },
      window: {
        startDate: window.startDate,
        endDate: window.endDate,
        windowDays: window.windowDays,
        activityBlockDays: snapshot.rules.activityBlockDays,
        activityBlockCount: window.activityBlockCount,
        countsFrom: window.effectiveStartAt.toISOString(),
      },
      eligibleAmountAboveSyp: Number(snapshot.rules.eligibleAmountAboveSyp),
      oldestEligibleLeavesAt: evaluation.oldestEligibleLeavesAt?.toISOString() ?? null,
      daysUntilOldestEligibleLeaves: evaluation.daysUntilOldestEligibleLeaves,
    };
  }

  async history(customerId: string, limit = 50) {
    const snapshot = await this.program.snapshot();
    if (!isProgramLive(snapshot)) return { enabled: false, items: [] };
    const rows = await this.prisma.loyaltyLevelHistory.findMany({
      where: { customerId },
      orderBy: { createdAt: "desc" },
      take: Math.min(Math.max(limit, 1), 100),
    });
    const view = (key: string | null) => {
      if (!key) return null;
      const level = snapshot.levels.find((l) => l.key === key);
      return level ? { key: level.key, rank: level.rank, nameAr: level.nameAr } : { key, rank: 0, nameAr: key };
    };
    return {
      enabled: true,
      items: rows.map((row) => {
        const from = view(row.fromLevelKey);
        const to = view(row.toLevelKey);
        return {
          id: row.id,
          fromLevel: from,
          toLevel: to,
          direction: (to?.rank ?? 0) > (from?.rank ?? 0) ? "UP" : "DOWN",
          reason: row.reason,
          createdAt: row.createdAt.toISOString(),
        };
      }),
    };
  }

  /// Live evaluation (also used by the admin customer view and the assistant).
  async evaluate(
    customerId: string,
    snapshot: ProgramSnapshot,
    now: Date,
    membershipStartAt?: Date | null,
  ): Promise<MembershipEvaluation> {
    const { rules } = snapshot;
    const startedAt =
      membershipStartAt !== undefined
        ? membershipStartAt
        : (await membershipStart(this.prisma, customerId, rules.eligibleAmountAboveSyp)).startedAt;
    // The window is recomputed inside the evaluator; this only narrows the
    // read to rows that can matter.
    const probe = evaluationWindow(rules, now, startedAt);
    const purchases = await this.prisma.loyaltyTransaction.findMany({
      where: { customerId, createdAt: { gte: probe.effectiveStartAt, lte: now } },
      select: { amountSyp: true, createdAt: true },
    });
    return evaluateMembership(purchases, rules, now, startedAt);
  }

  /// Evaluates one customer and records any change. Shared by the customer's
  /// own status request and the background synchronization.
  async sync(
    customerId: string,
    snapshot: ProgramSnapshot,
    now: Date,
  ): Promise<{ evaluation: MembershipEvaluation; levelSince: Date | null; membershipStartAt: Date | null }> {
    // The stored row is read BEFORE the purchases. If anyone writes after this
    // read, the compare-and-set fails, so an evaluation made from older
    // purchases can never overwrite a newer result.
    const stored = await this.prisma.customerLoyaltyStatus.findUnique({ where: { customerId } });
    const membershipStartAt = await ensureMembershipStart(this.prisma, customerId, snapshot.rules.eligibleAmountAboveSyp);
    const evaluation = await this.evaluate(customerId, snapshot, now, membershipStartAt);
    const levelSince = await this.recordIfChanged(customerId, stored, evaluation, snapshot.program.rulesVersion, now);
    return { evaluation, levelSince, membershipStartAt };
  }

  /// Compare-and-set: the snapshot row and a history entry are written only
  /// when the level or the rules version differs from what is stored. Returns
  /// the instant the current level started.
  private async recordIfChanged(
    customerId: string,
    stored: CustomerLoyaltyStatus | null,
    evaluation: MembershipEvaluation,
    rulesVersion: number,
    now: Date,
  ): Promise<Date | null> {
    const newKey = evaluation.currentLevel?.key ?? null;
    if (stored && stored.levelKey === newKey && stored.rulesVersion === rulesVersion) {
      return stored.levelSince;
    }
    // A row written under newer rules or for a later instant is more current
    // than this evaluation (e.g. this process still has old rules cached).
    if (stored && (stored.rulesVersion > rulesVersion || stored.computedAt > now)) {
      return stored.levelSince;
    }
    const metrics = {
      purchaseCount: evaluation.metrics.purchaseCount,
      purchaseValueSyp: evaluation.metrics.purchaseValueSyp,
      activeWeeks: evaluation.metrics.activeWeeks,
    };
    const levelChanged = (stored?.levelKey ?? null) !== newKey;
    const levelSince = levelChanged ? (newKey ? now : null) : stored?.levelSince ?? null;
    const data = { levelKey: newKey, levelSince, rulesVersion, computedAt: now, ...metrics };

    try {
      await this.prisma.$transaction(async (tx) => {
        if (stored) {
          const { count } = await tx.customerLoyaltyStatus.updateMany({
            where: {
              customerId,
              levelKey: stored.levelKey,
              rulesVersion: stored.rulesVersion,
              computedAt: stored.computedAt,
            },
            data,
          });
          if (count !== 1) throw new ConcurrentUpdate();
        } else {
          await tx.customerLoyaltyStatus.create({ data: { customerId, ...data } });
        }
        if (levelChanged) {
          await tx.loyaltyLevelHistory.create({
            data: {
              customerId,
              fromLevelKey: stored?.levelKey ?? null,
              toLevelKey: newKey,
              reason: stored && stored.rulesVersion !== rulesVersion ? "RULES_CHANGE" : "EVALUATION",
              rulesVersion,
              ...metrics,
            },
          });
        }
      });
    } catch (error) {
      // Another request recorded the same change first: nothing to do.
      const duplicate = error instanceof Prisma.PrismaClientKnownRequestError && error.code === "P2002";
      if (!(error instanceof ConcurrentUpdate) && !duplicate) throw error;
    }
    return levelSince;
  }

  private levelView(levels: readonly LoyaltyLevel[], rule: LevelRule): CustomerLevelView {
    const level = levels.find((l) => l.key === rule.key);
    return { key: rule.key, rank: rule.rank, nameAr: level?.nameAr ?? rule.key };
  }

  /// Approved (active) benefit texts, display-only.
  private async benefitsByLevel(levelKey?: string): Promise<Map<string, string[]>> {
    const rows = await this.prisma.loyaltyBenefit.findMany({
      where: { isActive: true, ...(levelKey ? { levelKey } : {}) },
      orderBy: [{ levelKey: "asc" }, { displayOrder: "asc" }, { createdAt: "asc" }],
      select: { levelKey: true, textAr: true },
    });
    const map = new Map<string, string[]>();
    for (const row of rows) map.set(row.levelKey, [...(map.get(row.levelKey) ?? []), row.textAr]);
    return map;
  }
}

class ConcurrentUpdate extends Error {}
