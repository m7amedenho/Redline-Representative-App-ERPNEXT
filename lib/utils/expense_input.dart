String _digits(String input) => input
    .trim()
    .replaceAll('٫', '.')
    .replaceAllMapped(
      RegExp('[٠-٩]'),
      (match) => (match[0]!.codeUnitAt(0) - 0x660).toString(),
    );

double? expenseNumber(String input) {
  final text = _digits(input);
  if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(text)) return null;
  final value = double.tryParse(text);
  return value != null && value.isFinite && value > 0 ? value : null;
}

int? expenseMileage(String input, num? last) {
  final text = _digits(input);
  if (!RegExp(r'^\d+$').hasMatch(text)) return null;
  final value = int.tryParse(text);
  return value != null && value >= (last ?? 0) ? value : null;
}
