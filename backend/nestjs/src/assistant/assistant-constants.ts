/// Shared assistant constants: categories (with their customer-facing
/// section labels), resolvers and the placeholders each resolver can fill.

export const ASSISTANT_CATEGORIES: Record<string, string> = {
  WALLET: "المحفظة والرصيد",
  POINTS: "النقاط",
  REWARDS: "المكافآت والسحب",
  QR: "رمز QR",
  STORES: "المتاجر",
  OFFERS: "العروض",
  ACCOUNT: "الحساب",
  MEMBERSHIP: "مستويات العضوية",
  SUPPORT: "الدعم",
  GENERAL: "عام",
};
export const CATEGORY_KEYS = Object.keys(ASSISTANT_CATEGORIES);

/// Read-only data resolvers and the {{placeholders}} each one provides.
/// All of them read ONLY the asking customer's own data (or public data).
export const RESOLVER_VARIABLES: Record<string, readonly string[]> = {
  POINTS_BALANCE: ["pointsBalance", "availablePoints", "heldPoints"],
  LAST_PURCHASE: ["storeName", "amountSyp", "date"],
  ACCOUNT_INFO: ["name", "governorate"],
  STORES_SEARCH: ["storeCount"],
  OFFERS_CURRENT: ["offerCount"],
  MEMBERSHIP_STATUS: ["levelName", "nextLevelName"],
  MEMBERSHIP_RULES: ["windowDays", "eligibleAmountAboveSyp"],
  SUPPORT: [],
};
export const RESOLVER_KEYS = Object.keys(RESOLVER_VARIABLES);

/// Loyalty answers are available only while the loyalty program is live.
export function isLoyaltyIntent(intent: { category: string; resolver?: string | null }): boolean {
  return intent.category === "MEMBERSHIP" || (intent.resolver?.startsWith("MEMBERSHIP_") ?? false);
}

export const INTENT_KEY_PATTERN = /^[a-z]+(\.[a-z_]+)+$/;
export const PLACEHOLDER_PATTERN = /\{\{\s*([a-zA-Z]+)\s*\}\}/g;

/// Masked query logs are deleted after this many days.
export const LOG_RETENTION_DAYS = 30;

export function placeholdersOf(text: string): string[] {
  return [...text.matchAll(PLACEHOLDER_PATTERN)].map((m) => m[1]);
}
