import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:red_erp/screens/customer_registration_screen.dart';
import 'package:red_erp/widgets/leave_guard.dart';

void main() {
  late GoRouter router;
  var unsaved = false;
  VoidCallback? onBack;
  Future<void> Function()? onDiscard;

  // The button swiped to save never stops moving.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester, {Widget? form}) async {
    router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Text('الرئيسية')),
        GoRoute(
          path: '/form',
          builder: (_, _) =>
              form ??
              LeaveGuard(
                hasUnsaved: () => unsaved,
                onBack: onBack,
                onDiscard: onDiscard,
                child: Scaffold(appBar: AppBar(title: const Text('نموذج'))),
              ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    unawaited(router.push('/form'));
    await settle(tester);
  }

  setUp(() {
    unsaved = false;
    onBack = null;
    onDiscard = null;
  });

  testWidgets('an empty form closes at once', (tester) async {
    await open(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('الرئيسية'), findsOneWidget);
  });

  testWidgets('a filled form asks first', (tester) async {
    unsaved = true;
    await open(tester);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('متابعة الإدخال'));
    await tester.pumpAndSettle();
    expect(find.text('نموذج'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('خروج دون حفظ'));
    await tester.pumpAndSettle();
    expect(find.text('الرئيسية'), findsOneWidget);
  });

  testWidgets('a form kept on the phone may be left for later', (tester) async {
    unsaved = true;
    var discarded = 0;
    onDiscard = () async => discarded++;
    await open(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('إكمال لاحقًا'));
    await tester.pumpAndSettle();
    expect(find.text('الرئيسية'), findsOneWidget);
    expect(discarded, 0);

    unawaited(router.push('/form'));
    await settle(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('حذف'));
    await tester.pumpAndSettle();
    expect(find.text('الرئيسية'), findsOneWidget);
    expect(discarded, 1);
  });

  testWidgets('a saved form closes itself without asking', (tester) async {
    unsaved = true;
    await open(tester);
    Navigator.of(tester.element(find.text('نموذج'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('الرئيسية'), findsOneWidget);
  });

  testWidgets('Back goes to the previous step of a form', (tester) async {
    var steps = 0;
    onBack = () => steps++;
    await open(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(steps, 1);
    expect(find.text('نموذج'), findsOneWidget);
  });

  testWidgets('a customer being edited is asked about only when changed', (
    tester,
  ) async {
    await open(
      tester,
      form: const CustomerRegistrationScreen(
        editDoc: {'name': 'C1', 'customer_name': 'محل قديم'},
      ),
    );
    await tester.enterText(find.byType(TextFormField).first, 'محل جديد');
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('الخروج دون حفظ؟'), findsOneWidget);
    await tester.tap(find.text('متابعة الإدخال'));
    await settle(tester);
    await tester.enterText(find.byType(TextFormField).first, 'محل قديم');
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('الرئيسية'), findsOneWidget);
  });
}
