import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:red_erp/screens/customer_visits_screen.dart';
import 'package:red_erp/theme/app_theme.dart';
import 'package:red_erp/utils/activity_report.dart';
import 'package:red_erp/widgets/outage_notice.dart';
import 'package:red_erp/widgets/search_picker.dart';
import 'package:red_erp/widgets/visit_details.dart';

const _types = ['متابعة', 'تحصيل', newCustomerVisit];

Future<void> _pump(WidgetTester tester, Widget child, {double width = 390}) {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  return tester.pumpWidget(
    MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(body: child),
      ),
    ),
  );
}

/// Whether the swipe that saves the visit can be used.
bool _canSave(WidgetTester tester) => !tester
    .widgetList<IgnorePointer>(
      find.ancestor(
        of: find.text('اسحب لحفظ الزيارة'),
        matching: find.byType(IgnorePointer),
      ),
    )
    .any((w) => w.ignoring);

void main() {
  testWidgets('a new customer is written, not chosen', (tester) async {
    await _pump(tester, const LogVisitSheet(types: _types));
    await tester.pump();
    expect(find.text('اختر العميل'), findsOneWidget);
    expect(find.text('اسم العميل الجديد'), findsNothing);
    expect(_canSave(tester), isFalse);

    await tester.tap(find.text(newCustomerVisit));
    await tester.pump();
    expect(find.text('اختر العميل'), findsNothing);
    final fields = find.byType(TextFormField);
    expect(fields, findsNWidgets(2));

    await tester.enterText(fields.first, 'محل جديد');
    await tester.pump();
    expect(_canSave(tester), isFalse, reason: 'what happened is required');
    await tester.enterText(fields.last, 'عرضت الأصناف');
    await tester.pump();
    expect(_canSave(tester), isTrue);

    // It stands alone, and any other type needs a recorded customer.
    await tester.tap(find.text('متابعة'));
    await tester.pump();
    expect(find.text('اختر العميل'), findsOneWidget);
    expect(_canSave(tester), isFalse);
  });

  testWidgets('a visit to a known customer cannot be to a new one', (
    tester,
  ) async {
    await _pump(
      tester,
      const LogVisitSheet(
        types: _types,
        presetCustomer: PickedRecord(name: 'C1', label: 'محل معروف'),
      ),
    );
    await tester.pump();
    expect(find.text(newCustomerVisit), findsNothing);
    expect(_canSave(tester), isFalse, reason: 'no type was chosen');
    await tester.tap(find.text('متابعة'));
    await tester.pump();
    expect(_canSave(tester), isTrue);
  });

  test('new customers are counted by the name written for them', () {
    Map<String, dynamic> visit(String name, String? customer, String label) => {
      'name': name,
      'customer': customer,
      'customer_name': label,
    };
    final data = ActivityData({
      'visits': [
        visit('1', '', 'أ'),
        visit('2', null, 'ب'),
        visit('3', 'C1', 'ج'),
        visit('4', 'C1', 'ج'),
      ],
    });
    expect(data.customers, 3);
    expect(customerOf(data.visits.first), 'أ');
  });

  testWidgets('the visit page shows the written name and no statement', (
    tester,
  ) async {
    await _pump(
      tester,
      const SingleChildScrollView(
        child: VisitDetailsView(
          doc: {
            'name': 'CV-1',
            'customer_name': 'محل جديد',
            'visit_type': newCustomerVisit,
            'visit_datetime': '2026-12-29 10:00:00',
          },
          more: {'number': 1, 'customer_name': 'محل جديد'},
          showTiles: false,
        ),
      ),
    );
    expect(find.textContaining('محل جديد', findRichText: true), findsWidgets);
    expect(find.text('كشف حساب العميل'), findsNothing);
    expect(find.text('التحصيل'), findsNothing);
  });

  test('a weak signal is never called an outage', () async {
    Future<(bool?, int)> ask(
      bool network,
      List<bool> internet,
      List<bool> server,
    ) async {
      var i = 0, s = 0;
      final result = await OutageNotice.outage(
        network: () async => network,
        internet: () async => internet[i++],
        server: () async => server[s++],
      );
      return (result, s);
    }

    expect(await ask(false, [], []), (true, 0));
    expect(await ask(true, [true, true], [false, false]), (false, 2));
    // Slow for everything, from the start or at the second look.
    expect(await ask(true, [false], [false]), (null, 1));
    expect(await ask(true, [true, false], [false, false]), (null, 2));
    // The server answered after all.
    expect(await ask(true, [true], [true]), (null, 1));
    expect(await ask(true, [true, true], [false, true]), (null, 2));
  });

  testWidgets('the outage notice outlives the form that was saved', (
    tester,
  ) async {
    // The drawing never rests, so nothing would settle.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    var opened = 0;
    // The same kind of router as the app: Back reaches the two differently.
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Text('الرئيسية')),
        GoRoute(path: '/form', builder: (_, _) => const Text('نموذج')),
      ],
    );
    addTearDown(router.dispose);
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        builder: (_, child) => Directionality(
          textDirection: TextDirection.rtl,
          child: OutageNotice(onQueue: () => opened++, child: child!),
        ),
      ),
    );
    unawaited(router.push('/form'));
    await tester.pumpAndSettle();

    OutageNotice.showFor(noNetwork: false);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('الرئيسية'), findsOneWidget);
    expect(find.text('تعذّر الاتصال بالخادم'), findsOneWidget);
    expect(find.textContaining('قائمة الانتظار، '), findsOneWidget);

    await tester.ensureVisible(find.text('عرض قائمة الانتظار'));
    await tester.tap(find.text('عرض قائمة الانتظار'));
    await tester.pump();
    expect(opened, 1);
    expect(find.text('تعذّر الاتصال بالخادم'), findsNothing);

    // Back closes the notice, not the page under it.
    unawaited(router.push('/form'));
    await tester.pumpAndSettle();
    OutageNotice.showFor(noNetwork: true);
    await tester.pump();
    expect(find.text('لا يوجد اتصال بالإنترنت'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('لا يوجد اتصال بالإنترنت'), findsNothing);
    expect(find.text('نموذج'), findsOneWidget);
  });

  // Run with --dart-define=SHOT=<file.png> to look at the notice.
  const shot = String.fromEnvironment('SHOT');
  testWidgets('picture of the notice', skip: shot.isEmpty, (tester) async {
    await tester.runAsync(() async {
      // The names google_fonts gives the app's own font files.
      for (final style in ['regular', '500', '600', '700', '800']) {
        final weight = style == 'regular' ? 'Regular' : 'Bold';
        final file = File('assets/fonts/IBMPlexSansArabic-$weight.ttf');
        final bytes = ByteData.sublistView(file.readAsBytesSync());
        await (FontLoader(
          'IBMPlexSansArabic_$style',
        )..addFont(Future.value(bytes))).load();
      }
    });
    tester.view.physicalSize = const Size(390, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.theme,
          builder: (_, child) => Directionality(
            textDirection: TextDirection.rtl,
            child: OutageNotice(onQueue: () {}, child: child!),
          ),
          home: const Scaffold(),
        ),
      ),
    );
    OutageNotice.showFor(noNetwork: false);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.runAsync(() async {
      final image =
          await (key.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(shot).writeAsBytesSync(bytes!.buffer.asUint8List());
    });
    OutageNotice.hide();
  });
}
