import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/utils/activity_report.dart';
import 'package:red_erp/widgets/visit_map.dart';

void main() {
  testWidgets('switches between streets and satellite pictures', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VisitMap(
            data: ActivityData({
              'visits': [
                {
                  'name': 'V-1',
                  'point': [30.0, 31.0],
                },
              ],
            }),
          ),
        ),
      ),
    );
    List<String?> tiles() => tester
        .widgetList<TileLayer>(find.byType(TileLayer))
        .map((t) => t.urlTemplate)
        .toList();
    expect(tiles().single, contains('openstreetmap'));
    await tester.tap(find.text('قمر صناعي'));
    await tester.pump();
    expect(tiles().first, contains('World_Imagery'));
    expect(find.textContaining('Esri'), findsOneWidget);
    await tester.tap(find.text('خريطة عادية'));
    await tester.pump();
    expect(tiles().single, contains('openstreetmap'));
    await tester.pumpWidget(const SizedBox());
  });
}
