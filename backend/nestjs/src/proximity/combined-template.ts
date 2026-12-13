/// The text of a notification that names several stores, written by an
/// administrator. The phone fills in the placeholders itself; the server only
/// stores and publishes the template.
///
/// The same rules are implemented in the Admin app (proximity.dart) and on the
/// phone (ProximityRules.kt). Keep the three in step.

/** Up to four store names joined with "، ", then " وغيرها". */
export const STORES_PLACEHOLDER = "{stores}";
/** "متجران", "3 متاجر" or "11 متجراً". */
export const COUNT_PLACEHOLDER = "{count}";

export const DEFAULT_PROXIMITY_COMBINED = {
  title: `${COUNT_PLACEHOLDER} بالقرب منك`,
  body: `${STORES_PLACEHOLDER}. اضغط لتشوف المتاجر والعروض القريبة.`,
};

/**
 * Why a template cannot be used, or null. Only the two placeholders are
 * allowed, every brace must belong to one of them, and the stores must be
 * named in the title or the text.
 */
export function combinedTemplateProblem(
  title: string,
  body: string,
): string | null {
  for (const text of [title, body]) {
    const rest = text
      .split(STORES_PLACEHOLDER)
      .join("")
      .split(COUNT_PLACEHOLDER)
      .join("");
    if (rest.includes("{") || rest.includes("}")) {
      return "Only the placeholders {stores} and {count} are allowed.";
    }
  }
  if (!title.includes(STORES_PLACEHOLDER) && !body.includes(STORES_PLACEHOLDER)) {
    return "Name the stores with {stores} in the title or the text.";
  }
  return null;
}
