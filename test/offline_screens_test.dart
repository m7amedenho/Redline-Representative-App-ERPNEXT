import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:red_erp/local_db/app_database.dart';
import 'package:red_erp/screens/document_detail_screen.dart';
import 'package:red_erp/screens/material_request_screen.dart';
import 'package:red_erp/screens/payment_entry_screen.dart';
import 'package:red_erp/screens/sales_invoice_screen.dart';
import 'package:red_erp/screens/sales_order_screen.dart';
import 'package:red_erp/services/auth_service.dart';
import 'package:red_erp/services/cache_service.dart';
import 'package:red_erp/services/erp_service.dart';
import 'package:red_erp/services/prefetch_service.dart';
import 'package:red_erp/services/secure_store.dart';
import 'package:red_erp/services/site_settings.dart';
import 'package:red_erp/services/sync_engine.dart';
import 'package:red_erp/services/sync_status_service.dart';
import 'package:red_erp/theme/app_theme.dart';
import 'package:red_erp/widgets/form_parts.dart';
import 'package:red_erp/widgets/item_picker.dart';
import 'package:red_erp/widgets/swipe_to_confirm_button.dart';

class _Store implements SecureStore {
  final data = <String, String>{
    'red_erp_domain': 'https://erp.example.com',
    'red_erp_access_token': 'AT',
    'red_erp_refresh_token': 'RT',
    'red_erp_session_user': 'https://erp.example.com|rep@x.com',
    'red_erp_cached_profile': jsonEncode({
      'user': 'rep@x.com',
      'name': 'rep@x.com',
      'full_name': 'مندوب',
      'roles': ['WF - Sales Rep'],
    }),
  };
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

/// A site with one customer and two items, one of them in batches.
class _Server implements HttpClientAdapter {
  bool down = false;
  final posted = <String>[];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    await body?.drain<void>();
    if (down) throw const SocketException('no route to host');
    if (o.method == 'POST') posted.add(o.path);
    return ResponseBody.fromString(
      jsonEncode(_answer(Uri.decodeFull(o.path), '${o.queryParameters}')),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  Object _answer(String path, String query) {
    Object rows(List<Map<String, Object?>> rows) => {'data': rows};
    if (path.endsWith('site_features')) {
      return {
        'message': {'field_operations': true},
      };
    }
    if (path.endsWith('my_companies')) {
      return {
        'message': {
          'companies': ['الشركة'],
          'default': 'الشركة',
        },
      };
    }
    if (path.endsWith('get_batch_qty')) {
      return {
        'message': [
          {
            'batch_no': 'B-1',
            'qty': 7,
            'warehouse': 'CAR',
            'expiry_date': null,
          },
        ],
      };
    }
    if (path.endsWith('mobile_team.stock_balance')) {
      return {
        'message': [
          for (final (code, qty) in [('I-1', 12), ('I-2', 7)])
            {'item_code': code, 'warehouse': 'CAR', 'qty': qty, 'uom': 'عبوة'},
          {'item_code': 'I-1', 'warehouse': 'OTHER', 'qty': 90, 'uom': 'عبوة'},
        ],
      };
    }
    if (path.endsWith('make_sales_return')) {
      return {
        'message': {
          'company': 'الشركة',
          'customer': 'C-1',
          'customer_name': 'محل السلام',
          'is_return': 1,
          'return_against': 'INV-1',
          'items': [
            {
              'item_code': 'I-1',
              'item_name': 'مبيد أول',
              'qty': -20,
              'rate': 50,
              'uom': 'عبوة',
              'warehouse': 'CAR',
              'sales_invoice_item': 'ROW-1',
            },
          ],
        },
      };
    }
    if (path.endsWith('get_pending_transfers')) {
      return {
        'message': [
          {
            'name': 'STE-1',
            'posting_date': '2026-12-30',
            'items': [
              {'item_code': 'I-1', 'item_name': 'مبيد أول', 'qty': 5},
            ],
          },
        ],
      };
    }
    if (path.endsWith('field_delivery.inbox')) {
      return {
        'message': [
          {
            'name': 'N-1',
            'subject': 'تمت الموافقة على الفاتورة',
            'type': 'Alert',
            'read': 0,
            'creation': '2026-12-30 10:00:00',
          },
        ],
      };
    }
    return switch (path.split('/api/resource/').last) {
      'Sales Invoice' when query.contains('is_opening') => rows([
        {
          'name': 'INV-1',
          'customer': 'C-1',
          'customer_name': 'محل السلام',
          'grand_total': 1000,
          'posting_date': '2026-12-20',
          'custom_رقم_الفاتورة_الورقية': '55',
        },
      ]),
      'Sales Invoice' when query.contains('workflow_state') => rows([
        {
          'name': 'INV-9',
          'customer': 'C-1',
          'customer_name': 'محل السلام',
          'grand_total': 700,
          'docstatus': 1,
          'modified': '2026-12-30 10:00:00',
        },
      ]),
      'Sales Invoice/INV-9' => {
        'data': {
          'doctype': 'Sales Invoice',
          'name': 'INV-9',
          'docstatus': 1,
          'customer': 'C-1',
          'customer_name': 'محل السلام',
          'due_date': '2027-01-30',
          'grand_total': 700,
          'outstanding_amount': 700,
          'modified': '2026-12-30 10:00:00',
          'items': [
            {'item_code': 'I-1', 'item_name': 'مبيد أول', 'qty': 14},
          ],
        },
      },
      'Issue' => rows([
        {'name': 'ISS-1', 'subject': 'طلب كتالوج', 'status': 'Open'},
      ]),
      'Warehouse' => rows([
        {'name': 'CAR', 'warehouse_name': 'سيارة ١'},
      ]),
      'Sales Person' => rows([
        {'name': 'SP-1'},
      ]),
      'Sales Person/SP-1' => {
        'data': {'name': 'SP-1', 'custom_car_warehouse': 'CAR'},
      },
      'Batch' => rows([
        {'name': 'B-1', 'item': 'I-2'},
      ]),
      'Territory' => rows([
        {'name': 'خط ١', 'territory_manager': null},
      ]),
      'Customer' => rows([
        {
          'name': 'C-1',
          'customer_name': 'محل السلام',
          'territory': 'خط ١',
          'disabled': 0,
          'is_frozen': 0,
          'default_price_list': 'البيع',
        },
      ]),
      // Which of the return's goods have batches or serials: none.
      'Item' when query.contains('_no","=",1') => rows([]),
      'Item' => rows([
        {
          'name': 'I-1',
          'item_name': 'مبيد أول',
          'item_group': 'قطاع المبيدات - حشري',
          'stock_uom': 'عبوة',
          'has_batch_no': 0,
          'has_serial_no': 0,
        },
        {
          'name': 'I-2',
          'item_name': 'بذور ثان',
          'item_group': 'أصناف البذور',
          'stock_uom': 'عبوة',
          'has_batch_no': 1,
          'has_serial_no': 0,
        },
      ]),
      'Item Price' => rows([
        {'item_code': 'I-1', 'price_list': 'البيع', 'price_list_rate': 50},
        {'item_code': 'I-2', 'price_list': 'البيع', 'price_list_rate': 10},
      ]),
      'Selling Settings/Selling Settings' => {
        'data': {'selling_price_list': 'البيع'},
      },
      _ => {'message': [], 'data': []},
    };
  }
}

/// Run with `--dart-define=SHOTS=folder` to look at the screens.
const _shots = String.fromEnvironment('SHOTS');

Future<void> _loadFonts() async {
  Future<void> load(String family, String path) async {
    final bytes = ByteData.sublistView(File(path).readAsBytesSync());
    await (FontLoader(family)..addFont(Future.value(bytes))).load();
  }

  await load(
    'MaterialIcons',
    '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/'
        'material_fonts/MaterialIcons-Regular.otf',
  );
  for (final style in ['regular', '500', '600', '700', '800']) {
    await load(
      'IBMPlexSansArabic_$style',
      'assets/fonts/IBMPlexSansArabic-'
          '${style == 'regular' ? 'Regular' : 'Bold'}.ttf',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  SyncStatusService.disableBackgroundWorkForTests = true;
  final picture = GlobalKey();
  late Directory folder;
  late AppDatabase db;
  late _Server server;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('offline');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    CacheService.useTestDatabase(db);
    server = _Server();
    SiteSettings.debugRoot = Directory('${folder.path}/site');
    SiteSettings.instance.debugReset();
    AuthService.debugOverrideStore(_Store());
    AuthService.sessionEpoch++;
    AuthService.debugClearRoles();
    final dio = Dio(BaseOptions(validateStatus: (s) => s! < 500))
      ..httpClientAdapter = server;
    ErpService.debugOverrideDio(dio);
    AuthService.debugOverrideDio(
      Dio()..httpClientAdapter = (_Server()..down = true),
    );
    SyncEngine.debugUse(db);
  });
  tearDown(() async {
    await db.close();
    folder.deleteSync(recursive: true);
  });

  Future<void> settle(WidgetTester tester, [int times = 12]) async {
    for (var i = 0; i < times; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  /// The phone was filled at the office, then the server went away.
  Future<void> open(
    WidgetTester tester,
    Widget screen, {
    bool down = true,
    double height = 2000,
  }) async {
    if (_shots.isNotEmpty) await tester.runAsync(_loadFonts);
    tester.view.physicalSize = Size(400, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/geolocator'),
      (call) async => switch (call.method) {
        'isLocationServiceEnabled' => true,
        'checkPermission' => 3,
        'getCurrentPosition' => {
          'latitude': 30.0,
          'longitude': 31.0,
          'timestamp': DateTime.now().millisecondsSinceEpoch,
          'accuracy': 5.0,
          'altitude': 0.0,
          'heading': 0.0,
          'speed': 0.0,
          'speed_accuracy': 0.0,
        },
        _ => null,
      },
    );
    for (final plugin in const [
      'plugins.it_nomads.com/flutter_secure_storage',
      'plugins.flutter.io/path_provider',
      'dev.fluttercommunity.plus/connectivity',
    ]) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(plugin),
        (_) async => plugin.endsWith('path_provider')
            ? folder.path
            : plugin.endsWith('connectivity')
            ? ['wifi']
            : null,
      );
    }
    // A check begun by the test before may still be going on.
    for (var i = 0; i < 30 && !SyncStatusService().isOnline; i++) {
      await tester.runAsync(SyncStatusService().checkNow);
      await settle(tester, 1);
    }
    expect(SyncStatusService().isOnline, isTrue);
    List<Object?>? saved;
    for (var i = 0; i < 30 && saved == null; i++) {
      await tester.runAsync(PrefetchService.warmCachesOnce);
      saved = (await tester.runAsync(
        () => CacheService.read('Item_master', 'master'),
      ))?.rows;
      if (saved == null) await settle(tester, 1);
    }
    expect(saved, isNotNull);
    server.down = down;
    await tester.pumpWidget(
      MaterialApp.router(
        debugShowCheckedModeBanner: false,
        theme: _shots.isEmpty ? null : AppTheme.theme,
        routerConfig: GoRouter(
          routes: [GoRoute(path: '/', builder: (_, _) => screen)],
        ),
        builder: (_, child) => RepaintBoundary(
          key: picture,
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: child!,
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> shoot(WidgetTester tester, String name) async {
    if (_shots.isEmpty) return;
    await tester.runAsync(() async {
      final boundary =
          picture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1.5);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_shots/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  Future<void> customer(WidgetTester tester) async {
    await tester.tap(find.text('اختر العميل'));
    await settle(tester);
    await tester.tap(find.text('محل السلام'));
    await settle(tester, 25);
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.byType(SwipeToConfirmButton));
    await settle(tester, 3);
    await tester.tap(find.text('تأكيد'));
    await settle(tester, 25);
  }

  Future<Map<String, dynamic>> queued(WidgetTester tester, String type) async {
    final jobs = (await tester.runAsync(() => db.select(db.syncJobs).get()))!;
    expect(jobs.map((j) => j.jobType), [type]);
    expect(server.posted, isEmpty);
    return jsonDecode(jobs.single.payload) as Map<String, dynamic>;
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  }

  testWidgets('an invoice is written and kept with no server', (tester) async {
    await open(tester, const SalesInvoiceScreen());
    await customer(tester);
    await tester.tap(find.text('إضافة صنف'));
    await settle(tester);
    // The price and what the car holds, this rep's car only.
    expect(find.text('المتوفر في السيارة: 12 عبوة'), findsOneWidget);
    expect(find.text('50.00 ج.م / عبوة'), findsOneWidget);
    await tester.tap(find.text('مبيد أول'));
    await tester.pump();
    await tester.tap(find.byTooltip('زيادة الكمية'));
    await tester.tap(find.text('بذور ثان'));
    await tester.pump();
    expect(find.text('الأصناف المختارة: 2'), findsOneWidget);
    expect(find.text('110.00 ج.م'), findsOneWidget);
    await shoot(tester, 'items');
    await tester.tap(find.widgetWithText(ElevatedButton, 'إضافة'));
    await settle(tester);
    // The batches of the car were kept too.
    await tester.tap(find.text('B-1'));
    await settle(tester);
    expect(find.byType(ItemLineCard), findsNWidgets(2));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'الرقم المدوَّن في الدفتر الورقي'),
      '77',
    );
    await tester.pump();
    await save(tester);
    final payload = await queued(tester, 'salesInvoiceCreate');
    expect(payload['customer'], 'C-1');
    expect(
      [
        for (final i in payload['items'] as List)
          (i['item_code'], i['qty'], i['warehouse'], i['batch_no']),
      ],
      [('I-1', 2, 'CAR', null), ('I-2', 1, 'CAR', 'B-1')],
    );
    await leave(tester);
  });

  testWidgets('an order is written and kept with no server', (tester) async {
    await open(tester, const SalesOrderScreen());
    await customer(tester);
    await tester.tap(find.text('إضافة صنف'));
    await settle(tester);
    await tester.tap(find.text('مبيد أول'));
    await tester.pump();
    await tester.tap(find.widgetWithText(ElevatedButton, 'إضافة'));
    await settle(tester);
    await save(tester);
    final payload = await queued(tester, 'salesOrderCreate');
    expect((payload['items'] as List).single['item_code'], 'I-1');
    await leave(tester);
  });

  testWidgets('a customer can be chosen for a receipt with no server', (
    tester,
  ) async {
    await open(tester, const PaymentEntryScreen());
    await customer(tester);
    expect(
      find.textContaining('سيُوزَّع المبلغ تلقائيًا على أقدم المستحقات'),
      findsOneWidget,
    );
    final draft = (await tester.runAsync(
      () => ErpService.makePaymentEntryFromCustomer('C-1'),
    ))!;
    // What the server checks before it fills in the rest.
    expect(draft['party'], 'C-1');
    expect(draft['company'], 'الشركة');
    await leave(tester);
  });

  testWidgets('a return takes the goods of the invoice, no more, and lets go', (
    tester,
  ) async {
    await open(tester, const SalesInvoiceScreen(), down: false, height: 1500);
    await tester.tap(find.text('مرتجع'));
    await settle(tester, 3);
    await shoot(tester, 'return_start');
    await tester.tap(find.text('اختيار الفاتورة الأصلية'));
    await settle(tester);
    expect(find.text('الرقم الورقي: 55'), findsOneWidget);
    await shoot(tester, 'return_pick');
    await tester.tap(find.text('محل السلام'));
    await settle(tester, 25);
    await shoot(tester, 'return_linked');
    expect(find.text('إلغاء الربط'), findsOneWidget);
    await settle(tester, 3);
    expect(find.byType(ItemLineCard), findsOneWidget);
    // 20 were sold though the car holds 12 now: all may come back.
    expect(find.text('20'), findsWidgets);
    await shoot(tester, 'return_lines');
    await tester.tap(find.text('إلغاء الربط'));
    await settle(tester, 4);
    expect(find.text('إلغاء الربط'), findsNothing);
    expect(find.byType(ItemLineCard, skipOffstage: false), findsNothing);
    expect(server.posted, isEmpty);
    await leave(tester);
  });

  testWidgets('an invoice nobody opened before opens with no server', (
    tester,
  ) async {
    await open(
      tester,
      const DocumentDetailScreen(doctype: 'Sales Invoice', name: 'INV-9'),
    );
    await settle(tester, 20);
    expect(find.textContaining('نسخة محفوظة'), findsOneWidget);
    expect(find.text('مبيد أول'), findsOneWidget);
    expect(find.text('تم الإرسال'), findsNothing);
    await shoot(tester, 'saved_invoice');
    // Its money can be taken too.
    await tester.tap(find.textContaining('تحصيل دفعة'));
    await settle(tester, 20);
    expect(find.byType(PaymentEntryScreen), findsOneWidget);
    expect(find.text('محل السلام'), findsWidgets);
    await leave(tester);
  });

  testWidgets('goods are received with no server, and told to it later', (
    tester,
  ) async {
    await open(tester, const MaterialRequestScreen());
    await tester.tap(find.text('شحنات واردة'));
    await settle(tester);
    await tester.tap(find.text('STE-1'));
    await settle(tester, 4);
    await tester.tap(find.byType(SwipeToConfirmButton).first);
    await settle(tester, 3);
    if (find.text('تأكيد').evaluate().isNotEmpty) {
      await tester.tap(find.text('تأكيد'));
    }
    await settle(tester, 20);
    final job = await queued(tester, 'genericApiCall');
    expect(job, {
      'operation': 'receiveTransfer',
      'name': 'STE-1',
      'items': [
        {'item_code': 'I-1', 'qty': 5.0},
      ],
    });
    await leave(tester);
  });

  test('what was read once is read again with no server', () async {
    Future<List<Object?>> read() async => [
      await ErpService.inbox(),
      await ErpService.getListSaved('Issue', fields: const ['name']),
      (await ErpService.getDocSaved('Sales Person', 'SP-1')).doc,
    ];
    final first = await read();
    server.down = true;
    expect(await read(), first);
    expect(
      (await ErpService.getDocSaved('Sales Person', 'SP-1')).savedAt,
      isNotNull,
    );
    // Never read: said, not shown as empty.
    await expectLater(
      ErpService.getDocSaved('Sales Person', 'SP-2'),
      throwsA(isA<ErpException>()),
    );
  });

  test('stock is that of the user car alone', () async {
    expect(await carStock(), {'I-1': 12, 'I-2': 7});
    server.down = true;
    expect(await carStock(), {'I-1': 12, 'I-2': 7});
    expect(await ErpService.getCurrentRepSellingWarehouses(), ['CAR']);
  });
}
