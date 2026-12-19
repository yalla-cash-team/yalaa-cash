import { BadRequestException } from "@nestjs/common";

/// Western digits, without spaces, dashes, dots, brackets and the invisible
/// direction marks that come with a copied number; "00…" becomes "+…".
function compact(raw: string): string {
  return raw
    .replace(/[\u0660-\u0669]/g, (d) => String(d.charCodeAt(0) - 0x0660))
    .replace(/[\u06F0-\u06F9]/g, (d) => String(d.charCodeAt(0) - 0x06f0))
    .replace(
      /[\s\-\u2010-\u2015().\u200E\u200F\u202A-\u202E\u2066-\u2069]/g,
      "",
    )
    .replace(/^00/, "+");
}

/// The one rule for Syrian mobile numbers: "0991234567", "991234567",
/// "963991234567" and "+963991234567" are all "+963991234567" (E.164). Null
/// for anything else.
export function syrianMobile(raw: string): string | null {
  const match = /^(?:\+?963)?0?(9\d{8})$/.exec(compact(raw));
  return match ? `+963${match[1]}` : null;
}

/// The sign-in phone: the value stored in [User.phone] and [OtpChallenge], and
/// the key of the per-phone lock and limits. Always "+9639XXXXXXXX", so one
/// mobile is one account however it is typed. Arabic, because the apps show
/// the server's text as it is.
export function normalizePhone(phone: string): string {
  const mobile = syrianMobile(phone);
  if (!mobile) {
    throw new BadRequestException({
      message: "أدخل رقم موبايل سوري صحيح، مثل 0991234567.",
      reason: "invalid_phone",
    });
  }
  return mobile;
}

/// Normalizes a WhatsApp contact number to "+<country><number>": a Syrian
/// mobile as above, any other country with its code ("+49…" or "0049…").
/// Contact numbers are unverified and never compared with [User.phone].
export function normalizeContactPhone(raw: string): string {
  const mobile = syrianMobile(raw);
  if (mobile) return mobile;
  const value = compact(raw);
  if (!/^\+[1-9]\d{7,14}$/.test(value) || value.startsWith("+963")) {
    throw new BadRequestException("WhatsApp contact number is invalid.");
  }
  return value;
}
