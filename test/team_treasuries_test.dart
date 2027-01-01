import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/screens/team_treasuries_screen.dart';

Map<String, dynamic> box(String label, num balance, [String c = 'EGP']) => {
  'name': label,
  'label': label,
  'account': label,
  'currency': c,
  'balance': balance,
};

void main() {
  test('currencies are never added together', () {
    expect(treasuryTotals([box('a', 5), box('b', -2), box('c', 7, 'USD')]), {
      'EGP': 3,
      'USD': 7,
    });
  });

  testWidgets('reps and their treasuries, largest first, on a small phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: TeamTreasuriesList(
              savedAt: DateTime(2026, 12, 23, 9, 5),
              reps: [
                {
                  'label': 'مندوب صغير',
                  'treasuries': [box('بنك', 0), box('محفظة', 100)],
                },
                {
                  'label': 'مندوب كبير',
                  'treasuries': [box('نقدي', 1234567.5)],
                },
                {'label': 'بدون', 'treasuries': <Map<String, dynamic>>[]},
              ],
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    double y(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(y('مندوب كبير'), lessThan(y('مندوب صغير')));
    expect(y('محفظة'), lessThan(y('بنك')));
    expect(find.text('1,234,667.50 EGP'), findsOneWidget);
    expect(find.text('لا توجد خزائن مربوطة بهذا المندوب'), findsOneWidget);
    expect(find.textContaining('2026-12-23 09:05'), findsOneWidget);
  });
}
