import { BadRequestException } from "@nestjs/common";

/// Single normalization rule for customer phone numbers, shared by OTP login
/// and profile updates so the same typed number always compares equal.
export function normalizePhone(phone: string): string {
  const normalized = phone.replace(/[^\d+]/g, "");
  if (normalized.length < 8) {
    throw new BadRequestException("Phone number is invalid.");
  }
  return normalized;
}

/// Normalizes a WhatsApp contact number to "+<country><number>". The default
/// country is Syria (+963): "09…" and "9…" are Syrian mobiles; any other
/// country needs its code ("+49…" or "0049…"). Contact numbers are unverified
/// and never compared with [User.phone].
export function normalizeContactPhone(raw: string): string {
  const invalid = () =>
    new BadRequestException("WhatsApp contact number is invalid.");
  let value = raw
    .replace(/[\u0660-\u0669]/g, (d) => String(d.charCodeAt(0) - 0x0660))
    .replace(/[\u06F0-\u06F9]/g, (d) => String(d.charCodeAt(0) - 0x06f0))
    .replace(/[\s\-().\u200E\u200F\u202A-\u202E\u2066-\u2069]/g, "");
  if (value.startsWith("00")) value = `+${value.slice(2)}`;
  if (!/^\+?\d+$/.test(value)) throw invalid();

  let digits: string;
  if (value.startsWith("+")) digits = value.slice(1);
  else if (/^0?9\d{8}$/.test(value)) digits = `963${value.slice(-9)}`;
  else if (/^9630?9\d{8}$/.test(value)) digits = value;
  else throw invalid();

  if (digits.startsWith("963")) {
    const local = digits.slice(3).replace(/^0/, "");
    if (!/^9\d{8}$/.test(local)) throw invalid();
    return `+963${local}`;
  }
  if (!/^[1-9]\d{7,14}$/.test(digits)) throw invalid();
  return `+${digits}`;
}
