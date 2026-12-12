import { canonicalTokens, normalizeArabic, tokenSimilarity } from "./arabic";

/// Deterministic intent classifier: weighted token overlap (IDF) between the
/// question and each intent's example phrases, with fuzzy matching for
/// misspellings and a boost for intent keywords. Same input -> same output.

export interface IntentDefinition {
  key: string;
  titleAr: string;
  category: string;
  phrases: string[];
  keywords: string[];
}

export interface IntentScore {
  key: string;
  score: number;
}

export type MatchOutcome = "ANSWER" | "SUGGESTIONS" | "FALLBACK";

export interface MatchResult {
  outcome: MatchOutcome;
  /// Top candidate (ANSWER) or null.
  intentKey: string | null;
  /// 0..1, rounded to 2 decimals.
  confidence: number;
  /// Ranked candidates above the suggestion floor (at most 3).
  candidates: IntentScore[];
}

export const MATCH_THRESHOLDS = {
  /// Answer directly at or above this score...
  answer: 0.55,
  /// ...when the runner-up is at least this far behind (or the score is
  /// above [sure]).
  margin: 0.08,
  sure: 0.85,
  /// Below this nothing is suggested: fall back to human support.
  suggest: 0.3,
  maxSuggestions: 3,
  /// When more than this share of the question (by weight) is made of words
  /// the knowledge base does not know at all, it is off-topic: fall back.
  maxUnknownShare: 0.5,
} as const;

interface IndexedPhrase {
  tokens: string[];
  normalized: string;
}

interface IndexedIntent {
  key: string;
  phrases: IndexedPhrase[];
  keywords: string[];
}

export class IntentMatcher {
  private readonly intents: IndexedIntent[];
  private readonly idf = new Map<string, number>();
  private readonly vocabulary = new Set<string>();
  private readonly defaultIdf: number;

  /// True when [token] (or a likely misspelling of it) appears anywhere in
  /// the knowledge base.
  private known(token: string): boolean {
    if (this.vocabulary.has(token)) return true;
    for (const v of this.vocabulary) if (tokenSimilarity(token, v) > 0) return true;
    return false;
  }

  constructor(
    definitions: readonly IntentDefinition[],
    private readonly synonyms: Record<string, string> = {},
  ) {
    this.intents = definitions.map((d) => ({
      key: d.key,
      phrases: d.phrases
        .map((p) => ({ tokens: canonicalTokens(p, synonyms), normalized: normalizeArabic(p) }))
        .filter((p) => p.tokens.length > 0),
      keywords: d.keywords.flatMap((k) => canonicalTokens(k, synonyms)),
    }));
    for (const intent of this.intents) {
      for (const p of intent.phrases) p.tokens.forEach((t) => this.vocabulary.add(t));
      intent.keywords.forEach((k) => this.vocabulary.add(k));
    }
    const documents = this.intents.flatMap((i) => i.phrases.map((p) => new Set(p.tokens)));
    const n = Math.max(documents.length, 1);
    const df = new Map<string, number>();
    for (const doc of documents) for (const t of doc) df.set(t, (df.get(t) ?? 0) + 1);
    for (const [t, count] of df) this.idf.set(t, Math.log(1 + n / count));
    this.defaultIdf = Math.log(1 + n);
  }

  private weight(token: string): number {
    return this.idf.get(token) ?? this.defaultIdf;
  }

  /// Weighted overlap of [query] with [target] (best similarity per token).
  private overlap(query: string[], target: string[]): number {
    let total = 0;
    for (const q of query) {
      let best = 0;
      for (const t of target) {
        const s = tokenSimilarity(q, t);
        if (s > best) best = s;
        if (best === 1) break;
      }
      total += best * this.weight(q);
    }
    return total;
  }

  scoreAll(text: string): IntentScore[] {
    const normalized = normalizeArabic(text);
    const query = canonicalTokens(text, this.synonyms);
    if (query.length === 0) return [];
    const queryWeight = query.reduce((s, q) => s + this.weight(q), 0);
    const unknownWeight = query.filter((q) => !this.known(q)).reduce((s, q) => s + this.weight(q), 0);
    if (unknownWeight / queryWeight > MATCH_THRESHOLDS.maxUnknownShare) return [];
    const scores: IntentScore[] = [];
    for (const intent of this.intents) {
      let best = 0;
      for (const phrase of intent.phrases) {
        if (phrase.normalized === normalized) {
          best = 1;
          break;
        }
        const matched = this.overlap(query, phrase.tokens);
        if (matched === 0) continue;
        const precision = matched / queryWeight;
        const phraseWeight = phrase.tokens.reduce((s, t) => s + this.weight(t), 0);
        const recall = this.overlap(phrase.tokens, query) / phraseWeight;
        const f1 = (2 * precision * recall) / (precision + recall);
        if (f1 > best) best = f1;
      }
      if (best < 1 && intent.keywords.length > 0) {
        const hits = query.filter((q) => intent.keywords.some((k) => tokenSimilarity(q, k) > 0)).length;
        if (hits > 0) best = Math.min(1, Math.max(best, 0.4) + 0.1 * hits);
      }
      if (best > 0) scores.push({ key: intent.key, score: best });
    }
    // Stable order: score, then key.
    return scores.sort((a, b) => b.score - a.score || a.key.localeCompare(b.key));
  }

  match(text: string): MatchResult {
    const ranked = this.scoreAll(text);
    const top = ranked[0];
    const round = (n: number) => Math.round(n * 100) / 100;
    if (!top || top.score < MATCH_THRESHOLDS.suggest) {
      return { outcome: "FALLBACK", intentKey: null, confidence: round(top?.score ?? 0), candidates: [] };
    }
    const second = ranked[1]?.score ?? 0;
    const candidates = ranked
      .filter((s) => s.score >= MATCH_THRESHOLDS.suggest)
      .slice(0, MATCH_THRESHOLDS.maxSuggestions)
      .map((s) => ({ key: s.key, score: round(s.score) }));
    const clear =
      top.score >= MATCH_THRESHOLDS.answer &&
      (top.score >= MATCH_THRESHOLDS.sure || top.score - second >= MATCH_THRESHOLDS.margin);
    return clear
      ? { outcome: "ANSWER", intentKey: top.key, confidence: round(top.score), candidates }
      : { outcome: "SUGGESTIONS", intentKey: null, confidence: round(top.score), candidates };
  }
}
