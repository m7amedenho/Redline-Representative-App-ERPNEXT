import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/utils/late_orders.dart';
import 'package:red_erp/utils/phone.dart';

void main() {
  test('late by the calendar, and only what is still owed', () {
    final now = DateTime(2027, 1, 2, 0, 30);
    int? days(Map<String, dynamic> changed) => LateOrders.days({
      'delivery_date': '2026-12-29',
      'docstatus': 1,
      'status': 'To Deliver and Bill',
      'per_delivered': 30,
      ...changed,
    }, now);
    expect(days({}), 4);
    expect(days({'delivery_date': '2027-01-01'}), 1);
    expect(days({'delivery_date': '2027-01-02'}), isNull);
    expect(days({'delivery_date': null}), isNull);
    expect(days({'per_delivered': 100}), isNull);
    expect(days({'status': 'Closed'}), isNull);
    expect(days({'docstatus': 2}), isNull);
    expect(days({'docstatus': 0, 'workflow_state': 'مرفوض'}), isNull);
    expect(days({'docstatus': 0, 'workflow_state': 'في انتظار الحسابات'}), 4);
  });

  test('said as people say it', () {
    expect(LateOrders.label(1), 'متأخرة منذ يوم');
    expect(LateOrders.label(2), 'متأخرة منذ يومين');
    expect(LateOrders.label(4), 'متأخرة منذ 4 أيام');
    expect(LateOrders.count(2), 'طلبيتان متأخرتان');
    expect(LateOrders.count(3), '3 طلبيات متأخرة');
    expect(LateOrders.count(12), '12 طلبية متأخرة');
    expect(localPhone('+201000000001'), '01000000001');
  });
}
