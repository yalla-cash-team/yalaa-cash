/// Normalizes a WhatsApp contact number to `+COUNTRY NUMBER` (no spaces), or
/// returns null when it is not a usable number. Syria (+963) is the default:
/// "09…" and "9…" are Syrian mobiles; other countries need their code ("+49…"
/// or "0049…"). Mirrors `normalizeContactPhone` in the backend, which is the
/// authority. The number is never verified and never identifies an account.
String? normalizeContactPhone(String raw) {
  var value = raw
      .replaceAllMapped(
          RegExp('[\u0660-\u0669]'), (m) => '${m[0]!.codeUnitAt(0) - 0x0660}')
      .replaceAllMapped(
          RegExp('[\u06F0-\u06F9]'), (m) => '${m[0]!.codeUnitAt(0) - 0x06F0}')
      .replaceAll(
          RegExp('[\\s\\-().\u200E\u200F\u202A-\u202E\u2066-\u2069]'), '');
  if (value.startsWith('00')) value = '+${value.substring(2)}';
  if (!RegExp(r'^\+?\d+$').hasMatch(value)) return null;

  final String digits;
  if (value.startsWith('+')) {
    digits = value.substring(1);
  } else if (RegExp(r'^0?9\d{8}$').hasMatch(value)) {
    digits = '963${value.substring(value.length - 9)}';
  } else if (RegExp(r'^9630?9\d{8}$').hasMatch(value)) {
    digits = value;
  } else {
    return null;
  }

  if (digits.startsWith('963')) {
    final local = digits.substring(3).replaceFirst(RegExp('^0'), '');
    return RegExp(r'^9\d{8}$').hasMatch(local) ? '+963$local' : null;
  }
  return RegExp(r'^[1-9]\d{7,14}$').hasMatch(digits) ? '+$digits' : null;
}

/// Opens a WhatsApp chat with a number from [normalizeContactPhone].
Uri whatsAppChatUri(String contactPhone) =>
    Uri.https('wa.me', '/${contactPhone.replaceAll(RegExp(r'\D'), '')}');
