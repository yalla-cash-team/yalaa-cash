import { CATEGORY_KEYS, INTENT_KEY_PATTERN, isLoyaltyIntent, placeholdersOf, RESOLVER_VARIABLES } from "./assistant-constants";

/// Validation for importing a reviewed FAQ file into the knowledge base.
/// The import is all-or-nothing and REFUSES any entry that is not explicitly
/// approved (approved: true + approvedByUserId of the approving admin), so
/// unapproved customer-facing answers can never be seeded.
///
/// Loyalty entries are the one exception to all-or-nothing: while they are
/// not approved they are left out and reported in [held], so they do not
/// block the rest. The script imports approved ones only while the loyalty
/// program is live.

export interface FaqEntry {
  key: string;
  category: string;
  resolver: string | null;
  titleAr: string;
  answerAr: string;
  phrases: string[];
  keywords?: string[];
  followUpKeys?: string[];
  approved?: boolean;
  approvedByUserId?: string;
  hold?: string;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export function validateFaqForImport(file: unknown): { errors: string[]; intents: FaqEntry[]; held: string[] } {
  const errors: string[] = [];
  const intents = (file as { intents?: unknown })?.intents;
  if (!Array.isArray(intents) || intents.length === 0) return { errors: ["The file has no intents."], intents: [], held: [] };
  const held: string[] = [];
  const accepted: FaqEntry[] = [];
  const keys = new Set<string>();
  intents.forEach((raw, index) => {
    const e = raw as FaqEntry;
    const at = `intents[${index}] (${e?.key ?? "?"})`;
    if (e && e.approved !== true && isLoyaltyIntent(e)) {
      held.push(String(e.key));
      return;
    }
    accepted.push(e);
    if (e?.approved === true && e.hold) errors.push(`${at}: still on hold; remove "hold" to approve it.`);
    if (e?.approved !== true) errors.push(`${at}: not approved.`);
    if (typeof e?.approvedByUserId !== "string" || !UUID.test(e.approvedByUserId)) {
      errors.push(`${at}: approvedByUserId must be the approving admin's user id.`);
    }
    if (typeof e?.key !== "string" || !INTENT_KEY_PATTERN.test(e.key)) errors.push(`${at}: invalid key.`);
    else if (keys.has(e.key)) errors.push(`${at}: duplicate key.`);
    else keys.add(e.key);
    if (!CATEGORY_KEYS.includes(e?.category)) errors.push(`${at}: unknown category.`);
    if (e?.resolver !== null && !(e?.resolver in RESOLVER_VARIABLES)) errors.push(`${at}: unknown resolver.`);
    if (typeof e?.titleAr !== "string" || e.titleAr.trim().length < 2) errors.push(`${at}: titleAr is required.`);
    if (typeof e?.answerAr !== "string" || e.answerAr.trim().length < 2) errors.push(`${at}: answerAr is required.`);
    else {
      const allowed = e.resolver ? RESOLVER_VARIABLES[e.resolver] ?? [] : [];
      const unknown = placeholdersOf(e.answerAr).filter((p) => !allowed.includes(p));
      if (unknown.length) errors.push(`${at}: placeholders not provided by the resolver: ${unknown.join(", ")}.`);
    }
    if (!Array.isArray(e?.phrases) || e.phrases.length === 0 || e.phrases.some((p) => typeof p !== "string" || p.trim().length < 2)) {
      errors.push(`${at}: at least one example phrase is required.`);
    }
  });
  if (accepted.length === 0 && errors.length === 0) errors.push("Nothing to import: every entry is on hold.");
  return { errors, intents: errors.length ? [] : accepted, held };
}
