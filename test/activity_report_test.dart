import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/utils/activity_report.dart';
import 'package:red_erp/widgets/activity_report.dart';
import 'package:red_erp/widgets/due_visits_list.dart';
import 'package:red_erp/widgets/visit_map.dart';

Map<String, dynamic> _visit(
  String name,
  String rep,
  String customer,
  String at,
  String type, [
  List<double>? point,
]) => {
  'name': name,
  'sales_person': rep,
  'customer': customer,
  'customer_name': 'عميل $customer',
  'visit_datetime': at,
  'visit_type': type,
  'point': point,
  'notes': null,
  'territory': 'خط 1',
};

Map<String, dynamic> _rep(String name, int visits, num money, num sales) => {
  'name': name,
  'label': 'مندوب $name',
  'visits': visits,
  'customers': visits,
  'types': {'متابعة': visits},
  'collections': money,
  'sales': sales,
};

ActivityData _data({String to = '2026-12-20'}) => ActivityData({
  'from_date': '2026-12-20',
  'to_date': to,
  'currency': 'جنيه',
  'visit_types': ['متابعة', 'تنشيط', 'تجارب'],
  'choices': [
    {'name': 'A', 'label': 'مندوب A'},
    {'name': 'B', 'label': 'مندوب B'},
  ],
  'reps': [_rep('A', 2, 150, 0), _rep('B', 1, 0, 90)],
  'visits': [
    _visit('v1', 'A', '1', '2026-12-20 09:00:00', 'متابعة', [30.0, 31.0]),
    _visit('v2', 'B', '1', '2026-12-20 09:30:00', 'تنشيط', [30.2, 31.0]),
    _visit('v3', 'A', '2', '2026-12-20 11:00:00', 'متابعة', [30.1, 31.0]),
  ],
  'collections': [
    {
      'name': 'PE-1',
      'sales_person': 'A',
      'customer': '1',
      'customer_name': 'عميل "1"',
      'posting_date': '2026-12-20',
      'creation': '2026-12-20 10:00:00',
      'amount': 150,
      'mode_of_payment': 'نقدي',
      'receipt_number': '77',
    },
  ],
  'sales': [
    {
      'name': 'SI-1',
      'sales_person': 'B',
      'customer': '1',
      'customer_name': 'عميل 1',
      'posting_date': '2026-12-20',
      'creation': '2026-12-22 08:00:00',
      'amount': 90,
      'is_return': 0,
      'pending': false,
    },
  ],
});

Future<void> _pump(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(390, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(body: child),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  test('stops are numbered per rep and shared customers count once', () {
    final data = _data();
    expect(data.order, {'v1': 1, 'v2': 1, 'v3': 2});
    expect(data.customers, 2);
    expect(data.total('collections'), 150);
    expect(data.ofType('تجارب'), 0);
  });

  test('table: totals first, then each rep in the order of the day', () {
    final rows = activityTable(_data());
    expect(rows.map((r) => r['kind']), [
      'إجمالي',
      'إجمالي',
      'إجمالي',
      'زيارة 1 - متابعة',
      'تحصيل',
      'زيارة 2 - متابعة',
      'فاتورة',
      'زيارة 1 - تنشيط',
    ]);
    expect(rows.first['details'], contains('تجارب 0'));
    // Entered two days later, so its clock time is not this day's.
    expect(rows[6]['time'], '');
  });

  test('csv opens in Excel and escapes quotes', () {
    final csv = activityCsv(_data());
    expect(csv.startsWith('\uFEFF'), isTrue);
    expect(csv, contains('"عميل ""1"""'));
    expect('\r\n'.allMatches(csv).length, 9);
  });

  test('an offline visit keeps the time it was made', () {
    expect(visitTimeNow(DateTime(2026, 1, 2, 3, 4, 5)), '2026-01-02 03:04:05');
  });

  testWidgets('manager sees all reps, can pick one and export', (tester) async {
    String? picked, format;
    await _pump(
      tester,
      SingleChildScrollView(
        child: ActivityView(
          data: _data(),
          showTiles: false,
          onRep: (r) => picked = r,
          onExport: (f) => format = f,
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(VisitMap), findsOneWidget);
    expect(find.textContaining('قادم من: عميل 1'), findsOneWidget);
    await tester.tap(find.text('المناديب'));
    await tester.pump();
    await tester.tap(find.text('مندوب B').last);
    expect(picked, 'B');
    await tester.tap(find.byIcon(Icons.ios_share_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تقرير PDF'));
    await tester.pumpAndSettle();
    expect(format, 'pdf');
  });

  testWidgets('a rep has no rep picker', (tester) async {
    await _pump(
      tester,
      SingleChildScrollView(
        child: ActivityView(data: _data(), showTiles: false),
      ),
    );
    expect(find.byType(DropdownButtonFormField<String?>), findsNothing);
  });

  testWidgets('due customers are split by rep and filtered', (tester) async {
    String? logged;
    Map<String, dynamic> c(String n, int? days) => {
      'name': n,
      'label': 'محل $n',
      'days': days,
      'territory': 'خط',
    };
    await _pump(
      tester,
      DueVisitsList(
        groups: [
          {
            'name': 'A',
            'label': 'مندوب A',
            'customers': [c('1', null), c('2', 40)],
          },
          {
            'name': 'B',
            'label': 'مندوب B',
            'customers': [c('3', null)],
          },
        ],
        onLogVisit: (n, _) => logged = n,
      ),
    );
    expect(find.text('مندوب A (2 عميل)'), findsOneWidget);
    await tester.tap(find.text('متأخرين'));
    await tester.pump();
    expect(find.text('محل 2'), findsOneWidget);
    expect(find.text('محل 1'), findsNothing);
    expect(find.text('مندوب B (1 عميل)'), findsNothing);
    await tester.tap(find.byTooltip('تسجيل زيارة'));
    expect(logged, '2');
  });
}
