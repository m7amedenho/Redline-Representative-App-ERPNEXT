/// An amount the way it is read: 1234567.5 → 1,234,567.50. For the screen
/// only; files and fields to be edited keep the plain number.
String formatMoney(num value, [int decimals = 2]) {
  final fixed = value.abs().toStringAsFixed(decimals);
  final parts = fixed.split('.');
  final whole = parts.first.replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+$)'),
    (_) => ',',
  );
  final sign = value < 0 && double.parse(fixed) != 0 ? '-' : '';
  return '$sign$whole${parts.length > 1 ? '.${parts[1]}' : ''}';
}
