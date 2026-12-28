import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/screens/staff_order_edit_screen.dart';
import 'package:red_erp/screens/staff_order_screen.dart';
import 'package:red_erp/services/notification_route_resolver.dart';
import 'package:red_erp/utils/staff_orders.dart';

List<Json> _people() => [
  {'user': 'a@x', 'label': 'أحمد', 'job': 'مندوب المبيعات', 'team': 'قبلي'},
  {'user': 'b@x', 'label': 'هاني', 'job': 'مندوب المبيعات', 'team': 'قبلي'},
  {'user': 'c@x', 'label': 'سارة', 'job': 'موظف', 'team': 'المكتب'},
];

Future<void> _pump(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(360, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Directionality(textDirection: TextDirection.rtl, child: child),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('a notice opens the order, and home shows only unseen running ones', () {
    expect(resolveNotificationRoute('Staff Order', 'ORD-1'), '/orders/ORD-1');
    final data = StaffOrdersData({
      'received': [
        {'name': '1', 'enabled': 1, 'seen': 0},
        {'name': '2', 'enabled': 1, 'seen': 1},
        {'name': '3', 'enabled': 0, 'seen': 0},
      ],
    });
    expect(data.waiting.map((o) => o['name']), ['1']);
    expect(data.canSend, isFalse);
    expect(['00:05', '12:00', '21:30'].map(clockLabel), [
      '12:05 ص',
      '12:00 م',
      '9:30 م',
    ]);
  });

  testWidgets('chooses a team then sends once with what was filled', (
    tester,
  ) async {
    final sent = <Json>[];
    await _pump(
      tester,
      StaffOrderEditScreen(
        loadPeople: () async => _people(),
        save: (order) async {
          sent.add(order);
          throw StateError('stop before leaving the screen');
        },
      ),
    );
    final send = find.byType(ElevatedButton);
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(find.text('يرجى كتابة عنوان الأمر'), findsOneWidget);
    expect(sent, isEmpty);

    await tester.enterText(find.byType(TextField).at(0), 'جرد');
    await tester.enterText(find.byType(TextField).at(1), 'ابعت الجرد');
    await tester.tap(find.text('الكل (3)'));
    await tester.pump();
    expect(find.text('المستلمون (3)'), findsOneWidget);
    await tester.tap(find.text('المكتب'));
    await tester.pump();
    expect(find.text('المستلمون (2)'), findsOneWidget);

    await tester.tap(find.text('أمر متكرر'));
    await tester.pumpAndSettle();
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(find.text('يجب تحديد وقت واحد على الأقل للتكرار'), findsOneWidget);
    await tester.tap(find.text('أمر متكرر'));
    await tester.pumpAndSettle();
    await tester.tap(send);
    await tester.pumpAndSettle();
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(sent, hasLength(2));
    expect(sent.first['users'], ['a@x', 'b@x']);
    expect(sent.first['repeat'], 0);
    expect(sent.first['request_key'], sent.last['request_key']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the sender sees who opened it, a receiver does not', (
    tester,
  ) async {
    final order = <String, dynamic>{
      'title': 'جرد',
      'message': 'ابعت الجرد',
      'enabled': 1,
      'schedule': 'كل يوم الساعة 9:00 ص',
      'people': [
        {'label': 'أحمد', 'seen': true, 'last_seen': '2026-12-28 10:15:00.123'},
        {'label': 'هاني', 'seen': false, 'status': 'لم يُشاهَد بعد'},
      ],
    };
    await _pump(
      tester,
      Scaffold(body: StaffOrderView(order: order, given: true)),
    );
    expect(find.text('شاهده 1 من 2'), findsOneWidget);
    expect(find.text('شاهده في 2026-12-28 10:15'), findsOneWidget);
    expect(find.text('لم يُشاهَد بعد'), findsOneWidget);

    await _pump(
      tester,
      Scaffold(body: StaffOrderView(order: order, given: false)),
    );
    expect(find.text('هاني'), findsNothing);
    expect(find.text('إيقاف'), findsNothing);
  });
}
