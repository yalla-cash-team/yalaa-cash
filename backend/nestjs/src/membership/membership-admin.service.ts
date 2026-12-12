import {
  BadRequestException,
  ConflictException,
  Injectable,
  NotFoundException,
} from "@nestjs/common";
import { LoyaltyRuleChange, LoyaltyRuleChangeStatus, Prisma } from "@prisma/client";
import { randomUUID } from "node:crypto";
import { businessDateOf } from "../offers/offer-dates";
import { PrismaService } from "../prisma/prisma.service";
import {
  ActivateMembershipDto,
  CreateBenefitDto,
  CreateMembershipDraftDto,
  DisableMembershipDto,
  ListQueryDto,
  ReviewFraudFlagDto,
  UpdateBenefitDto,
  UpdateLevelDisplayDto,
} from "./dto/membership.dto";
import { computeMetrics, evaluationWindow, isEligibleAmount, levelFor } from "./membership-evaluator";
import { detectFraudFlags, FRAUD_HEURISTICS } from "./membership-fraud";
import { isProgramLive, MembershipProgramService, ProgramSnapshot } from "./membership-program.service";
import { referenceValueStats } from "./membership-reference-stats";
import {
  INITIAL_LEVEL_RULES,
  isLevelKey,
  LEVEL_KEYS,
  MembershipRules,
  MembershipRulesJson,
  rulesFingerprint,
  rulesFromJson,
  rulesToJson,
  validateRules,
} from "./membership-rules";
import { groupByCustomer, simulateRules, SimulationSummary } from "./membership-simulation";
import { membershipStart } from "./membership-start";

const OPEN_CHANGE: LoyaltyRuleChangeStatus[] = ["DRAFT", "SIMULATED"];
export const FRAUD_SCAN_DAYS = 7;
const DAY_MS = 86_400_000;

/// Admin side of the membership program. Live rules change ONLY through
/// draft -> simulate -> explicit approval (confirm + simulationId +
/// fingerprint) -> activate. Every action is written to LoyaltyAuditLog.
/// Nothing here writes LoyaltyTransaction, points, wallet, commission or
/// settlement data.
@Injectable()
export class MembershipAdminService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly program: MembershipProgramService,
  ) {}

  // ---------------------------------------------------------------- config

  async config() {
    const snapshot = await this.program.snapshot({ fresh: true });
    const [benefits, openChanges, distribution] = await Promise.all([
      this.prisma.loyaltyBenefit.findMany({ orderBy: [{ levelKey: "asc" }, { displayOrder: "asc" }] }),
      this.prisma.loyaltyRuleChange.findMany({
        where: { status: { in: OPEN_CHANGE } },
        orderBy: { createdAt: "desc" },
        take: 20,
      }),
      this.prisma.customerLoyaltyStatus.groupBy({
        by: ["levelKey"],
        where: { rulesVersion: snapshot.program.rulesVersion },
        _count: { _all: true },
      }),
    ]);
    return {
      program: this.presentProgram(snapshot),
      live: isProgramLive(snapshot),
      activationBlockers: validateRules(snapshot.rules, { requireComplete: true }),
      levels: snapshot.levels.map((l) => ({
        key: l.key,
        rank: l.rank,
        nameAr: l.nameAr,
        minPurchaseCount: l.minPurchaseCount,
        minActiveWeeks: l.minActiveWeeks,
        valueMultiplier: l.valueMultiplier,
        minPurchaseValueSyp:
          snapshot.program.referenceValueSyp === null
            ? null
            : (BigInt(l.valueMultiplier) * snapshot.program.referenceValueSyp).toString(),
        benefits: benefits
          .filter((b) => b.levelKey === l.key)
          .map((b) => ({ id: b.id, textAr: b.textAr, displayOrder: b.displayOrder, isActive: b.isActive })),
      })),
      openChanges: openChanges.map((c) => this.presentChange(c)),
      /// Last recorded levels (customers who opened the screen since the
      /// current rules were activated).
      recordedDistribution: Object.fromEntries(
        distribution.map((d) => [d.levelKey ?? "NONE", d._count._all]),
      ),
      fraudHeuristics: Object.fromEntries(
        Object.entries(FRAUD_HEURISTICS).map(([k, v]) => [k, typeof v === "bigint" ? v.toString() : v]),
      ),
    };
  }

  // ---------------------------------------------------------------- changes

  async createDraft(actorId: string, dto: CreateMembershipDraftDto) {
    const snapshot = await this.program.snapshot({ fresh: true });
    const proposed = this.mergeDraft(snapshot.rules, dto);
    const errors = validateRules(proposed, { requireComplete: false });
    if (errors.length) throw new BadRequestException(errors);

    const fingerprint = rulesFingerprint(proposed);
    const change = await this.prisma.loyaltyRuleChange.create({
      data: {
        status: "DRAFT",
        baseRulesVersion: snapshot.program.rulesVersion,
        proposedRules: rulesToJson(proposed) as unknown as Prisma.InputJsonValue,
        rulesFingerprint: fingerprint,
        createdByUserId: actorId,
      },
    });
    await this.audit(actorId, "DRAFT_CREATED", {
      changeId: change.id,
      baseRulesVersion: change.baseRulesVersion,
      currentRules: rulesToJson(snapshot.rules),
      proposedRules: rulesToJson(proposed),
      rulesFingerprint: fingerprint,
    });
    return {
      ...this.presentChange(change),
      activationBlockers: validateRules(proposed, { requireComplete: true }),
    };
  }

  async simulate(actorId: string, changeId: string, now = new Date()) {
    const change = await this.findChange(changeId);
    if (!OPEN_CHANGE.includes(change.status)) {
      throw new ConflictException(`A ${change.status} change cannot be simulated.`);
    }
    const snapshot = await this.program.snapshot({ fresh: true });
    if (change.baseRulesVersion !== snapshot.program.rulesVersion) {
      throw new ConflictException("The live rules changed after this draft was created. Create a new draft.");
    }
    const proposed = rulesFromJson(change.proposedRules as unknown as MembershipRulesJson);
    const errors = validateRules(proposed, { requireComplete: true });
    if (errors.length) throw new BadRequestException(errors);

    const summary = await this.runSimulation(snapshot, proposed, now);
    const simulationId = randomUUID();
    const updated = await this.prisma.loyaltyRuleChange.update({
      where: { id: change.id },
      data: {
        status: "SIMULATED",
        simulationId,
        simulationResult: summary as unknown as Prisma.InputJsonValue,
        simulatedAt: now,
      },
    });
    await this.audit(actorId, "SIMULATED", {
      changeId: change.id,
      simulationId,
      rulesFingerprint: change.rulesFingerprint,
      result: summary,
    });
    return {
      ...this.presentChange(updated),
      simulationExpiresAt: new Date(now.getTime() + snapshot.program.simulationValidityHours * 3_600_000).toISOString(),
    };
  }

  async activate(actorId: string, changeId: string, dto: ActivateMembershipDto, now = new Date()) {
    const change = await this.findChange(changeId);
    if (change.status !== "SIMULATED" || !change.simulationId || !change.simulatedAt) {
      throw new ConflictException("Only a simulated change can be activated. Run the simulation first.");
    }
    if (dto.confirm !== true) throw new BadRequestException("confirm must be true.");
    if (dto.simulationId !== change.simulationId) {
      throw new ConflictException("simulationId does not match the latest simulation of this change.");
    }
    const proposed = rulesFromJson(change.proposedRules as unknown as MembershipRulesJson);
    const fingerprint = rulesFingerprint(proposed);
    if (dto.rulesFingerprint !== change.rulesFingerprint || fingerprint !== change.rulesFingerprint) {
      throw new ConflictException("rulesFingerprint does not match the simulated rules.");
    }
    const snapshot = await this.program.snapshot({ fresh: true });
    const validityMs = snapshot.program.simulationValidityHours * 3_600_000;
    if (now.getTime() - change.simulatedAt.getTime() > validityMs) {
      throw new ConflictException("The simulation has expired. Simulate again before activating.");
    }
    if (change.baseRulesVersion !== snapshot.program.rulesVersion) {
      throw new ConflictException("The live rules changed after this draft was created. Create a new draft.");
    }
    const errors = validateRules(proposed, { requireComplete: true });
    if (errors.length) throw new BadRequestException(errors);

    const previous = snapshot.rules;
    const newVersion = snapshot.program.rulesVersion + 1;
    await this.prisma.$transaction(async (tx) => {
      const program = await tx.loyaltyProgram.updateMany({
        where: { id: 1, rulesVersion: change.baseRulesVersion },
        data: {
          isEnabled: true,
          windowDays: proposed.windowDays,
          activityBlockDays: proposed.activityBlockDays,
          eligibleAmountAboveSyp: proposed.eligibleAmountAboveSyp,
          referenceValueSyp: proposed.referenceValueSyp,
          simulationValidityHours: proposed.simulationValidityHours,
          rulesVersion: newVersion,
          rulesFingerprint: fingerprint,
          activatedAt: now,
          updatedByUserId: actorId,
        },
      });
      if (program.count !== 1) throw new ConflictException("The live rules changed. Create a new draft.");
      for (const level of proposed.levels) {
        await tx.loyaltyLevel.update({
          where: { key: level.key },
          data: {
            minPurchaseCount: level.minPurchaseCount,
            minActiveWeeks: level.minActiveWeeks,
            valueMultiplier: level.valueMultiplier,
          },
        });
      }
      const marked = await tx.loyaltyRuleChange.updateMany({
        where: { id: change.id, status: "SIMULATED", simulationId: change.simulationId },
        data: { status: "ACTIVATED", approvedByUserId: actorId, activatedAt: now },
      });
      if (marked.count !== 1) throw new ConflictException("This change was modified concurrently.");
      await tx.loyaltyAuditLog.create({
        data: {
          actorUserId: actorId,
          action: "ACTIVATED",
          details: {
            changeId: change.id,
            simulationId: change.simulationId,
            rulesFingerprint: fingerprint,
            previousRulesVersion: snapshot.program.rulesVersion,
            newRulesVersion: newVersion,
            previousEligibleAmountAboveSyp: previous.eligibleAmountAboveSyp.toString(),
            newEligibleAmountAboveSyp: proposed.eligibleAmountAboveSyp.toString(),
            previousRules: rulesToJson(previous),
            newRules: rulesToJson(proposed),
            simulationResult: change.simulationResult,
            simulatedAt: change.simulatedAt!.toISOString(),
            activatedAt: now.toISOString(),
          } as unknown as Prisma.InputJsonValue,
        },
      });
    });
    this.program.invalidate();
    return { activated: true, rulesVersion: newVersion, rulesFingerprint: fingerprint, activatedAt: now.toISOString() };
  }

  async discard(actorId: string, changeId: string, now = new Date()) {
    const change = await this.findChange(changeId);
    if (!OPEN_CHANGE.includes(change.status)) {
      throw new ConflictException(`A ${change.status} change cannot be discarded.`);
    }
    const updated = await this.prisma.loyaltyRuleChange.update({
      where: { id: change.id },
      data: { status: "DISCARDED", discardedAt: now },
    });
    await this.audit(actorId, "DISCARDED", { changeId: change.id });
    return this.presentChange(updated);
  }

  async disable(actorId: string, dto: DisableMembershipDto) {
    const snapshot = await this.program.snapshot({ fresh: true });
    await this.prisma.loyaltyProgram.update({
      where: { id: 1 },
      data: { isEnabled: false, updatedByUserId: actorId },
    });
    this.program.invalidate();
    await this.audit(actorId, "DISABLED", {
      wasEnabled: snapshot.program.isEnabled,
      rulesVersion: snapshot.program.rulesVersion,
      reason: dto.reason ?? null,
    });
    return { enabled: false };
  }

  // ------------------------------------------------- display-only settings

  async updateLevelDisplay(actorId: string, key: string, dto: UpdateLevelDisplayDto) {
    if (!isLevelKey(key)) throw new NotFoundException("Unknown level.");
    await this.program.snapshot({ fresh: true });
    const before = await this.prisma.loyaltyLevel.findUniqueOrThrow({ where: { key } });
    const updated = await this.prisma.loyaltyLevel.update({ where: { key }, data: { nameAr: dto.nameAr } });
    this.program.invalidate();
    await this.audit(actorId, "LEVEL_NAME_UPDATED", { key, before: before.nameAr, after: updated.nameAr });
    return { key: updated.key, rank: updated.rank, nameAr: updated.nameAr };
  }

  async createBenefit(actorId: string, key: string, dto: CreateBenefitDto) {
    if (!isLevelKey(key)) throw new NotFoundException("Unknown level.");
    await this.program.snapshot({ fresh: true });
    const benefit = await this.prisma.loyaltyBenefit.create({
      data: { levelKey: key, textAr: dto.textAr, displayOrder: dto.displayOrder ?? 0, isActive: dto.isActive ?? false },
    });
    await this.audit(actorId, "BENEFIT_CREATED", { benefitId: benefit.id, levelKey: key, textAr: benefit.textAr, isActive: benefit.isActive });
    return benefit;
  }

  async updateBenefit(actorId: string, id: string, dto: UpdateBenefitDto) {
    const before = await this.prisma.loyaltyBenefit.findUnique({ where: { id } });
    if (!before) throw new NotFoundException("Benefit not found.");
    const after = await this.prisma.loyaltyBenefit.update({ where: { id }, data: dto });
    await this.audit(actorId, "BENEFIT_UPDATED", {
      benefitId: id,
      before: { textAr: before.textAr, displayOrder: before.displayOrder, isActive: before.isActive },
      after: { textAr: after.textAr, displayOrder: after.displayOrder, isActive: after.isActive },
    });
    return after;
  }

  async deleteBenefit(actorId: string, id: string) {
    const before = await this.prisma.loyaltyBenefit.findUnique({ where: { id } });
    if (!before) throw new NotFoundException("Benefit not found.");
    await this.prisma.loyaltyBenefit.delete({ where: { id } });
    await this.audit(actorId, "BENEFIT_DELETED", { benefitId: id, levelKey: before.levelKey, textAr: before.textAr });
    return { id, deleted: true };
  }

  // ---------------------------------------------------------- inspection

  async customerDetails(customerId: string, now = new Date()) {
    const customer = await this.prisma.customerProfile.findUnique({
      where: { userId: customerId },
      select: { userId: true, name: true },
    });
    if (!customer) throw new NotFoundException("Customer not found.");
    const snapshot = await this.program.snapshot({ fresh: true });
    const { rules } = snapshot;
    const { startedAt } = await membershipStart(this.prisma, customerId, rules.eligibleAmountAboveSyp);
    const window = evaluationWindow(rules, now, startedAt);
    const rows = await this.prisma.loyaltyTransaction.findMany({
      where: { customerId, createdAt: { gte: window.windowStartAt, lte: now } },
      orderBy: { createdAt: "desc" },
      take: 501,
      select: { id: true, amountSyp: true, createdAt: true, store: { select: { id: true, name: true } } },
    });
    const truncated = rows.length > 500;
    const invoices = rows.slice(0, 500).map((row) => ({
      id: row.id,
      storeId: row.store.id,
      storeName: row.store.name,
      amountSyp: Number(row.amountSyp),
      createdAt: row.createdAt.toISOString(),
      status:
        row.createdAt < window.effectiveStartAt
          ? "BEFORE_START"
          : isEligibleAmount(row.amountSyp, rules.eligibleAmountAboveSyp)
            ? "COUNTED"
            : "BELOW_THRESHOLD",
    }));
    const metrics = computeMetrics(rows, rules, window);
    const level = rules.referenceValueSyp === null ? null : levelFor(metrics, rules)?.key ?? null;
    const [stored, history, flags] = await Promise.all([
      this.prisma.customerLoyaltyStatus.findUnique({ where: { customerId } }),
      this.prisma.loyaltyLevelHistory.findMany({ where: { customerId }, orderBy: { createdAt: "desc" }, take: 50 }),
      this.prisma.loyaltyFraudFlag.findMany({ where: { customerId }, orderBy: { createdAt: "desc" }, take: 50 }),
    ]);
    return {
      customer: { id: customer.userId, name: customer.name },
      programLive: isProgramLive(snapshot),
      rulesVersion: snapshot.program.rulesVersion,
      membershipStartDate: startedAt ? businessDateOf(startedAt) : null,
      window: {
        startDate: window.startDate,
        endDate: window.endDate,
        countsFrom: window.effectiveStartAt.toISOString(),
      },
      eligibleAmountAboveSyp: rules.eligibleAmountAboveSyp.toString(),
      computedLevel: level,
      levelNote: rules.referenceValueSyp === null ? "B (referenceValueSyp) is not set; levels cannot be computed." : null,
      metrics: { ...metrics, purchaseValueSyp: metrics.purchaseValueSyp.toString() },
      invoices,
      invoicesTruncated: truncated,
      storedStatus: stored
        ? { ...stored, purchaseValueSyp: stored.purchaseValueSyp.toString() }
        : null,
      history: history.map((h) => ({ ...h, purchaseValueSyp: h.purchaseValueSyp.toString() })),
      fraudFlags: flags,
    };
  }

  async auditLogs(query: ListQueryDto) {
    return this.prisma.loyaltyAuditLog.findMany({
      where: query.action ? { action: query.action } : {},
      orderBy: { createdAt: "desc" },
      take: query.limit,
    });
  }

  async fraudFlags(query: ListQueryDto) {
    return this.prisma.loyaltyFraudFlag.findMany({
      where: query.status ? { status: query.status } : {},
      orderBy: { createdAt: "desc" },
      take: query.limit,
    });
  }

  async reviewFraudFlag(actorId: string, id: string, dto: ReviewFraudFlagDto, now = new Date()) {
    const flag = await this.prisma.loyaltyFraudFlag.findUnique({ where: { id } });
    if (!flag) throw new NotFoundException("Flag not found.");
    const updated = await this.prisma.loyaltyFraudFlag.update({
      where: { id },
      data: { status: dto.status, reviewNote: dto.note ?? null, reviewedByUserId: actorId, reviewedAt: now },
    });
    await this.audit(actorId, "FRAUD_FLAG_REVIEWED", {
      flagId: id,
      ruleKey: flag.ruleKey,
      previousStatus: flag.status,
      status: dto.status,
    });
    return updated;
  }

  /// Informational scan of the last FRAUD_SCAN_DAYS days. Writes flags only.
  async scanFraud(actorId: string, now = new Date()) {
    const snapshot = await this.program.snapshot({ fresh: true });
    const since = new Date(now.getTime() - FRAUD_SCAN_DAYS * DAY_MS);
    const transactions = await this.prisma.loyaltyTransaction.findMany({
      where: { createdAt: { gte: since, lte: now } },
      select: { id: true, customerId: true, storeId: true, merchantAccountId: true, amountSyp: true, createdAt: true },
    });
    const candidates = detectFraudFlags(transactions, snapshot.rules.eligibleAmountAboveSyp);
    const created = candidates.length
      ? await this.prisma.loyaltyFraudFlag.createMany({
          data: candidates.map((c) => ({ ...c, details: c.details as Prisma.InputJsonValue })),
          skipDuplicates: true,
        })
      : { count: 0 };
    await this.audit(actorId, "FRAUD_SCAN", {
      days: FRAUD_SCAN_DAYS,
      scannedInvoices: transactions.length,
      candidates: candidates.length,
      newFlags: created.count,
    });
    return { scannedInvoices: transactions.length, candidates: candidates.length, newFlags: created.count };
  }

  /// Anonymized statistics and a recommended B over the last windowDays.
  async referenceStats(now = new Date()) {
    const snapshot = await this.program.snapshot({ fresh: true });
    const rules: MembershipRules = snapshot.rules;
    const window = evaluationWindow(rules, now);
    const purchases = await this.prisma.loyaltyTransaction.findMany({
      where: { createdAt: { gte: window.windowStartAt, lte: now } },
      select: { customerId: true, amountSyp: true, createdAt: true },
    });
    return referenceValueStats({ purchases, rules, now });
  }

  // ------------------------------------------------------------- helpers

  private async runSimulation(snapshot: ProgramSnapshot, proposed: MembershipRules, now: Date): Promise<SimulationSummary> {
    const before = isProgramLive(snapshot) ? snapshot.rules : null;
    const windows = [evaluationWindow(proposed, now).windowStartAt];
    if (before) windows.push(evaluationWindow(before, now).windowStartAt);
    const since = new Date(Math.min(...windows.map((d) => d.getTime())));
    const [rows, totalCustomers, starts] = await Promise.all([
      this.prisma.loyaltyTransaction.findMany({
        where: { createdAt: { gte: since, lte: now } },
        select: { customerId: true, amountSyp: true, createdAt: true },
      }),
      this.prisma.customerProfile.count(),
      this.prisma.customerMembershipStart.findMany({ select: { customerId: true, startedAt: true } }),
    ]);
    const startOf = new Map(starts.map((s) => [s.customerId, s.startedAt]));
    const customers = groupByCustomer(rows).map((c) => ({ ...c, membershipStartAt: startOf.get(c.customerId) ?? null }));
    return simulateRules({ customers, totalCustomers, before, after: proposed, now });
  }

  private mergeDraft(live: MembershipRules, dto: CreateMembershipDraftDto): MembershipRules {
    let levels = live.levels;
    if (dto.levels) {
      const keys = new Set(dto.levels.map((l) => l.key));
      if (keys.size !== LEVEL_KEYS.length) throw new BadRequestException("levels must contain each level exactly once.");
      levels = INITIAL_LEVEL_RULES.map((initial) => {
        const level = dto.levels!.find((l) => l.key === initial.key)!;
        return {
          key: initial.key,
          rank: initial.rank,
          minPurchaseCount: level.minPurchaseCount,
          minActiveWeeks: level.minActiveWeeks,
          valueMultiplier: level.valueMultiplier,
        };
      });
    }
    return {
      windowDays: dto.windowDays ?? live.windowDays,
      activityBlockDays: dto.activityBlockDays ?? live.activityBlockDays,
      eligibleAmountAboveSyp:
        dto.eligibleAmountAboveSyp !== undefined ? BigInt(dto.eligibleAmountAboveSyp) : live.eligibleAmountAboveSyp,
      referenceValueSyp: dto.referenceValueSyp !== undefined ? BigInt(dto.referenceValueSyp) : live.referenceValueSyp,
      simulationValidityHours: dto.simulationValidityHours ?? live.simulationValidityHours,
      levels,
    };
  }

  private async findChange(id: string): Promise<LoyaltyRuleChange> {
    const change = await this.prisma.loyaltyRuleChange.findUnique({ where: { id } });
    if (!change) throw new NotFoundException("Rules change not found.");
    return change;
  }

  private presentProgram({ program }: ProgramSnapshot) {
    return {
      isEnabled: program.isEnabled,
      windowDays: program.windowDays,
      activityBlockDays: program.activityBlockDays,
      eligibleAmountAboveSyp: program.eligibleAmountAboveSyp.toString(),
      referenceValueSyp: program.referenceValueSyp?.toString() ?? null,
      simulationValidityHours: program.simulationValidityHours,
      rulesVersion: program.rulesVersion,
      rulesFingerprint: program.rulesFingerprint,
      activatedAt: program.activatedAt?.toISOString() ?? null,
    };
  }

  private presentChange(change: LoyaltyRuleChange) {
    return {
      id: change.id,
      status: change.status,
      baseRulesVersion: change.baseRulesVersion,
      proposedRules: change.proposedRules,
      rulesFingerprint: change.rulesFingerprint,
      simulationId: change.simulationId,
      simulationResult: change.simulationResult,
      simulatedAt: change.simulatedAt?.toISOString() ?? null,
      createdByUserId: change.createdByUserId,
      approvedByUserId: change.approvedByUserId,
      activatedAt: change.activatedAt?.toISOString() ?? null,
      discardedAt: change.discardedAt?.toISOString() ?? null,
      createdAt: change.createdAt.toISOString(),
    };
  }

  private async audit(actorUserId: string, action: string, details: unknown) {
    await this.prisma.loyaltyAuditLog.create({
      data: { actorUserId, action, details: details as Prisma.InputJsonValue },
    });
  }
}
