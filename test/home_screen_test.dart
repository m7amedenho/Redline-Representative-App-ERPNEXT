import 'dart:async';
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
import 'package:red_erp/screens/home_screen.dart';
import 'package:red_erp/services/auth_service.dart';
import 'package:red_erp/services/cache_service.dart';
import 'package:red_erp/services/erp_service.dart';
import 'package:red_erp/services/secure_store.dart';
import 'package:red_erp/services/site_settings.dart';
import 'package:red_erp/theme/app_theme.dart';
import 'package:red_erp/utils/activity_report.dart';
import 'package:red_erp/utils/home_trend.dart';
import 'package:red_erp/utils/user_photo.dart';
import 'package:red_erp/widgets/home_icon.dart';
import 'package:red_erp/widgets/home_icon_parts.dart';
import 'package:red_erp/widgets/home_navigation.dart';
import 'package:red_erp/widgets/update_gate.dart';

class _Store implements SecureStore {
  final values = <String, String>{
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
  final asked = <(Uri, Object?)>[];
  bool down = false;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (down) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'no network',
      );
    }
    asked.add((options.uri, options.data));
    if (options.uri.path == '/files/me.png') {
      return ResponseBody.fromBytes(
        File('assets/Icons/web/icon-512.png').readAsBytesSync(),
        200,
      );
    }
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

class _Updates extends AppUpdates {
  _Updates({this.ready = true});
  bool ready, fails = false;
  int installs = 0, stores = 0;
  @override
  Future<bool> waiting() async => ready;
  @override
  Future<bool> install() async {
    installs++;
    if (fails) throw StateError('failed');
    return false;
  }

  @override
  Future<void> openStore() async => stores++;
}

/// Run with `--dart-define=SHOTS=folder` to look at the screens.
const _shots = String.fromEnvironment('SHOTS');

/// A company colour, for the pictures.
const _company = Color(0xFF038231);

void main() {
  final key = GlobalKey();
  final opened = <String>[];
  late AppDatabase database;

  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);
  setUp(() {
    opened.clear();
    AppColors.accent = _shots.isEmpty ? AppColors.redline : _company;
  });
  tearDown(() => AppColors.accent = AppColors.redline);

  Future<void> fonts(WidgetTester tester) async {
    if (_shots.isEmpty) return;
    await tester.runAsync(() async {
      Future<void> load(String family, String path) async {
        final bytes = ByteData.sublistView(File(path).readAsBytesSync());
        await (FontLoader(family)..addFont(Future.value(bytes))).load();
      }

      final root = Platform.environment['FLUTTER_ROOT'];
      await load(
        'MaterialIcons',
        '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      );
      for (final style in ['regular', '500', '600', '700', '800']) {
        await load(
          'IBMPlexSansArabic_$style',
          'assets/fonts/IBMPlexSansArabic-'
              '${style == 'regular' ? 'Regular' : 'Bold'}.ttf',
        );
      }
    });
  }

  Future<void> settle(WidgetTester tester, [int times = 25]) async {
    for (var i = 0; i < times; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> shoot(WidgetTester tester, String name) async {
    if (_shots.isEmpty) return;
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1.5);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_shots/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  Map<String, dynamic> order(int n) => {
    'name': 'ORD-$n',
    'title': 'أمر رقم $n',
    'message': 'يُرجى مراجعة العملاء المتأخرين اليوم',
    'sender_name': 'الإدارة',
    'last_sent': '2027-01-01 09:0$n:00',
    'seen': 0,
    'enabled': 1,
  };

  Future<_Server> home(
    WidgetTester tester, {
    int orders = 0,
    int treasuries = 1,
    int shipments = 0,
    int approvals = 0,
    String role = 'WF - Sales Rep',
    bool photo = false,
    Size size = const Size(360, 800),
    double text = 1,
    String accent = '#038231',
  }) async {
    await fonts(tester);
    // Tests paint shadows solid; the pictures show them as they are.
    debugDisableShadows = _shots.isEmpty;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 28);
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    tester.binding.defaultBinaryMessenger
      ..setMockStreamHandler(
        const EventChannel('dev.fluttercommunity.plus/connectivity_status'),
        MockStreamHandler.inline(onListen: (_, _) {}),
      )
      ..setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity'),
        (_) async => ['wifi'],
      )
      ..setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => Directory.systemTemp.path,
      );
    final store = _Store();
    store.values['red_erp_cached_profile'] = jsonEncode({
      'name': 'rep@example.test',
      'user': 'rep@example.test',
      'full_name': 'محمد أحمد',
      'roles': [role],
    });
    AuthService.debugOverrideStore(store);
    AuthService.sessionEpoch++;
    AuthService.debugClearRoles();
    final db = database = AppDatabase.forTesting(NativeDatabase.memory());
    CacheService.useTestDatabase(db);
    addTearDown(db.close);
    final now = DateTime.now();
    String day(int ago) => DateTime.utc(
      now.year,
      now.month,
      now.day - ago,
    ).toIso8601String().substring(0, 10);
    await tester.runAsync(
      () => CacheService.put(
        'DueInvoices',
        'v2|https://example.test|rep@example.test',
        [
          for (final ago in [5, 0, -3]) {'name': '$ago', 'dueDate': day(ago)},
        ],
      ),
    );
    await tester.runAsync(
      () => CacheService.put('Stock Entry_pending_transfers', 'R1', [
        for (var i = 0; i < shipments; i++) {'name': 'STE-$i'},
      ]),
    );
    final root = Directory.systemTemp.createTempSync('home_test');
    SiteSettings.debugRoot = root;
    // The phone knows its company's colour from the last time.
    File('${root.path}/site_settings/example.test/identity.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        jsonEncode({'version': '1', 'primary_color': accent}),
      );
    SiteSettings.instance.debugReset();
    await tester.runAsync(SiteSettings.instance.loadStored);
    addTearDown(() {
      SiteSettings.debugRoot = null;
      try {
        root.deleteSync(recursive: true);
      } on FileSystemException {
        // Still being written to; it lies in the system's temporary folder.
      }
    });
    late final _Server server;
    Object? answer(Uri uri) {
      final path = Uri.decodeFull(uri.path);
      if (path.endsWith('api_auth.me')) {
        return {'message': jsonDecode(store.values['red_erp_cached_profile']!)};
      }
      // The colours come from the company, as in the app.
      if (path.endsWith('get_app_settings')) {
        return {
          'message': {'changed': true, 'version': '1', 'primary_color': accent},
        };
      }
      if (path.endsWith('staff_orders.mine')) {
        final seen = [
          for (final (at, data) in server.asked)
            if (at.path.endsWith('staff_orders.seen')) '$data',
        ];
        return {
          'message': {
            'can_send': false,
            'received': [
              for (var i = 1; i <= orders; i++)
                {
                  ...order(i),
                  'seen': seen.any((d) => d.contains('ORD-$i')) ? 1 : 0,
                },
            ],
            'given': [],
          },
        };
      }
      if (path.endsWith('mobile_activity.report')) {
        return {
          'message': {
            'sales': [
              for (final (ago, amount) in const [
                (0, 9200), (1, 4100), (2, 7800), (3, 1500), //
                (4, 6400), (5, 2600), (6, 3000), (9, 20000),
              ])
                {'posting_date': day(ago), 'amount': amount, 'pending': false},
              {'posting_date': day(0), 'amount': 99999, 'pending': true},
            ],
            'collections': [
              {'posting_date': day(1), 'amount': 1500},
            ],
            'visits': [
              {'visit_datetime': '${day(0)} 10:00:00'},
            ],
          },
        };
      }
      if (path.endsWith('get_treasury_balances')) {
        return {
          'message': {
            for (var i = 1; i <= treasuries; i++) 'T-$i': 12450 - i * 1000,
          },
        };
      }
      if (path.endsWith('get_pending_transfers')) {
        return {
          'message': [
            for (var i = 0; i < shipments; i++) {'name': 'STE-$i'},
          ],
        };
      }
      if (shipments > 0 && path.endsWith('/Sales Person')) {
        return {
          'data': [
            {'name': 'R1'},
          ],
        };
      }
      if (path.endsWith('/Workflow')) {
        return {
          'data': [
            if (Uri.decodeQueryComponent(uri.query).contains('Sales Order'))
              {'name': 'WF'},
          ],
        };
      }
      if (path.endsWith('/Workflow/WF')) {
        return {
          'data': {
            'states': [
              {'state': 'مسودة'},
              {'state': 'في انتظار مدير المنطقة'},
              {'state': 'معتمد'},
            ],
            'transitions': [
              {
                'state': 'مسودة',
                'next_state': 'في انتظار مدير المنطقة',
                'allowed': 'WF - Sales Rep',
              },
              {
                'state': 'في انتظار مدير المنطقة',
                'next_state': 'معتمد',
                'allowed': 'WF - Region Manager',
              },
            ],
          },
        };
      }
      if (approvals > 0 && path.endsWith('/Sales Order')) {
        return {
          'data': [
            for (var i = 0; i < approvals; i++) {'name': 'SO-$i'},
          ],
        };
      }
      if (path.contains('/User/')) {
        return {
          'data': {'user_image': photo ? '/files/me.png' : null},
        };
      }
      if (path.endsWith('/Treasury')) {
        return {
          'data': [
            for (var i = 1; i <= treasuries; i++)
              {
                'name': 'T-$i',
                'treasury_name': 'خزنة $i',
                'currency': 'EGP',
                'account': 'A-$i',
                // The last of many is closed.
                'is_active': treasuries > 6 && i == treasuries ? 0 : 1,
              },
          ],
        };
      }
      return {'message': {}, 'data': []};
    }

    server = _Server(answer);
    ErpService.debugOverrideDio(Dio()..httpClientAdapter = server);
    AuthService.debugOverrideDio(Dio()..httpClientAdapter = server);
    final router = GoRouter(
      initialLocation: '/home',
      routes: [
        GoRoute(path: '/home', builder: (_, _) => const HomeScreen()),
        GoRoute(
          path: '/:rest(.*)',
          builder: (_, state) {
            opened.add(Uri.decodeFull(state.uri.path));
            return const Scaffold(body: Text('opened'));
          },
        ),
      ],
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp.router(
          debugShowCheckedModeBanner: false,
          theme: _shots.isEmpty ? null : AppTheme.theme,
          routerConfig: router,
          builder: (_, child) => Directionality(
            textDirection: TextDirection.rtl,
            // What main.dart does when the company's colours arrive.
            child: ListenableBuilder(
              listenable: SiteSettings.instance,
              builder: (_, _) =>
                  KeyedSubtree(key: ValueKey(AppColors.accent), child: child!),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    return server;
  }

  Future<void> leave(WidgetTester tester) async {
    debugDisableShadows = true;
    await tester.pumpWidget(const SizedBox());
    await settle(tester, 3);
  }

  testWidgets('the treasury, the eye, and the eye is remembered', (
    tester,
  ) async {
    await home(tester);
    expect(AppColors.accent, _company);
    expect(find.text('محمد أحمد'), findsOneWidget);
    expect(find.text('11,450'), findsOneWidget);
    // Sales of the week, the one not approved left out; 20,000 the week before.
    expect(find.text('34,600'), findsOneWidget);
    expect(find.text('+73%'), findsOneWidget);
    await shoot(tester, 'home');
    await tester.tap(find.byTooltip('إخفاء الرصيد'));
    await settle(tester, 5);
    expect(find.text('11,450'), findsNothing);
    expect(find.text('34,600'), findsNothing);
    expect((await tester.runAsync(HomeLook.load))!.hidden, isTrue);
    await shoot(tester, 'home_hidden');
    await tester.tap(find.byTooltip('إظهار الرصيد'));
    await settle(tester, 5);
    expect(find.text('11,450'), findsOneWidget);
    await tester.tap(find.text('تسجيل مصروف').first);
    await settle(tester, 5);
    expect(opened, ['/expenses']);
    await leave(tester);
  });

  testWidgets('a swipe on the amount shows the other treasury', (tester) async {
    await home(tester, treasuries: 2);
    expect(find.text('خزنة 2'), findsNothing);
    await tester.fling(find.text('11,450'), const Offset(150, 0), 800);
    await settle(tester, 8);
    expect(find.text('خزنة 2'), findsOneWidget);
    expect(find.text('10,450'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a manager swipes through every treasury in use', (tester) async {
    await home(tester, treasuries: 10);
    expect(find.text('1 من 9'), findsOneWidget);
    await shoot(tester, 'home_many_treasuries');
    for (var i = 2; i <= 9; i++) {
      await tester.fling(
        find.textContaining(RegExp(r'^خزنة ')).first,
        const Offset(150, 0),
        800,
      );
      await settle(tester, 8);
      expect(find.text('$i من 9'), findsOneWidget);
    }
    expect(find.text('خزنة 9'), findsOneWidget);
    expect(find.text('خزنة 10'), findsNothing);
    await leave(tester);
  });

  testWidgets('the line follows what the user picks', (tester) async {
    await home(tester);
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await settle(tester, 6);
    await shoot(tester, 'home_options');
    await tester.tap(find.widgetWithText(ChoiceChip, 'التحصيل'));
    await tester.tap(find.widgetWithText(ChoiceChip, 'أعمدة'));
    await tester.tapAt(const Offset(10, 60));
    await settle(tester, 20);
    expect(find.text('1,500'), findsOneWidget);
    final look = (await tester.runAsync(HomeLook.load))!;
    expect(
      (look.metric, look.shape),
      (TrendMetric.collections, TrendShape.bars),
    );
    await shoot(tester, 'home_bars');
    await leave(tester);
  });

  testWidgets('the truck counts what is on its way, and opens it', (
    tester,
  ) async {
    await home(tester, shipments: 3);
    await settle(tester, 10);
    final truck = find.bySemanticsLabel('شحنات في الطريق إليك: 3');
    expect(truck, findsWidgets);
    await shoot(tester, 'home_truck');
    await tester.tap(truck.first);
    await settle(tester, 5);
    expect(opened.single, startsWith('/material-request'));
    await leave(tester);
  });

  testWidgets('no orders: nothing lies over the header', (tester) async {
    await home(tester);
    expect(find.textContaining('أوامر جديدة'), findsNothing);
    expect(find.byType(Dismissible), findsNothing);
    await tester.tap(find.bySemanticsLabel('الإشعارات').first);
    await settle(tester, 5);
    expect(opened, ['/notifications']);
    await leave(tester);
  });

  testWidgets('the picture is fetched once, kept, and gone at sign-out', (
    tester,
  ) async {
    final server = await home(tester, photo: true);
    bool isPhoto(Widget w) => w is Ink && w.decoration is BoxDecoration;
    expect(find.byWidgetPredicate(isPhoto), findsOneWidget);
    expect(find.text('م'), findsNothing);
    await shoot(tester, 'home_photo');
    final kept = await tester.runAsync(() => UserPhoto.load(onSaved: (_) {}));
    expect(kept, isNotNull);
    expect(
      server.asked.where((r) => r.$1.path == '/files/me.png'),
      hasLength(1),
    );
    // No connection: the same picture, from the phone.
    server.down = true;
    Uint8List? shown;
    final offline = await tester.runAsync(
      () => UserPhoto.load(onSaved: (saved) => shown = saved),
    );
    expect(shown, kept);
    expect(offline, kept);
    await leave(tester);
    await tester.runAsync(
      () => database.clearAllUserData(owner: 'rep@example.test'),
    );
    final left = await tester.runAsync(
      () async => CacheService.read('UserPhoto', 'rep@example.test'),
    );
    expect(left, isNull);
  });

  testWidgets('the bar: what is due, and anything new in two taps', (
    tester,
  ) async {
    await home(tester);
    // One late and one of today; the third is not due yet.
    expect(find.widgetWithText(Badge, '2'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.add_rounded));
    await settle(tester, 22);
    expect(find.text('عملية جديدة'), findsOneWidget);
    await shoot(tester, 'home_add');
    await tester.tap(find.text('زيارة'));
    await settle(tester, 6);
    expect(opened, ['/customer-visits']);
    await leave(tester);
    opened.clear();
    await home(tester, role: 'WF - Region Manager');
    expect(find.text('المستحقات'), findsNothing);
    await tester.tap(find.text('فريقي'));
    await settle(tester, 6);
    expect(opened, ['/team-dashboard']);
    await leave(tester);
  });

  testWidgets('one order opens at a tap', (tester) async {
    await home(tester, orders: 1);
    await tester.tap(find.text('أمر رقم 1'));
    await settle(tester, 5);
    expect(opened, ['/orders/ORD-1']);
    await leave(tester);
  });

  testWidgets('five orders: a pile, spread, swiped away as seen', (
    tester,
  ) async {
    final server = await home(tester, orders: 5);
    expect(find.textContaining('5 أوامر جديدة'), findsOneWidget);
    expect(find.text('أمر رقم 2'), findsNothing);
    await shoot(tester, 'orders_pile');
    await tester.tap(find.text('أمر رقم 1'));
    await settle(tester, 8);
    expect(opened, isEmpty);
    expect(find.text('أمر رقم 5'), findsOneWidget);
    await shoot(tester, 'orders_open');
    await tester.drag(find.text('أمر رقم 2'), const Offset(320, 0));
    await settle(tester, 15);
    expect(find.text('أمر رقم 2'), findsNothing);
    expect(
      server.asked.where(
        (r) =>
            r.$1.path.endsWith('staff_orders.seen') && '${r.$2}'.contains('2'),
      ),
      hasLength(1),
    );
    expect(find.text('4 أوامر جديدة'), findsOneWidget);
    await tester.tap(find.text('أمر رقم 3'));
    await settle(tester, 5);
    expect(opened, ['/orders/ORD-3']);
    await leave(tester);
  });

  testWidgets('a manager keeps the team menus; small phone, large letters', (
    tester,
  ) async {
    await home(
      tester,
      role: 'WF - Region Manager',
      orders: 2,
      treasuries: 3,
      size: const Size(320, 640),
      text: 1.6,
    );
    await shoot(tester, 'home_small');
    await tester.scrollUntilVisible(
      find.text('فريق العمل'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('خزائن فريقي'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('the company manager too; a rep has no team menus', (
    tester,
  ) async {
    const tall = Size(360, 2000);
    await home(tester, role: 'WF - General Manager', size: tall);
    expect(find.text('فريق العمل'), findsOneWidget);
    expect(find.text('خزائن فريقي'), findsOneWidget);
    expect(find.text('بانتظار موافقتي'), findsOneWidget);
    await shoot(tester, 'home_manager');
    await leave(tester);
    await home(tester, size: tall);
    expect(find.text('فريق العمل'), findsNothing);
    await leave(tester);
  });

  testWidgets('who approves has what waits for it on the bar', (tester) async {
    await home(tester, role: 'WF - Region Manager', approvals: 3);
    final bar = find.byType(HomeNavigation);
    Finder on(String text) =>
        find.descendant(of: bar, matching: find.text(text));
    expect(on('الموافقات'), findsOneWidget);
    expect(on('3'), findsOneWidget);
    expect(on('العملاء'), findsNothing);
    await shoot(tester, 'home_approvals');
    await tester.tap(on('الموافقات'));
    await settle(tester, 5);
    expect(opened, ['/pending-approvals']);
    await leave(tester);

    // Nothing waits: the place stays, without a number.
    await home(tester, role: 'WF - Region Manager');
    expect(on('الموافقات'), findsOneWidget);
    expect(on('0'), findsNothing);
    await leave(tester);

    // A rep only sends.
    await home(tester, approvals: 3);
    expect(on('الموافقات'), findsNothing);
    expect(on('العملاء'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('every menu is there', (tester) async {
    await home(tester, size: const Size(360, 2000), accent: '#F2C230');
    for (final label in [
      'طلبية مبيعات', 'إصدار فاتورة', 'تحصيل من عميل', 'إدارة العملاء', //
      'فواتير المستحقات', 'تسجيل زيارة', 'الأوامر', 'المذكرات',
      'تسجيل عميل جديد', 'طلب مواد', 'سياراتي', 'مصروفاتي',
      'بانتظار موافقتي', 'حركة المخزون', 'رصيد المخزون',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await shoot(tester, 'home_pale');
    await leave(tester);
  });

  test('light letters on a dark colour, dark ones on a light colour', () {
    expect(AppColors.on(const Color(0xFF4A0E12)), AppColors.white);
    expect(AppColors.on(AppColors.redline), AppColors.white);
    expect(AppColors.on(const Color(0xFFF2C230)), AppColors.black);
    AppColors.accent = const Color(0xFFF2C230);
    expect(
      AppColors.contrast(AppColors.accentInk, AppColors.white),
      greaterThanOrEqualTo(3),
    );
  });

  test('the days, and the ones before them', () {
    final trend = HomeTrend.of(
      ActivityData({
        'sales': [
          {'posting_date': '2027-01-07', 'amount': 100},
          {'posting_date': '2027-01-01', 'amount': 50},
          {'posting_date': '2026-12-31', 'amount': 300},
          {'posting_date': '2027-01-05', 'amount': -20},
        ],
      }),
      DateTime(2027, 1, 7),
    );
    final again = HomeTrend.fromJson(
      jsonDecode(jsonEncode(trend.toJson())) as Map<String, dynamic>,
    );
    expect(again.values(TrendMetric.sales, TrendPeriod.week), [
      50, 0, 0, 0, -20, 0, 100, //
    ]);
    expect(again.change(TrendMetric.sales, TrendPeriod.week), -57);
    expect(again.change(TrendMetric.visits, TrendPeriod.week), isNull);
  });

  test('every drawing is in place before and after it moves', () {
    for (final MapEntry(key: name, value: parts) in homeIconParts.entries) {
      var moves = false;
      for (final part in parts) {
        for (var t = 0.0; t <= 1; t += 0.02) {
          final at = PartMotion.of(name, part.group, t);
          moves |= at.dx != 0 || at.dy != 0 || at.turn != 0 || at.drawn != 1;
          expect(at.dy.isFinite && at.drawn >= 0 && at.drawn <= 1, isTrue);
        }
        // It does not jump where it stops.
        final end = PartMotion.of(name, part.group, 0.999);
        expect(end.dx.abs() + end.dy.abs(), lessThan(0.6), reason: name);
      }
      expect(moves, isTrue, reason: '$name stands still');
    }
  });

  testWidgets('a film of the icons', (tester) async {
    await fonts(tester);
    tester.view.physicalSize = const Size(560, 440);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: ColoredBox(
            color: AppColors.white,
            child: Wrap(
              children: [
                for (final (i, name) in homeIconParts.keys.indexed)
                  Container(
                    width: 92,
                    height: 92,
                    margin: const EdgeInsets.all(9),
                    clipBehavior: Clip.antiAlias,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEAF4EE),
                      borderRadius: BorderRadius.circular(26),
                    ),
                    child: HomeIcon(
                      name,
                      size: 72,
                      behind: const Color(0xFFEAF4EE),
                      turn: i,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < (_shots.isEmpty ? 4 : 60); i++) {
      await tester.pump(const Duration(milliseconds: 66));
      await shoot(tester, 'film_${'$i'.padLeft(3, '0')}');
    }
  }, skip: _shots.isEmpty);

  Future<ValueNotifier<bool>> gate(
    WidgetTester tester,
    _Updates updates, {
    bool filling = false,
  }) async {
    await fonts(tester);
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final form = ValueNotifier(filling);
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _shots.isEmpty ? null : AppTheme.theme,
          builder: (_, child) => Directionality(
            textDirection: TextDirection.rtl,
            child: UpdateGate(
              routes: form,
              filling: () => form.value,
              updates: updates,
              child: child!,
            ),
          ),
          home: const Scaffold(body: Text('app')),
        ),
      ),
    );
    await settle(tester, 5);
    return form;
  }

  testWidgets('no newer version: the app is open', (tester) async {
    await gate(tester, _Updates(ready: false));
    expect(find.text('app'), findsOneWidget);
    expect(find.text('تحديث'), findsNothing);
  });

  testWidgets('a newer version: nothing else until it is installed', (
    tester,
  ) async {
    final updates = _Updates();
    await gate(tester, updates);
    expect(find.text('app'), findsNothing);
    await settle(tester, 20);
    await shoot(tester, 'update');
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.tap(find.text('تحديث'));
    await settle(tester, 3);
    // Closed without installing: still here.
    expect(updates.installs, 1);
    expect(find.text('app'), findsNothing);
    expect(find.text('فتح متجر Google Play'), findsNothing);
    updates.fails = true;
    await tester.tap(find.text('تحديث'));
    await settle(tester, 3);
    await tester.tap(find.text('فتح متجر Google Play'));
    expect(updates.stores, 1);
  });

  testWidgets('a form being filled is finished first', (tester) async {
    final form = await gate(tester, _Updates(), filling: true);
    expect(find.text('app'), findsOneWidget);
    form.value = false;
    await settle(tester, 3);
    expect(find.text('تحديث'), findsOneWidget);
  });
}
