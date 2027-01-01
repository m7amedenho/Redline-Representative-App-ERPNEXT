import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/services/notification_route_resolver.dart';
import 'package:red_erp/widgets/visit_details.dart';
import 'package:red_erp/widgets/visit_map.dart';

const _geo =
    '{"type":"FeatureCollection","features":[{"type":"Feature","properties":{},'
    '"geometry":{"type":"Point","coordinates":[31.7,26.5]}}]}';

Map<String, dynamic> _doc({String? location = _geo}) => {
  'name': 'CV-1',
  'customer': 'CUST-1',
  'sales_person': 'مندوب',
  'visit_type': 'تحصيل',
  'visit_datetime': '2026-12-20 09:15:00',
  'territory': 'خط 1',
  'receipt_number': '77',
  'notes': 'ملاحظة الزيارة',
  'location': location,
};

Map<String, dynamic> _receipt(String name, num amount, bool open) => {
  'doctype': 'Payment Entry',
  'name': name,
  'amount': amount,
  'mode': 'نقدي',
  'paper': '77',
  'date': '2026-12-20',
  'state': 'معتمد',
  'can_open': open,
};

Map<String, dynamic> _more({List<Map<String, dynamic>> receipts = const []}) =>
    {
      'customer_name': 'محل الاختبار',
      'phones': ['0100'],
      'address': 'عنوان',
      'currency': 'جنيه',
      'number': 3,
      'came_from': 'عميل قبله',
      'receipts': receipts,
      'other_receipts': [],
      'sale': null,
    };

Future<void> _pump(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(390, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  test('a visit notice opens the document page', () {
    expect(
      resolveNotificationRoute('Customer Visit', 'CV-1'),
      '/document/Customer%20Visit/CV-1',
    );
  });

  test('location is read from ERPNext and bad values are refused', () {
    expect(visitPoint(_geo), [26.5, 31.7]);
    for (final bad in [null, '', '{}', '[]', '{"features":[]}']) {
      expect(visitPoint(bad), isNull);
    }
  });

  testWidgets('shows the visit, its receipt and its place', (tester) async {
    await _pump(
      tester,
      VisitDetailsView(
        doc: _doc(),
        more: _more(receipts: [_receipt('PE-1', 1500, true)]),
        showTiles: false,
      ),
    );
    expect(tester.takeException(), isNull);
    for (final text in [
      'العميل: محل الاختبار',
      'نوع الزيارة: تحصيل',
      'ملاحظات: ملاحظة الزيارة',
      'قادم من: عميل قبله',
      'المبلغ: 1,500.00 جنيه',
      'افتح PE-1',
      'افتح الموقع في خرائط جوجل',
    ]) {
      expect(find.text(text, findRichText: true), findsOneWidget, reason: text);
    }
    expect(find.byType(VisitMap), findsOneWidget);
  });

  testWidgets('says so when there is no receipt and no place', (tester) async {
    await _pump(
      tester,
      VisitDetailsView(doc: _doc(location: null), more: _more()),
    );
    expect(find.text('لا يوجد تحصيل مسجل مع هذه الزيارة'), findsOneWidget);
    expect(find.text('لا يوجد موقع مسجل لهذه الزيارة'), findsOneWidget);
  });

  testWidgets('a failed load keeps the visit and offers a retry', (
    tester,
  ) async {
    var retried = false;
    await _pump(
      tester,
      VisitDetailsView(
        doc: _doc(),
        onRetry: () => retried = true,
        showTiles: false,
      ),
    );
    expect(find.text('العميل: CUST-1', findRichText: true), findsOneWidget);
    await tester.tap(find.text('حاول مرة أخرى'));
    expect(retried, isTrue);
  });
}
