import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/services/pdf_builder_service.dart';
import 'package:red_erp/utils/expense_export.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final personal = ExpenseRow.fromClaim({
    'name': 'EXP-1',
    'posting_date': '2026-12-01',
    'grand_total': 150,
    'expense_type': 'وجبات',
    'docstatus': 1,
    'status': 'Paid',
    'remark': 'غداء، "عميل"',
  });
  final vehicle = ExpenseRow.fromClaim({
    'name': 'EXP-2',
    'posting_date': '2026-12-02',
    'total_claimed_amount': 300,
    'expense_type': 'بنزين',
    'vehicle_log': 'LOG-1',
    'docstatus': 1,
  });

  test('classifies personal vs vehicle expenses', () {
    expect(personal.isVehicle, isFalse);
    expect(personal.status, 'مدفوع');
    expect(vehicle.isVehicle, isTrue);
    expect(vehicle.amount, 300);
    expect(
      ExpenseRow.fromClaim({'expense_type': 'زيت', 'docstatus': 1}).isVehicle,
      isTrue,
    );
  });

  test('queued expenses are marked pending', () {
    final q = ExpenseRow.fromQueued({
      'expenseType': 'طريق',
      'amount': 40,
      'expenseDate': '2026-12-03',
    }, 'بانتظار الرفع');
    expect(q.pending, isTrue);
    expect(q.isVehicle, isFalse);
  });

  test('CSV has BOM, quotes, escaping and a total row', () {
    final csv = expensesToCsv([personal, vehicle]);
    expect(csv.startsWith('\uFEFF'), isTrue);
    expect(csv, contains('"غداء، ""عميل"""'));
    final lines = csv.trim().split('\r\n');
    expect(lines, hasLength(4));
    expect(lines.last, contains('"450.00"'));
  });

  test('expenses PDF renders', () async {
    final bytes = await PdfBuilderService.buildExpensesPdf(
      title: 'مصروفاتي الشخصية',
      periodLabel: '2026-12-01 — 2026-12-21',
      rows: [personal, vehicle],
    );
    expect(String.fromCharCodes(bytes.take(4)), '%PDF');
  });
}
