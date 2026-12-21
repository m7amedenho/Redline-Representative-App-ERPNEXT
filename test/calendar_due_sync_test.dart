import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/services/calendar_service.dart';

void main() {
  final today = DateTime(2026, 12, 21);

  test('keeps only upcoming, unpaid due dates', () {
    final rows = [
      {'name': 'INV-1', 'dueDate': '2026-12-23', 'outstandingAmount': 500},
      {'name': 'INV-2', 'dueDate': '2026-12-21', 'outstandingAmount': 10},
      {'name': 'INV-3', 'dueDate': '2026-12-20', 'outstandingAmount': 99},
      {'name': 'INV-4', 'dueDate': '2026-12-30', 'outstandingAmount': 0},
      {'name': 'INV-5', 'dueDate': null, 'outstandingAmount': 40},
      {'name': null, 'dueDate': '2026-12-25', 'outstandingAmount': 40},
    ];
    final kept = CalendarService.upcomingDue(rows, today);
    expect(kept.map((r) => r['name']), ['INV-1', 'INV-2']);
  });

  test('accepts date-time strings from the server', () {
    final rows = [
      {
        'name': 'INV-9',
        'dueDate': '2027-01-05 00:00:00',
        'outstandingAmount': 1.5,
      },
    ];
    expect(CalendarService.upcomingDue(rows, today), hasLength(1));
  });
}
