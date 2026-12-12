import { createHash } from "node:crypto";

/// Membership levels, lowest first. The keys never change; their Arabic names
/// and benefits are configurable.
export const LEVEL_KEYS = ["SILVER", "GOLD", "PLATINUM", "DIAMOND"] as const;
export type LevelKey = (typeof LEVEL_KEYS)[number];

export function isLevelKey(value: unknown): value is LevelKey {
  return typeof value === "string" && (LEVEL_KEYS as readonly string[]).includes(value);
}

export interface LevelRule {
  key: LevelKey;
  /// 1 = lowest (SILVER) ... 4 = highest (DIAMOND).
  rank: number;
  minPurchaseCount: number;
  minActiveWeeks: number;
  /// Required eligible purchase value = valueMultiplier x referenceValueSyp (B).
  valueMultiplier: number;
}

/// Everything that decides a customer's level. A change to any of these is a
/// rules change (draft -> simulate -> approve -> activate).
export interface MembershipRules {
  windowDays: number;
  activityBlockDays: number;
  /// STRICT lower bound: eligible only when amountSyp > eligibleAmountAboveSyp.
  eligibleAmountAboveSyp: bigint;
  /// B. Null until approved.
  referenceValueSyp: bigint | null;
  simulationValidityHours: number;
  /// Sorted by rank, lowest first.
  levels: LevelRule[];
}

/// The approved B, giving Silver 320,000 / Gold 800,000 / Platinum 1,600,000 /
/// Diamond 3,200,000 SYP. Chosen as the value of 1,000 USD at 160 SYP, for
/// reference only: no exchange rate is stored or used anywhere. This is the
/// starting value of a NEW program row; admins change it through the
/// draft, simulate and activate flow.
export const APPROVED_REFERENCE_VALUE_SYP = 160_000n;

/// The approved initial targets. There is no program-wide start date: each
/// customer's journey starts with their own first eligible invoice (see
/// membership-start.ts).
export const INITIAL_LEVEL_RULES: readonly LevelRule[] = [
  { key: "SILVER", rank: 1, minPurchaseCount: 4, minActiveWeeks: 2, valueMultiplier: 2 },
  { key: "GOLD", rank: 2, minPurchaseCount: 8, minActiveWeeks: 4, valueMultiplier: 5 },
  { key: "PLATINUM", rank: 3, minPurchaseCount: 15, minActiveWeeks: 8, valueMultiplier: 10 },
  { key: "DIAMOND", rank: 4, minPurchaseCount: 25, minActiveWeeks: 10, valueMultiplier: 20 },
];

/// Default display names (editable by an admin, audited).
export const DEFAULT_LEVEL_NAMES_AR: Record<LevelKey, string> = {
  SILVER: "فضي",
  GOLD: "ذهبي",
  PLATINUM: "بلاتيني",
  DIAMOND: "ماسي",
};

export const RULE_LIMITS = {
  minWindowDays: 7,
  maxWindowDays: 366,
  minBlockDays: 1,
  maxBlockDays: 31,
  maxEligibleAmountAboveSyp: 1_000_000_000_000n,
  maxReferenceValueSyp: 1_000_000_000_000n,
  minValidityHours: 1,
  maxValidityHours: 168,
  maxPurchaseCount: 100_000,
  maxValueMultiplier: 100_000,
} as const;

/// Number of activity blocks ("weeks") in the window, the last one possibly
/// shorter: 90 days / 7 = 13 (12 full weeks + 6 days).
export function activityBlockCount(rules: Pick<MembershipRules, "windowDays" | "activityBlockDays">): number {
  return Math.ceil(rules.windowDays / rules.activityBlockDays);
}

export function requiredValueSyp(level: LevelRule, referenceValueSyp: bigint): bigint {
  return BigInt(level.valueMultiplier) * referenceValueSyp;
}

/// Problems with [rules]; empty when valid. With [requireComplete], B must be
/// set (needed to simulate or activate).
export function validateRules(
  rules: MembershipRules,
  options: { requireComplete: boolean },
): string[] {
  const errors: string[] = [];
  const int = (v: number) => Number.isInteger(v);

  if (!int(rules.windowDays) || rules.windowDays < RULE_LIMITS.minWindowDays || rules.windowDays > RULE_LIMITS.maxWindowDays) {
    errors.push(`windowDays must be an integer between ${RULE_LIMITS.minWindowDays} and ${RULE_LIMITS.maxWindowDays}.`);
  }
  if (
    !int(rules.activityBlockDays) ||
    rules.activityBlockDays < RULE_LIMITS.minBlockDays ||
    rules.activityBlockDays > RULE_LIMITS.maxBlockDays ||
    rules.activityBlockDays > rules.windowDays
  ) {
    errors.push("activityBlockDays must be an integer between 1 and 31, and not longer than the window.");
  }
  if (rules.eligibleAmountAboveSyp < 0n || rules.eligibleAmountAboveSyp > RULE_LIMITS.maxEligibleAmountAboveSyp) {
    errors.push("eligibleAmountAboveSyp must be between 0 and 1,000,000,000,000.");
  }
  if (rules.referenceValueSyp !== null && (rules.referenceValueSyp <= 0n || rules.referenceValueSyp > RULE_LIMITS.maxReferenceValueSyp)) {
    errors.push("referenceValueSyp (B) must be a positive amount.");
  }
  if (
    !int(rules.simulationValidityHours) ||
    rules.simulationValidityHours < RULE_LIMITS.minValidityHours ||
    rules.simulationValidityHours > RULE_LIMITS.maxValidityHours
  ) {
    errors.push("simulationValidityHours must be an integer between 1 and 168.");
  }
  if (options.requireComplete && rules.referenceValueSyp === null) {
    errors.push("referenceValueSyp (B) must be approved and set.");
  }

  const levels = [...rules.levels].sort((a, b) => a.rank - b.rank);
  const keys = levels.map((l) => l.key).join(",");
  if (levels.length !== LEVEL_KEYS.length || keys !== LEVEL_KEYS.join(",")) {
    errors.push("levels must be exactly SILVER, GOLD, PLATINUM and DIAMOND with ranks 1 to 4.");
    return errors;
  }
  levels.forEach((level, index) => {
    if (level.rank !== index + 1) errors.push(`${level.key} must have rank ${index + 1}.`);
    for (const [name, value, max] of [
      ["minPurchaseCount", level.minPurchaseCount, RULE_LIMITS.maxPurchaseCount],
      ["minActiveWeeks", level.minActiveWeeks, activityBlockCount(rules)],
      ["valueMultiplier", level.valueMultiplier, RULE_LIMITS.maxValueMultiplier],
    ] as const) {
      if (!int(value) || value < 1 || value > max) {
        errors.push(`${level.key}.${name} must be an integer between 1 and ${max}.`);
      }
    }
  });
  for (let i = 1; i < levels.length; i++) {
    const lower = levels[i - 1];
    const higher = levels[i];
    if (
      higher.minPurchaseCount < lower.minPurchaseCount ||
      higher.minActiveWeeks < lower.minActiveWeeks ||
      higher.valueMultiplier < lower.valueMultiplier
    ) {
      errors.push(`${higher.key} must be at least as demanding as ${lower.key} on every measure.`);
    }
    if (
      higher.minPurchaseCount === lower.minPurchaseCount &&
      higher.minActiveWeeks === lower.minActiveWeeks &&
      higher.valueMultiplier === lower.valueMultiplier
    ) {
      errors.push(`${higher.key} must be harder than ${lower.key} on at least one measure.`);
    }
  }
  return errors;
}

/// JSON-safe form (BigInt and Date as strings) for storage and fingerprints.
export interface MembershipRulesJson {
  windowDays: number;
  activityBlockDays: number;
  eligibleAmountAboveSyp: string;
  referenceValueSyp: string | null;
  simulationValidityHours: number;
  levels: LevelRule[];
}

export function rulesToJson(rules: MembershipRules): MembershipRulesJson {
  return {
    windowDays: rules.windowDays,
    activityBlockDays: rules.activityBlockDays,
    eligibleAmountAboveSyp: rules.eligibleAmountAboveSyp.toString(),
    referenceValueSyp: rules.referenceValueSyp?.toString() ?? null,
    simulationValidityHours: rules.simulationValidityHours,
    levels: [...rules.levels]
      .sort((a, b) => a.rank - b.rank)
      .map((l) => ({
        key: l.key,
        rank: l.rank,
        minPurchaseCount: l.minPurchaseCount,
        minActiveWeeks: l.minActiveWeeks,
        valueMultiplier: l.valueMultiplier,
      })),
  };
}

export function rulesFromJson(json: MembershipRulesJson): MembershipRules {
  return {
    windowDays: json.windowDays,
    activityBlockDays: json.activityBlockDays,
    eligibleAmountAboveSyp: BigInt(json.eligibleAmountAboveSyp),
    referenceValueSyp: json.referenceValueSyp === null ? null : BigInt(json.referenceValueSyp),
    simulationValidityHours: json.simulationValidityHours,
    levels: json.levels.map((l) => ({ ...l })).sort((a, b) => a.rank - b.rank),
  };
}

/// Stable SHA-256 of the rules: activation must quote it, so an admin can only
/// activate exactly what was simulated.
export function rulesFingerprint(rules: MembershipRules): string {
  return createHash("sha256").update(JSON.stringify(rulesToJson(rules))).digest("hex");
}
