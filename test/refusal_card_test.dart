import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/services/erp_service.dart';
import 'package:red_erp/theme/app_theme.dart';
import 'package:red_erp/widgets/refusal_card.dart';

void main() {
  test('what the server said picks the drawing', () {
    const said = {
      'العميل س ليس له سقف دين معتمد': Refusal.noLimit,
      'Credit limit has been crossed': Refusal.limit,
      'لا يمكن تسجيل زيارة بدون الموقع. شغّل GPS': Refusal.location,
      'رقم الإيصال مستخدم من قبل': Refusal.number,
      '5 units of X needed in Y': Refusal.stock,
      'الزيارة خارج نطاقك': Refusal.permission,
      'شيء آخر': Refusal.other,
    };
    said.forEach((text, kind) => expect(Refusal.of(text), kind, reason: text));
  });

  testWidgets('the drawing starts over for as long as it is shown', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: RefusalDrawing(Refusal.stock))),
    );
    RefusalPainter now() =>
        tester
                .widgetList<CustomPaint>(find.byType(CustomPaint))
                .map((w) => w.painter)
                .firstWhere((p) => p is RefusalPainter)!
            as RefusalPainter;
    expect(now().t, 0);
    for (var round = 0; round < 3; round++) {
      await tester.pump(const Duration(seconds: 2));
      expect(now().t, 1);
      final beat = now().beat;
      await tester.pump(const Duration(seconds: 1));
      expect((now().t, now().beat == beat), (1, false));
      await tester.pump(const Duration(milliseconds: 1900));
      expect(now().t, lessThan(0.5));
      await tester.pump(const Duration(milliseconds: 100));
    }
  });

  testWidgets('only a refusal is shown, and its action runs', (tester) async {
    // The drawing never rests, so nothing would settle.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late BuildContext page;
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => MediaQuery.withClampedTextScaling(
          minScaleFactor: 1.4,
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: child!,
          ),
        ),
        home: Builder(
          builder: (context) {
            page = context;
            return const Scaffold();
          },
        ),
      ),
    );
    expect(showServerRefusal(page, const ErpException('انقطع')), isFalse);
    expect(showServerRefusal(page, StateError('x')), isFalse);

    var went = 0;
    expect(
      showServerRefusal(
        page,
        const ErpException('ليس له سقف دين معتمد', serverRejected: true),
        action: (kind) =>
            kind == Refusal.noLimit ? ('إلى التحصيل', () => went++) : null,
      ),
      isTrue,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('سجّل التحصيل أولًا'), findsOneWidget);
    await tester.ensureVisible(find.text('إلى التحصيل'));
    await tester.tap(find.text('إلى التحصيل'));
    await tester.pumpAndSettle();
    expect(went, 1);
    expect(find.byType(RefusalCard), findsNothing);
    expect(tester.takeException(), isNull);
  });

  // Run with --dart-define=SHOT=<file.png> to look at the drawings.
  const shot = String.fromEnvironment('SHOT');
  testWidgets('picture of the drawings', skip: shot.isEmpty, (tester) async {
    await tester.runAsync(() async {
      for (final style in ['regular', '500', '600', '700', '800']) {
        final weight = style == 'regular' ? 'Regular' : 'Bold';
        final file = File('assets/fonts/IBMPlexSansArabic-$weight.ttf');
        final bytes = ByteData.sublistView(file.readAsBytesSync());
        await (FontLoader(
          'IBMPlexSansArabic_$style',
        )..addFont(Future.value(bytes))).load();
      }
    });
    tester.view.physicalSize = const Size(1000, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.theme,
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              backgroundColor: AppColors.white,
              body: Wrap(
                children: [
                  for (final kind in Refusal.values)
                    SizedBox(
                      width: 250,
                      height: 200,
                      child: Column(
                        children: [
                          CustomPaint(
                            size: const Size(240, 150),
                            painter: RefusalPainter(kind, 1),
                          ),
                          Text(kind.title),
                        ],
                      ),
                    ),
                  for (final t in [0.2, 0.5, 0.7, 0.85])
                    CustomPaint(
                      size: const Size(250, 150),
                      painter: RefusalPainter(Refusal.limit, t),
                    ),
                  const SizedBox(
                    width: 400,
                    height: 430,
                    child: RefusalCard(
                      kind: Refusal.limit,
                      message:
                          'لا يمكن إصدار الفاتورة لأنها تتجاوز سقف الدين المسموح لهذا العميل.',
                      lines: [
                        ('سقف الدين المسموح', '10,000 ج.م'),
                        ('الإجمالي بعد الفاتورة', '12,500.00 ج.م'),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.runAsync(() async {
      final image =
          await (key.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(shot).writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  });
}
