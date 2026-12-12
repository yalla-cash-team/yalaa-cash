/// Deterministic Arabic text processing for the help assistant. No external
/// AI or network: normalization, Syrian-dialect canonicalization, tokens and
/// edit distance.

const DIACRITICS = /[ؐ-ًؚ-ٰٟۖ-ۭ]/g;
const TATWEEL = /ـ/g;

/// Normalizes spelling variants so "إستبدال", "استبدال" and "اسـتبدال" match:
/// digits to Latin, no diacritics/tatweel, unified alef/ya/ta-marbuta/hamza
/// carriers, Persian letters to Arabic, punctuation removed, letters repeated
/// 3+ times collapsed ("شووو" -> "شو"), Latin lower-cased.
export function normalizeArabic(text: string): string {
  return text
    .toLowerCase()
    .replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660))
    .replace(/[۰-۹]/g, (d) => String(d.charCodeAt(0) - 0x06f0))
    .replace(DIACRITICS, "")
    .replace(TATWEEL, "")
    .replace(/[أإآٱ]/g, "ا")
    .replace(/ى/g, "ي")
    .replace(/ة/g, "ه")
    .replace(/ؤ/g, "و")
    .replace(/ئ/g, "ي")
    .replace(/ء/g, "")
    .replace(/گ/g, "ك")
    .replace(/ڤ/g, "ف")
    .replace(/پ/g, "ب")
    .replace(/چ/g, "ج")
    .replace(/[^\p{L}\p{N}\s]/gu, " ")
    .replace(/(\p{L})\1{2,}/gu, "$1")
    .replace(/\s+/g, " ")
    .trim();
}

/// Words that carry no meaning for matching (MSA + Syrian dialect + polite
/// fillers). Applied after normalization.
export const STOPWORDS = new Set(
  [
    "في", "فيه", "من", "على", "علي", "ع", "عن", "الى", "الي", "لي", "لـ", "يا", "و", "او", "ان", "انو", "انه",
    "انا", "انت", "انتي", "هو", "هي", "نحن", "احنا", "هل", "اذا", "لو", "هاد", "هادا", "هاي", "هيدا", "هيدي",
    "هذا", "هذه", "هدا", "هده", "ذلك", "مع", "بس", "لسا", "لسه", "عم", "رح", "ح", "يعني", "ممكن", "لو سمحت",
    "سمحت", "فضلك", "رجاء", "please", "plz", "مرحبا", "اهلا", "هلا", "السلام", "سلام", "عليكم", "شكرا",
    "مرسي", "كتير", "كثير", "شي", "شيء", "تبع", "تبعي", "تبعك", "اللي", "الذي", "التي", "كل", "عندي", "عندك",
    "معي", "قلي", "قللي", "خبرني", "احكيلي", "اعرف", "بعرف", "ok", "اوكي", "طيب", "ما", "شو", "ايش", "اش",
    "شنو", "وش", "اي", "يلا", "يلاكاش", "مين", "وما", "مو", "مش", "ومش", "لا", "يوم", "اليوم", "امبارح",
    "مبارح", "البارح", "بكرا", "بكره", "هالايام", "ايام", "هلق", "هلاء", "الحين", "الان", "حاليا", "صار",
    "صارت", "صرت", "هلا",
  ].map((w) => normalizeArabic(w)),
);

/// Syrian dialect and common variants -> one canonical token. Keys and values
/// are normalized forms. Admin synonyms (database) are applied on top.
export const DIALECT_SYNONYMS: Record<string, string> = buildSynonyms({
  كيف: ["كيف", "شلون", "كيفو", "كيفاش", "كيفية", "طريقه", "طريقة"],
  اين: ["وين", "فين", "اين", "وينو", "وينه", "مكان"],
  لماذا: ["ليش", "ليه", "لشو", "لماذا", "ليشو"],
  كم: ["قديش", "اديش", "قدي", "كديش", "كم", "كام", "قداش"],
  متى: ["امتى", "ايمتى", "امتا", "متى", "وقتيش", "ايمت"],
  اريد: ["بدي", "بدنا", "بدك", "ابغى", "ابي", "اريد", "حابب", "حاب", "بحب"],
  رصيد: ["رصيد", "رصيدي", "ارصده", "الرصيد", "بالرصيد", "balance"],
  كاش: ["كاش", "مصاري", "مصريات", "فلوس", "نقود", "cash", "مال", "مبلغ", "مصاريي"],
  نقاط: ["نقاط", "نقاطي", "نقطه", "نقط", "بوينت", "بوينتس", "بوينتات", "point", "points"],
  متجر: ["متجر", "متاجر", "محل", "محلات", "دكان", "دكانه", "شوب", "shop", "store", "stores", "محال"],
  عرض: ["عرض", "عروض", "خصم", "خصومات", "حسم", "حسومات", "تنزيلات", "تخفيض", "تخفيضات", "اوفر", "offer", "offers"],
  سحب: ["سحب", "اسحب", "نسحب", "صرف", "اصرف", "سحوبات", "withdraw"],
  مكافاه: ["مكافاه", "مكافات", "مكافآت", "هديه", "هدايا", "جوايز", "جوائز", "استبدال", "استبدل", "reward", "rewards"],
  جمع: ["جمع", "اجمع", "نجمع", "يجمع", "جمعت", "كسب", "اكسب", "نكسب", "اربح", "ربح", "حصل", "احصل", "نحصل", "جيب", "اجيب", "نجيب"],
  وصل: ["وصل", "وصلت", "نزل", "نزلت", "نزلو", "نزلولي", "انضاف", "انضافت", "اضيفت", "انضافو", "اجت", "اجتني", "اجاني"],
  احتساب: ["احتساب", "انحسب", "انحسبت", "تنحسب", "نحسب", "يحتسب", "تحتسب", "حسبت", "محتسب"],
  تغيير: ["غير", "غيرت", "تغيير", "بدل", "ابدل", "عدل", "تعديل", "نقلت", "انتقلت"],
  مشاركه: ["مشاركه", "شارك", "اشارك", "ادعي", "دعوه", "ادعو", "share", "invite"],
  مستوى: ["مستوى", "مستواي", "مستويات", "ليفل", "level", "عضويه", "عضوية", "فضي", "ذهبي", "بلاتيني", "ماسي", "vip", "ترقيه", "ترقية"],
  رمز: ["رمز", "كود", "باركود", "qr", "كيو", "الكود", "كيوار", "qrcode"],
  حساب: ["حساب", "حسابي", "اكونت", "account", "بروفايل", "profile", "ملفي", "معلوماتي"],
  دعم: ["دعم", "مساعده", "ساعدني", "مشكله", "مشكلة", "شكوى", "تواصل", "واتس", "واتساب", "whatsapp", "موظف", "خدمه"],
  محافظه: ["محافظه", "محافظة", "مدينه", "مدينة", "منطقه", "منطقة", "بلد"],
  شراء: ["شراء", "اشتري", "اشتريت", "مشتريات", "فاتوره", "فاتورة", "فواتير", "دفعت", "purchase"],
  مسح: ["مسح", "امسح", "سكان", "scan", "يمسح", "مسحت"],
});

function buildSynonyms(groups: Record<string, string[]>): Record<string, string> {
  const map: Record<string, string> = {};
  for (const [canonical, variants] of Object.entries(groups)) {
    const target = normalizeArabic(canonical);
    for (const v of variants) map[normalizeArabic(v)] = target;
  }
  return map;
}

/// Strips attached Arabic prefixes when what remains is still a word:
/// "والنقاط" -> "نقاط", "بالمحل" -> "محل", "للعروض" -> "عروض".
export function stripPrefixes(token: string): string {
  for (const prefix of ["وال", "بال", "فال", "كال", "لل", "ال"]) {
    if (token.startsWith(prefix) && token.length - prefix.length >= 3) return token.slice(prefix.length);
  }
  return token;
}

/// Possessive/plural endings. "تي" (ta-marbuta + "my") always becomes "ه";
/// other endings are removed only when the rest is a known word.
function stripSuffix(token: string, lookup: (t: string) => string | undefined): string {
  if (token.length >= 5 && token.endsWith("تي")) {
    const base = `${token.slice(0, -2)}ه`;
    return lookup(base) ?? base;
  }
  for (const suffix of ["اتي", "اتك", "ي", "ك", "نا", "كم", "ات"]) {
    if (token.endsWith(suffix) && token.length - suffix.length >= 3) {
      const known = lookup(token.slice(0, -suffix.length));
      if (known) return known;
    }
  }
  return token;
}

/// Canonical tokens of [text]: normalized, stopwords removed, prefixes
/// stripped, dialect/admin synonyms applied, deduplicated (order kept).
export function canonicalTokens(text: string, extraSynonyms: Record<string, string> = {}): string[] {
  const out: string[] = [];
  const seen = new Set<string>();
  const lookup = (t: string) => extraSynonyms[t] ?? DIALECT_SYNONYMS[t];
  // The brand name ("يلا كاش") is not a question about cash.
  const normalized = normalizeArabic(text).replace(/(^| )(يلا ?كاش|yalla ?cash)( |$)/g, " ");
  for (const raw of normalized.split(" ")) {
    if (!raw || STOPWORDS.has(raw)) continue;
    let token = lookup(raw) ?? raw;
    if (token === raw) {
      const stripped = stripPrefixes(raw);
      token = lookup(stripped) ?? stripped;
      // Leading conjunction "و" ("ونقاطي") and Syrian present-tense verb
      // prefixes ("بسحب", "بيمسح", "منجمع"), only when the rest is known.
      if (token === stripped) {
        for (const prefix of ["و", "بي", "بت", "بن", "ب", "من", "عم"]) {
          if (!raw.startsWith(prefix) || raw.length - prefix.length < 2) continue;
          const rest = raw.slice(prefix.length);
          const restToken = lookup(rest) ?? lookup(stripPrefixes(rest));
          if (restToken) {
            token = restToken;
            break;
          }
        }
      }
      // Possessive endings: "محافظتي" -> "محافظه", "رصيدي" -> "رصيد".
      if (token === stripped) token = stripSuffix(stripped, lookup);
    }
    if (STOPWORDS.has(token) || seen.has(token)) continue;
    seen.add(token);
    out.push(token);
  }
  return out;
}

/// Levenshtein distance with an early exit above [max].
export function editDistance(a: string, b: string, max = 2): number {
  if (Math.abs(a.length - b.length) > max) return max + 1;
  let prev = Array.from({ length: b.length + 1 }, (_, i) => i);
  for (let i = 1; i <= a.length; i++) {
    const cur = [i];
    let rowMin = i;
    for (let j = 1; j <= b.length; j++) {
      cur[j] = Math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1));
      rowMin = Math.min(rowMin, cur[j]);
    }
    if (rowMin > max) return max + 1;
    prev = cur;
  }
  return prev[b.length];
}

/// 1 for the same token, 0.8 for a likely misspelling, else 0.
export function tokenSimilarity(a: string, b: string): number {
  if (a === b) return 1;
  const len = Math.min(a.length, b.length);
  if (len < 4) return 0;
  const allowed = len >= 7 ? 2 : 1;
  return editDistance(a, b, allowed) <= allowed ? 0.8 : 0;
}
