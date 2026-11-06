import 'package:flutter/material.dart';

String formatQuantity(double value) => value == value.truncateToDouble()
    ? value.toStringAsFixed(0)
    : value.toString();

/// A compact quantity label that keeps the stepper layout while allowing an
/// exact value to be entered on tap.
class EditableQuantity extends StatelessWidget {
  const EditableQuantity({
    super.key,
    required this.value,
    required this.onChanged,
    this.maximum,
    this.enabled = true,
    this.allowZero = false,
  });

  final double value;
  final ValueChanged<double> onChanged;
  final double? maximum;
  final bool enabled;
  final bool allowZero;

  bool _valid(double? parsed) =>
      parsed != null &&
      parsed.isFinite &&
      (allowZero ? parsed >= 0 : parsed > 0) &&
      (maximum == null || parsed <= maximum!);

  String get _label => formatQuantity(value);

  Future<void> _edit(BuildContext context) async {
    if (!enabled) return;
    var input = _label;
    final result = await showDialog<double>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('تحديد الكمية'),
        content: TextFormField(
          initialValue: _label,
          onChanged: (value) => input = value,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'الكمية',
            helperText: maximum == null ? null : 'المتاح: $maximum',
          ),
          onFieldSubmitted: (value) {
            final parsed = double.tryParse(value.replaceAll(',', '.'));
            if (_valid(parsed)) {
              Navigator.pop(dialogContext, parsed);
            }
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () {
              final parsed = double.tryParse(input.replaceAll(',', '.'));
              if (!_valid(parsed)) {
                ScaffoldMessenger.of(dialogContext).showSnackBar(
                  const SnackBar(content: Text('أدخل كمية صحيحة ضمن المتاح')),
                );
                return;
              }
              Navigator.pop(dialogContext, parsed);
            },
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
    if (result != null) onChanged(result);
  }

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: enabled ? () => _edit(context) : null,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 36),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Text(
          _label,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            decoration: TextDecoration.underline,
          ),
        ),
      ),
    ),
  );
}
