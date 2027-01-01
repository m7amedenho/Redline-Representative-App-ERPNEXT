import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/utils/activity_report.dart';
import 'package:red_erp/widgets/visit_details.dart';
import 'package:red_erp/widgets/visit_type_chips.dart';

void main() {
  test('more than one type, and a new customer alone', () {
    var chosen = toggleVisitType({}, 'تجارب');
    chosen = toggleVisitType(chosen, 'تحصيل');
    expect(chosen, {'تجارب', 'تحصيل'});
    expect(toggleVisitType(chosen, 'تجارب'), {'تحصيل'});
    expect(toggleVisitType(chosen, newCustomerVisit), {newCustomerVisit});
    expect(toggleVisitType({newCustomerVisit}, 'بيع'), {'بيع'});
    expect(toggleVisitType({newCustomerVisit}, newCustomerVisit), isEmpty);
  });

  final visit = <String, dynamic>{
    'name': 'CV-1',
    'customer': 'C1',
    'customer_name': 'محل',
    'sales_person': 'R',
    'visit_type': 'متابعة، تحصيل',
    'visit_datetime': '2027-01-01 10:15:00',
    'receipt_number': '11، 12',
    'notes': 'الكل',
    'stops': [
      {
        'visit_datetime': '2027-01-01 10:15:00',
        'visit_type': 'متابعة',
        'notes': 'سأل عن الأسعار',
      },
      {
        'visit_datetime': '2027-01-01 13:05:00',
        'visit_type': 'تحصيل',
        'receipt_number': '11',
        'reference_doctype': 'Payment Entry',
        'reference_name': 'P1',
      },
      {
        'visit_datetime': '2027-01-01 17:40:00',
        'visit_type': 'تحصيل',
        'receipt_number': '12',
      },
    ],
  };

  test('a visit counts under each of its types, with every receipt', () {
    Map<String, dynamic> receipt(String name, String paper) => {
      'name': name,
      'customer': 'C1',
      'sales_person': 'R',
      'posting_date': '2027-01-01',
      'receipt_number': paper,
      'amount': 5,
    };
    final data = ActivityData({
      'visits': [visit],
      'collections': [
        receipt('P1', '11'),
        receipt('P2', '12'),
        receipt('P3', '13'),
      ],
    });
    expect(data.ofType('متابعة'), 1);
    expect(data.ofType('تحصيل'), 1);
    expect(data.ofType('بيع'), 0);
    expect(data.receiptsOf(visit).map((r) => r['name']), ['P1', 'P2']);
  });

  testWidgets('each time shows its hour and notes', (tester) async {
    tester.view.physicalSize = const Size(320, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SingleChildScrollView(
              child: VisitDetailsView(doc: visit, showTiles: false),
            ),
          ),
        ),
      ),
    );
    expect(find.text('زيارات هذا اليوم (3)'), findsOneWidget);
    expect(find.text('13:05 · تحصيل'), findsOneWidget);
    expect(
      find.textContaining('سأل عن الأسعار', findRichText: true),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
