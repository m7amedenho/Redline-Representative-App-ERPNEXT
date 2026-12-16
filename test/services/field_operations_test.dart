import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/screens/due_invoices_screen.dart';
import 'package:red_erp/services/erp_service.dart';
import 'package:red_erp/widgets/ledger_period.dart';

void main() {
  test('inclusive week and due dates', () {
    final now = DateTime(2026, 12, 16, 23, 59);
    expect(dueBucket('2026-12-15', now), 'متأخر');
    expect(dueBucket('2026-12-16', now), 'اليوم');
    expect(dueBucket('2026-12-23', now), 'خلال أسبوع');
    expect(dueBucket('2026-12-24', now), 'لاحقًا');
    expect(dueBucket(null, now), 'بدون تاريخ');
  });
  test('date keys preserve local midnight', () {
    expect(dayKey(DateTime(2026, 1, 2)), '2026-01-02');
  });
  test('distinct durable keys for distinct requests', () {
    final keys = List.generate(100, (_) => ErpService.newRequestKey());
    expect(keys.toSet().length, 100);
    expect(keys.every((s) => RegExp(r'^[a-f0-9]{48}$').hasMatch(s)), isTrue);
  });
}
