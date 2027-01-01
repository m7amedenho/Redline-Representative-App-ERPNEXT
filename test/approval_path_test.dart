import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/widgets/approval_path.dart';

void main() {
  const states = [
    'مسودة',
    'في انتظار مدير المنطقة',
    'في انتظار الحسابات',
    'في انتظار المدير العام',
    'مطلوب تعديل',
    'معتمد نهائيا',
    'مرفوض',
    'معتمد (مكتب)',
  ];
  List<StepKind> kinds(String? current, [String? origin]) => [
    for (final (_, kind) in approvalPath(states, current, origin)) kind,
  ];
  List<String> names(String? current, [String? origin]) => [
    for (final (name, _) in approvalPath(states, current, origin)) name,
  ];

  test('neither a refusal nor a change is part of the usual way', () {
    expect(names('في انتظار الحسابات'), [
      'مسودة',
      'في انتظار مدير المنطقة',
      'في انتظار الحسابات',
      'في انتظار المدير العام',
      'معتمد نهائيا',
    ]);
    expect(kinds('في انتظار الحسابات'), [
      StepKind.done,
      StepKind.done,
      StepKind.current,
      StepKind.waiting,
      StepKind.waiting,
    ]);
  });

  test('approved ends the way, by the office too', () {
    expect(kinds('معتمد نهائيا').last, StepKind.approved);
    expect(names('معتمد (مكتب)').last, 'معتمد (مكتب)');
    expect(names('معتمد (مكتب)'), isNot(contains('معتمد نهائيا')));
  });

  test('a refusal stands where it happened, and nothing follows it', () {
    expect(names('مرفوض', 'في انتظار مدير المنطقة'), [
      'مسودة',
      'في انتظار مدير المنطقة',
      'مرفوض',
    ]);
    expect(kinds('مرفوض', 'في انتظار مدير المنطقة').last, StepKind.refused);
    // Not known where it came from: no approval is claimed.
    expect(names('مرفوض'), ['مسودة', 'مرفوض']);
  });

  test('after a change the rest of the way is still ahead', () {
    expect(kinds('مطلوب تعديل', 'في انتظار مدير المنطقة'), [
      StepKind.done,
      StepKind.done,
      StepKind.edit,
      StepKind.waiting,
      StepKind.waiting,
      StepKind.waiting,
    ]);
  });

  test('a state that is not in the list claims nothing', () {
    expect(kinds(null).toSet(), {StepKind.waiting});
    expect(approvalPath(const [], 'x', null), isEmpty);
  });

  test('how long ago, in words', () {
    final now = DateTime(2027, 1, 2, 12);
    String ago(Duration gone) => sinceText(now.subtract(gone), now);
    expect(ago(const Duration(seconds: 5)), 'الآن');
    expect(ago(const Duration(minutes: 2)), 'منذ دقيقتين');
    expect(ago(const Duration(hours: 3)), 'منذ 3 ساعات');
    expect(ago(const Duration(hours: 30)), 'منذ يوم');
    expect(ago(const Duration(days: 12)), 'منذ 12 يومًا');
    expect(momentText(DateTime(2026, 12, 30, 0, 5)), '30/12، 12:05 ص');
  });

  testWidgets('a long history opens on its end, the rest at a tap', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: SingleChildScrollView(
            child: ApprovalPath(
              states: states,
              current: 'في انتظار الحسابات',
              moves: [
                for (var i = 0; i < 3; i++) ...[
                  (from: 'مسودة', to: 'مطلوب تعديل', by: 'م$i', at: null),
                  (
                    from: 'مطلوب تعديل',
                    to: 'في انتظار الحسابات',
                    by: 'ن$i',
                    at: null,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.text('م0'), findsNothing);
    expect(find.text('ن2'), findsOneWidget);
    await tester.tap(find.text('عرض السجل كاملًا'));
    await tester.pump();
    expect(find.text('م0'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('moves, stands still when asked to, and fits large writing', (
    tester,
  ) async {
    Widget page({required bool still}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          disableAnimations: still,
          textScaler: const TextScaler.linear(1.6),
        ),
        child: const Directionality(
          textDirection: TextDirection.rtl,
          child: Material(
            child: SingleChildScrollView(
              child: ApprovalPath(
                states: states,
                current: 'في انتظار الحسابات',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(page(still: false));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 3));
    expect(tester.hasRunningAnimations, isTrue);
    expect(find.text('بانتظار الموافقة'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(page(still: true));
    await tester.pumpAndSettle();
    expect(find.text('بانتظار الموافقة'), findsOneWidget);
  });
}
