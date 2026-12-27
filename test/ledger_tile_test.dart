import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/widgets/ledger_tile.dart';

const _entry = {
  'name': 'GL-1',
  'posting_date': '2026-12-20',
  'voucher_type': 'Payment Entry',
  'voucher_no': 'PE-1',
  'against': 'CUST-1',
  'debit': 1500,
  'credit': 0,
  'remarks': 'تحصيل من محل الاختبار',
};

Future<void> _pump(WidgetTester tester, LedgerTile tile) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(body: ListView(children: [tile])),
      ),
    ),
  );
}

void main() {
  testWidgets('names the customer and opens the details on a tap', (
    tester,
  ) async {
    var opened = false;
    await _pump(
      tester,
      LedgerTile(
        entry: _entry,
        balance: 123456789.5,
        onOpen: () => opened = true,
        info: const {
          'kind': 'تحصيل',
          'party': 'CUST-1',
          'party_name': 'محل الاختبار ذو الاسم الطويل جدًا جدًا جدًا جدًا',
          'party_label': 'العميل',
          'lines': [
            ['رقم الوصل', '77'],
          ],
        },
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.textContaining('محل الاختبار'), findsOneWidget);
    expect(find.text('تحصيل · 2026-12-20'), findsOneWidget);
    expect(find.text('الكود: CUST-1', findRichText: true), findsNothing);

    await tester.tap(find.text('تحصيل · 2026-12-20'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final text in [
      'الكود: CUST-1',
      'رقم الوصل: 77',
      'رقم المستند: PE-1',
    ]) {
      expect(find.text(text, findRichText: true), findsOneWidget, reason: text);
    }
    await tester.tap(find.text('افتح المستند'));
    expect(opened, isTrue);
  });

  testWidgets('without details the entry text stands in', (tester) async {
    await _pump(tester, const LedgerTile(entry: _entry, balance: 0));
    expect(find.text('تحصيل من محل الاختبار'), findsOneWidget);
    await tester.tap(find.text('تحصيل من محل الاختبار'));
    await tester.pumpAndSettle();
    expect(find.text('افتح المستند'), findsNothing);
  });
}
