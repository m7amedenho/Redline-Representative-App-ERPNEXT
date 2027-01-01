import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:red_erp/local_db/app_database.dart';
import 'package:red_erp/screens/all_sales_invoices_screen.dart';
import 'package:red_erp/screens/due_invoices_screen.dart';
import 'package:red_erp/screens/sales_invoice_screen.dart';
import 'package:red_erp/services/auth_service.dart';
import 'package:red_erp/services/cache_service.dart';
import 'package:red_erp/services/erp_service.dart';
import 'package:red_erp/services/secure_store.dart';
import 'package:red_erp/theme/app_theme.dart';
import 'package:red_erp/utils/attachment_draft.dart';
import 'package:red_erp/utils/due_reminders.dart';
import 'package:red_erp/utils/form_draft.dart';
import 'package:red_erp/widgets/draft_notice.dart';
import 'package:red_erp/widgets/money_flight.dart';
import 'package:red_erp/widgets/reminder_sheet.dart';

class _Store implements SecureStore {
  final values = {
    'red_erp_domain': 'https://example.test',
    'red_erp_access_token': 'x',
  };
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> delete(String key) async => values.remove(key);
}

class _Server implements HttpClientAdapter {
  _Server(this.answer);
  final Object? Function(Uri uri) answer;
  final asked = <Uri>[];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    asked.add(options.uri);
    return ResponseBody.fromString(
      jsonEncode(answer(options.uri)),
      200,
      headers: {
        'content-type': ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Run with `--dart-define=SHOTS=folder` to look at the screens.
const _shots = String.fromEnvironment('SHOTS');

void main() {
  final key = GlobalKey();

  Future<void> show(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (_shots.isNotEmpty) {
      await tester.runAsync(() async {
        final root = Platform.environment['FLUTTER_ROOT'];
        final icons = File(
          '$root/bin/cache/artifacts/material_fonts/'
          'MaterialIcons-Regular.otf',
        );
        if (icons.existsSync()) {
          final bytes = ByteData.sublistView(icons.readAsBytesSync());
          await (FontLoader(
            'MaterialIcons',
          )..addFont(Future.value(bytes))).load();
        }
        for (final style in ['regular', '500', '600', '700', '800']) {
          final weight = style == 'regular' ? 'Regular' : 'Bold';
          final bytes = ByteData.sublistView(
            File(
              'assets/fonts/IBMPlexSansArabic-$weight.ttf',
            ).readAsBytesSync(),
          );
          await (FontLoader(
            'IBMPlexSansArabic_$style',
          )..addFont(Future.value(bytes))).load();
        }
      });
    }
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _shots.isEmpty ? null : AppTheme.theme,
          builder: (_, child) =>
              Directionality(textDirection: TextDirection.rtl, child: child!),
          home: screen,
        ),
      ),
    );
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> shoot(WidgetTester tester, String name) async {
    if (_shots.isEmpty) return;
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_shots/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  _Server serve(Object? Function(Uri uri) answer) {
    AuthService.debugOverrideStore(_Store());
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    CacheService.useTestDatabase(db);
    addTearDown(db.close);
    final server = _Server(answer);
    ErpService.debugOverrideDio(Dio()..httpClientAdapter = server);
    return server;
  }

  testWidgets('due invoices: total, urgency and search', (tester) async {
    String day(int from) => DateUtils.dateOnly(
      DateTime.now(),
    ).add(Duration(days: from, hours: 12)).toIso8601String().substring(0, 10);
    Map<String, dynamic> due(String n, String who, int days, num amount) => {
      'name': n,
      'customer': who,
      'customerLabel': who,
      'dueDate': day(days),
      'outstandingAmount': amount,
      'currency': 'EGP',
      'territory': days.isEven ? 'خط أ' : 'خط ب',
    };
    serve(
      (uri) => uri.path.endsWith('Customer')
          ? {
              'data': [
                {'name': 'محل النور', 'mobile_no': '+20-1000000001'},
                {'name': 'محل السلام', 'mobile_no': ''},
              ],
            }
          : {
              'message': [
                due('INV-0001', 'محل النور', -12, 18250),
                due('INV-0002', 'مؤسسة الأمل للتجارة والتوريدات', 0, 4300.5),
                due('INV-0003', 'محل السلام', 5, 120000),
                due('INV-0004', 'محل الهدى', 40, 950),
              ],
            },
    );
    await show(tester, const DueInvoicesScreen());
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('143,500.50 ج.م'), findsOneWidget);
    expect(find.text('متأخرة 12 يومًا'), findsOneWidget);
    expect(find.text('تستحق اليوم'), findsOneWidget);
    // Only the one whose number is known.
    expect(find.text('اتصال'), findsOneWidget);
    expect(find.text('واتساب'), findsOneWidget);
    await shoot(tester, 'due');

    await tester.tap(find.text('متأخر'));
    await tester.pump();
    expect(find.text('محل السلام'), findsNothing);
    expect(find.text('18,250.00 ج.م'), findsNWidgets(2));
  });

  testWidgets('an old invoice is found on the server', (tester) async {
    Map<String, dynamic> invoice(String name, String who) => {
      'name': name,
      'customer_name': who,
      'customer': who,
      'grand_total': 1500,
      'modified': '2026-12-01 10:00:00',
      'docstatus': 0,
    };
    final server = serve((uri) {
      if (!uri.path.endsWith('/Sales Invoice') &&
          !uri.path.endsWith('/Sales%20Invoice')) {
        return {'data': <Object>[]};
      }
      return {
        'data': uri.queryParameters.containsKey('or_filters')
            ? [invoice('INV-OLD', 'محل قديم')]
            : [for (var i = 0; i < 100; i++) invoice('INV-$i', 'محل رقم $i')],
      };
    });
    await show(tester, const Scaffold(body: AllSalesInvoicesScreen()));
    await settle(tester);
    expect(find.text('محل قديم'), findsNothing);
    await tester.enterText(find.byType(TextField), 'قديم');
    await tester.pump();
    // Still looking: not yet said to be missing.
    expect(find.text('لا توجد فواتير مطابقة'), findsNothing);
    await tester.pump(const Duration(milliseconds: 600));
    await settle(tester);
    expect(find.text('محل قديم'), findsOneWidget);
    expect(
      server.asked.where((u) => u.queryParameters.containsKey('or_filters')),
      hasLength(1),
    );
  });

  testWidgets('the reminder sheet fits a small phone', (tester) async {
    await show(
      tester,
      const Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: ReminderSheet(
            current: DueReminders(auto: true, days: [3, 1], hour: 10),
          ),
        ),
      ),
    );
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('10:00 صباحًا'), findsOneWidget);
    await shoot(tester, 'reminders');
  });

  final item = {'item_code': 'IT-1', 'item_name': 'زيت ٤ لتر', 'qty': 3.0};
  Object? sales(Uri uri) {
    final path = Uri.decodeFull(uri.path);
    if (path.endsWith('/Sales Invoice/LAST') ||
        path.endsWith('/Sales Order/LAST')) {
      return {
        'data': {
          'posting_date': '2026-12-20',
          'transaction_date': '2026-12-20',
          'items': [
            item,
            {...item, 'qty': 2.0},
            {'item_code': 'GONE', 'item_name': 'قديم', 'qty': 1.0},
          ],
        },
      };
    }
    if (path.endsWith('/Sales Invoice') || path.endsWith('/Sales Order')) {
      return {
        'data': '${uri.queryParameters['order_by']}'.startsWith('creation')
            ? [
                {'name': 'LAST'},
              ]
            : <Object>[],
      };
    }
    if (path.endsWith('/Item')) {
      return {
        'data': uri.queryParameters['filters']!.contains('disabled')
            ? [
                {'name': 'IT-1'},
              ]
            : <Object>[],
      };
    }
    if (path.endsWith('/Customer/C-1')) {
      return {
        'data': {'name': 'C-1', 'default_price_list': 'بيع'},
      };
    }
    if (path.endsWith('/Item Price')) {
      return {
        'data': [
          {'price_list_rate': 100},
        ],
      };
    }
    return {'data': <Object>[]};
  }

  Future<void> keep(String form, Map<String, dynamic> extra) =>
      CacheService.put('FormDraft', '|$form', [
        {
          'customer': {'name': 'C-1', 'label': 'محل النور', 'subtitle': null},
          'lines': <Object>[],
          'deliveryDate': '2027-01-10T00:00:00.000',
          'paymentTerms': null,
          'termsTemplate': null,
          'terms': '',
          'files': <Object>[],
          ...extra,
        },
      ]);

  Future<Map<String, dynamic>?> kept(WidgetTester tester, String form) async =>
      (await tester.runAsync(() => FormDraft.peek(form)))?.data;

  final invoice = {
    'paperNumber': '551',
    'sourceDoc': null,
    'sourceCompany': null,
    'isReturn': false,
  };

  testWidgets('an unfinished invoice comes back as it was', (tester) async {
    AttachmentDraft.debugFolder = Directory.systemTemp;
    addTearDown(() => AttachmentDraft.debugFolder = null);
    serve(sales);
    await tester.runAsync(
      () => keep('sales-invoice', {
        ...invoice,
        'lines': [
          {
            'itemCode': 'IT-1',
            'itemName': 'زيت ٤ لتر',
            'qty': 7.0,
            'unitPrice': 100,
            'priceStatus': null,
            'warehouse': 'مخزن',
            'batchNo': 'B-9',
            'batchAvailableQty': 9,
            'batchExpiryDate': null,
            'hasSerialNo': false,
            'serialNos': <Object>[],
            'sourceRow': {'so_detail': 'x'},
          },
        ],
      }),
    );
    await show(tester, const SalesInvoiceScreen());
    // The whole page at once.
    tester.view.physicalSize = const Size(360, 1800);
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('تابع من حيث توقفت'), findsOneWidget);
    expect(find.text('محل النور'), findsOneWidget);
    expect(find.text('551'), findsOneWidget);
    await shoot(tester, 'draft');

    // What is typed next is kept as well, without saving anything.
    await tester.enterText(find.text('551'), '552');
    await tester.pump(const Duration(milliseconds: 500));
    await settle(tester);
    final data = await kept(tester, 'sales-invoice');
    expect(data!['paperNumber'], '552');
    final line = (data['lines'] as List).single as Map;
    expect(line['qty'], 7.0);
    expect(line['batchNo'], 'B-9');
    expect(line['sourceRow'], {'so_detail': 'x'});

    await tester.tap(find.text('بدء جديد'));
    await settle(tester);
    await tester.tap(find.text('البدء من جديد'));
    await settle(tester);
    expect(find.text('552'), findsNothing);
    expect(find.textContaining('تابع من حيث توقفت'), findsNothing);
    expect(await kept(tester, 'sales-invoice'), isNull);
  });

  testWidgets('the last invoice is repeated at a tap', (tester) async {
    AttachmentDraft.debugFolder = Directory.systemTemp;
    addTearDown(() => AttachmentDraft.debugFolder = null);
    serve(sales);
    await tester.runAsync(
      () => keep('sales-invoice', {...invoice, 'lines': <Object>[]}),
    );
    await show(tester, const SalesInvoiceScreen());
    tester.view.physicalSize = const Size(360, 1800);
    await settle(tester);
    await tester.ensureVisible(find.text('تكرار آخر فاتورة للعميل'));
    await shoot(tester, 'repeat');
    await tester.tap(find.text('تكرار آخر فاتورة للعميل'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    final lines = (await kept(tester, 'sales-invoice'))!['lines'] as List;
    expect(lines.single['qty'], 5.0);
    expect(lines.single['unitPrice'], 100);
    expect(find.textContaining('2026-12-20'), findsOneWidget);
    expect(find.textContaining('(1)'), findsOneWidget);
  });

  testWidgets('an order is billed; an unfinished invoice is asked about', (
    tester,
  ) async {
    AttachmentDraft.debugFolder = Directory.systemTemp;
    addTearDown(() => AttachmentDraft.debugFolder = null);
    final order = {
      'customer': 'C-2',
      'customer_name': 'مزرعة الأمل',
      'company': 'C',
      'items': [
        {...item, 'so_detail': 'row-1', 'sales_order': 'SO-7'},
      ],
    };
    serve((uri) {
      final path = Uri.decodeFull(uri.path);
      if (path.endsWith('make_sales_invoice')) return {'message': order};
      if (path.endsWith('/Sales Order/SO-7')) return {'data': order};
      return sales(uri);
    });
    await show(tester, const SalesInvoiceScreen(order: 'SO-7'));
    await settle(tester);
    expect(find.text('مزرعة الأمل'), findsWidgets);
    expect(find.text('توجد فاتورة لم تكتمل'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);

    for (final goOn in [true, false]) {
      await tester.runAsync(() => keep('sales-invoice', invoice));
      await show(tester, const SalesInvoiceScreen(order: 'SO-7'));
      await settle(tester);
      expect(find.text('توجد فاتورة لم تكتمل'), findsOneWidget);
      await tester.tap(
        find.text(goOn ? 'متابعة الفاتورة' : 'حذفها وفوترة الطلبية'),
      );
      await settle(tester);
      expect(find.text(goOn ? 'محل النور' : 'مزرعة الأمل'), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    }
  });

  testWidgets('the home screen offers to go on with it', (tester) async {
    serve(sales);
    await tester.runAsync(() => keep('sales-invoice', invoice));
    await show(tester, const Scaffold(body: DraftCards()));
    await settle(tester);
    expect(find.text('فاتورة لم تكتمل'), findsOneWidget);
    expect(find.textContaining('محل النور'), findsOneWidget);
  });

  testWidgets('the same request keeps its key until it changes', (
    tester,
  ) async {
    serve(sales);
    var number = '1';
    await tester.runAsync(() async {
      final first = FormDraft('sales-invoice', () => {'paper': number});
      await first.load();
      final key = await first.requestKey({'paper': number});
      first
        ..sent()
        ..dispose();
      // The app was closed before the answer came.
      final again = FormDraft('sales-invoice', () => {'paper': number});
      expect((await again.load())!.data['paper'], '1');
      expect(await again.requestKey({'paper': number}), key);
      number = '2';
      expect(await again.requestKey({'paper': number}), isNot(key));
      await again.finish();
      again.touch();
      await again.flush();
      again.sent();
      expect(await FormDraft.peek('sales-invoice'), isNull);
      again.dispose();
    });
  });

  testWidgets('a saved invoice is not offered again', (tester) async {
    var arrived = false;
    serve(
      (uri) => {
        'data': arrived && '$uri'.contains('custom_field_request_key')
            ? [
                {'name': 'INV-1'},
              ]
            : <Object>[],
      },
    );
    Future<Object?> offered() => FormDraft.peek('sales-invoice');
    await tester.runAsync(() async {
      // Saved, then the screen is closed and opened again.
      final draft = FormDraft('sales-invoice', () => {'paper': '1'});
      await draft.load();
      final key = await draft.requestKey({'paper': '1'});
      // Nor while it is still on its way.
      expect(await offered(), isNull);
      // A new one begun meanwhile is not lost with it.
      final next = FormDraft('sales-invoice', () => {'paper': '2'});
      await next.load();
      await next.flush();
      await draft.finish();
      draft.sent();
      draft.dispose();
      expect((await FormDraft.peek('sales-invoice'))!.data['paper'], '2');

      // Refused or unanswered: still there to be corrected.
      expect(await next.requestKey({'paper': '2'}), isNot(key));
      next.sent();
      expect(await offered(), isNotNull);

      // The phone died after it reached the server, before the answer.
      arrived = true;
      expect(await offered(), isNull);
      arrived = false;
      expect(await offered(), isNull);
      next.dispose();
    });
  });

  testWidgets('the money flies over the document that opens', (tester) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
            body: TextButton(
              onPressed: () {
                context.push('/doc');
                MoneyFlight.show(context, 'تم تسجيل المصروف');
              },
              child: const Text('حفظ'),
            ),
          ),
        ),
        GoRoute(
          path: '/doc',
          builder: (context, _) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => context.pop(),
                child: const Text('المستند'),
              ),
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await show(tester, const SizedBox());
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp.router(
          debugShowCheckedModeBanner: false,
          theme: _shots.isEmpty ? null : AppTheme.theme,
          routerConfig: router,
        ),
      ),
    );
    await tester.tap(find.text('حفظ'));
    await tester.pump();
    for (var i = 1; i <= 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('تم تسجيل المصروف'), findsOneWidget);
      await shoot(tester, 'money$i');
      // The document below can be used all along.
      if (i == 8) expect(find.text('المستند').hitTestable(), findsOneWidget);
    }
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(find.text('تم تسجيل المصروف'), findsNothing);
    expect(find.text('المستند'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
