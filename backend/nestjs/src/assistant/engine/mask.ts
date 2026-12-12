/// Removes personal data from a customer question before it is logged:
/// e-mail addresses, URLs, and any run of 4+ digits (phone numbers, card or
/// account numbers, codes) in Latin or Arabic-Indic digits. Truncated.
export const MAX_LOGGED_LENGTH = 300;

export function maskQuery(text: string): string {
  return text
    .replace(/[\p{L}\p{N}._%+-]+@[\p{L}\p{N}.-]+\.[\p{L}]{2,}/gu, "[email]")
    .replace(/https?:\/\/\S+/gi, "[link]")
    .replace(/(?:[+]?[0-9٠-٩۰-۹][\s-]?){4,}/g, "[number] ")
    .replace(/\s+/g, " ")
    .trim()
    .slice(0, MAX_LOGGED_LENGTH);
}
