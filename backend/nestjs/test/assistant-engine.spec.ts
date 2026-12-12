import { readFileSync } from "node:fs";
import { join } from "node:path";
import { canonicalTokens, editDistance, normalizeArabic } from "../src/assistant/engine/arabic";
import { maskQuery } from "../src/assistant/engine/mask";
import { IntentDefinition, IntentMatcher } from "../src/assistant/engine/matcher";

/**
 * Deterministic engine tests. The knowledge base is the DRAFT FAQ prepared
 * for review (prisma/assistant/faq-draft.json): the golden questions below
 * are phrased differently from its examples (Syrian dialect, misspellings,
 * elongation, Arabic-Indic digits) and must still reach the right intent.
 */

const draft = JSON.parse(
  readFileSync(join(__dirname, "..", "prisma", "assistant", "faq-draft.json"), "utf8"),
) as { intents: (IntentDefinition & { approved: boolean })[] };
const matcher = new IntentMatcher(draft.intents);

describe("normalization", () => {
  it.each([
    ["إستبدال", "استبدال"],
    ["آخر", "اخر"],
    ["مكافأة", "مكافاه"],
    ["مستوى", "مستوي"],
    ["فاتورة", "فاتوره"],
    ["مسؤول", "مسوول"],
    ["شُكْراً", "شكرا"],
    ["اسـتـبدال", "استبدال"],
    ["شووو", "شو"],
    ["نقااااط", "نقاط"],
    ["١٢٣٤ ٥٦", "1234 56"],
    ["QR!!", "qr"],
    ["  كم   رصيدي؟؟  ", "كم رصيدي"],
  ])("%s -> %s", (input, expected) => {
    expect(normalizeArabic(input)).toBe(expected);
  });

  it("canonicalizes Syrian dialect, prefixes and stopwords", () => {
    expect(canonicalTokens("قديش نقاطي هلق؟")).toEqual(["كم", "نقاط"]);
    expect(canonicalTokens("كيف بغير محافظتي")).toEqual(["كيف", "تغيير", "محافظه"]);
    expect(canonicalTokens("وين المحلات")).toEqual(["اين", "متجر"]);
    expect(canonicalTokens("بدي اسحب مصاري")).toEqual(["اريد", "سحب", "كاش"]);
    expect(canonicalTokens("كيف بسحب")).toEqual(["كيف", "سحب"]);
    expect(canonicalTokens("والعروض")).toEqual(["عرض"]);
    expect(canonicalTokens("شو يعني هاد")).toEqual([]);
  });

  it("does not read the brand name as a question about cash", () => {
    expect(canonicalTokens("مساعد يلا كاش")).toEqual(["مساعد"]);
    expect(canonicalTokens("يلاكاش")).toEqual([]);
  });

  it("edit distance", () => {
    expect(editDistance("نقاط", "نقاط")).toBe(0);
    expect(editDistance("رصيد", "رصد")).toBe(1);
    expect(editDistance("abcdef", "uvwxyz", 2)).toBe(3);
  });
});

describe("golden questions (Syrian dialect, variants, misspellings)", () => {
  it.each([
    ["قديش صار رصيدي هلق؟", "wallet.balance"],
    ["شو عندي نقاط بالمحفظة", "wallet.balance"],
    ["رصيدي كم", "wallet.balance"],
    ["كييف بجمع نقااط", "points.earn"],
    ["من وين بجيب نقاط", "points.earn"],
    ["اشتريت من محل امبارح وما نزلولي النقاط", "points.missing"],
    ["النقاط ما انضافت على حسابي", "points.missing"],
    ["وين الكود تبعي؟", "qr.use"],
    ["المحل ما عم يقدر يمسح الباركود", "qr.use"],
    ["بدي اصرف نقاطي مصاري", "rewards.cash"],
    ["كيف بسحب كاش", "rewards.cash"],
    ["بدي استبدل نقاطي بهديه", "rewards.products"],
    ["شو في عروض هالايام", "offers.current"],
    ["في خصومات بالمحلات؟", "offers.current"],
    ["وين في محلات بحمص", "stores.find"],
    ["كيف بغير محافظتي", "account.governorate"],
    ["شو مستواي هلق", "membership.status"],
    ["قديش باقيلي لصير ذهبي", "membership.status"],
    ["كيف بتنحسب مستويات العضوية", "membership.how"],
    ["بدي احكي مع موظف", "support.contact"],
    ["عندي مشكله بالتطبيق", "support.contact"],
  ])("%s -> %s", (question, intent) => {
    const result = matcher.match(question);
    expect({ outcome: result.outcome, intent: result.intentKey ?? result.candidates[0]?.key }).toEqual({
      outcome: "ANSWER",
      intent,
    });
  });

  it.each([["شو الطقس اليوم"], ["مين ربح المباراة"], ["؟؟؟"], [""], ["hello"]])(
    "unrelated or empty question %p falls back to human support",
    (question) => {
      expect(matcher.match(question)).toMatchObject({ outcome: "FALLBACK", intentKey: null, candidates: [] });
    },
  );

  it("an ambiguous question offers suggestions instead of guessing", () => {
    const result = matcher.match("النقاط");
    expect(result.outcome).toBe("SUGGESTIONS");
    expect(result.candidates.length).toBeGreaterThan(1);
    expect(result.candidates.length).toBeLessThanOrEqual(3);
  });

  it("an exact example phrase is answered with full confidence", () => {
    expect(matcher.match("كم رصيدي")).toMatchObject({ outcome: "ANSWER", intentKey: "wallet.balance", confidence: 1 });
  });

  it("is deterministic", () => {
    const q = "بدي اعرف شو العروض";
    expect(matcher.match(q)).toEqual(matcher.match(q));
    expect(new IntentMatcher(draft.intents).match(q)).toEqual(matcher.match(q));
  });

  it("admin synonyms extend the dialect", () => {
    const withSynonym = new IntentMatcher(draft.intents, { [normalizeArabic("رصيدات")]: normalizeArabic("رصيد") });
    expect(withSynonym.match("رصيدات").intentKey).toBe("wallet.balance");
  });
});

describe("masking (logs never keep personal data)", () => {
  it.each([
    ["رقمي 0991234567 ما عم يوصلني كود", "رقمي [number] ما عم يوصلني كود"],
    ["رقمي +963 991 234 567", "رقمي [number]"],
    ["رقمي ٠٩٩١٢٣٤٥٦٧", "رقمي [number]"],
    ["ايميلي test.user@example.com", "ايميلي [email]"],
    ["شوف https://evil.example/x?y=1", "شوف [link]"],
    ["عندي 120 نقطة", "عندي 120 نقطة"],
  ])("%s", (input, expected) => {
    expect(maskQuery(input)).toBe(expected);
  });

  it("truncates long text", () => {
    expect(maskQuery("ا".repeat(1000))).toHaveLength(300);
  });
});
