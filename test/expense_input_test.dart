import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/utils/expense_input.dart';

void main() {
  test('money and fuel accept Arabic digits but reject invalid quantities', () {
    expect(expenseNumber('١٢٫٥٠'), 12.50);
    for (final input in ['0', '-1', 'NaN', 'Infinity', '1.222', '1e4', '']) {
      expect(expenseNumber(input), isNull);
    }
  });

  test('mileage must be a whole number and cannot decrease', () {
    expect(expenseMileage('١٢٠', 120), 120);
    expect(expenseMileage('119', 120), isNull);
    expect(expenseMileage('1.5', null), isNull);
    expect(expenseMileage('-1', null), isNull);
    expect(expenseMileage('0', null), 0);
  });
}
