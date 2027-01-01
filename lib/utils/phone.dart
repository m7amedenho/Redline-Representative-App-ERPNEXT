/// Formats a locally-entered Egyptian mobile number (`01xxxxxxxxx`) into the
/// `+20xxxxxxxxxx` E.164-ish form the server's `custom_رقم_الهاتف` Phone
/// field actually requires — confirmed live: a plain `01xxxxxxxxx` value is
/// rejected with `InvalidPhoneNumberError` ("Please select a country code").
/// Leaves an already-prefixed value (`+...`) untouched.
String formatPhone(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return trimmed;
  final digits = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.startsWith('0020')) {
    final national = digits.substring(4);
    return '+20${national.startsWith('0') ? national.substring(1) : national}';
  }
  if (digits.startsWith('20') && digits.length == 12) return '+$digits';
  if (digits.startsWith('200') && digits.length == 13) {
    return '+20${digits.substring(3)}';
  }
  if (digits.startsWith('0')) return '+20${digits.substring(1)}';
  if (digits.length == 10 && digits.startsWith('1')) return '+20$digits';
  if (trimmed.startsWith('+')) return '+$digits';
  return '+$digits';
}

/// The different numbers among [raw], ready to be dialled.
List<String> dialable(Iterable<Object?> raw) => {
  for (final value in raw)
    if (formatPhone('${value ?? ''}') case final phone when phone.length > 8)
      phone,
}.toList();

/// The number as people here write it.
String localPhone(String phone) =>
    phone.startsWith('+20') ? '0${phone.substring(3)}' : phone;

Uri callUri(String phone) => Uri(scheme: 'tel', path: phone);

Uri whatsappUri(String phone, String message) => Uri.https(
  'wa.me',
  phone.replaceAll('+', ''),
  message.isEmpty ? null : {'text': message},
);
