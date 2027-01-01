import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/local_db/app_database.dart';
import 'package:red_erp/screens/payment_entry_screen.dart';
import 'package:red_erp/services/auth_service.dart';
import 'package:red_erp/services/cache_service.dart';
import 'package:red_erp/services/erp_service.dart';
import 'package:red_erp/services/secure_store.dart';
import 'package:red_erp/services/site_settings.dart';
import 'package:red_erp/utils/companies.dart';
import 'package:red_erp/utils/receipt_allocation.dart';
import 'package:red_erp/widgets/ledger_period.dart';
import 'package:red_erp/widgets/search_picker.dart';

OutstandingDocument doc(String type, String no, num owed, [String? term]) =>
    OutstandingDocument(
      voucherType: type,
      voucherNo: no,
      outstandingAmount: owed,
      paymentTerm: term,
    );

final documents = [
  doc('Journal Entry', 'JV-1', 100),
  doc('Sales Invoice', 'INV-1', 50.5, 'نصف أول'),
  doc('Sales Invoice', 'INV-1', 49.5, 'نصف ثان'),
];
final all = {for (final d in documents) d.key};

List<num> spread(num amount, [Set<String>? ticked]) =>
    spreadReceipt(amount, documents, ticked ?? all).values.toList();

class _Store implements SecureStore {
  final data = <String, String>{
    'red_erp_domain': 'https://erp.example.com',
    'red_erp_access_token': 'AT',
    'red_erp_refresh_token': 'RT',
  };
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

class _Server implements HttpClientAdapter {
  _Server(this.answer);
  final Object Function(RequestOptions) answer;
  @override
  void close({bool force = false}) {}
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    jsonEncode({'message': answer(options)}),
    200,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

void main() {
  group('spreading', () {
    test('less than the debt: oldest first, the rest stays ticked at 0', () {
      expect(spread(120), [100, 20, 0]);
      expect(spread(30), [30, 0, 0]);
    });
    test('equal to the debt', () => expect(spread(200), [100, 50.5, 49.5]));
    test('more than the debt', () => expect(spread(500), [100, 50.5, 49.5]));
    test('no debt', () => expect(spreadReceipt(500, [], {}), isEmpty));
    test('an unticked document gets nothing', () {
      expect(spread(120, all.difference({'JV-1|'})), [50.5, 49.5]);
    });
    test('no amount', () {
      expect(spread(0), [0, 0, 0]);
      expect(spread(double.infinity), [0, 0, 0]);
    });
    test('fractions never add up to more than the amount', () {
      final many = [
        for (var i = 0; i < 40; i++) doc('Sales Invoice', '$i', .1),
      ];
      final shares = spreadReceipt(3.3, many, {for (final d in many) d.key});
      expect(shares.values.where((v) => v > 0), hasLength(33));
      expect(shares.values.every((v) => v == .1 || v == 0), isTrue);
    });
  });

  group('receipt', () {
    Map<String, dynamic> fill(num amount, {bool advance = false}) {
      final payload = <String, dynamic>{
        'references': ['old'],
        'custom_mobile_receipt_key': 'k',
      };
      fillReceipt(
        payload,
        documents: documents,
        shares: spreadReceipt(amount, documents, advance ? {} : all),
        advance: advance,
      );
      return payload;
    }

    test('sends only what is above 0', () {
      final payload = fill(120);
      expect(payload['references'], [
        {
          'reference_doctype': 'Journal Entry',
          'reference_name': 'JV-1',
          'allocated_amount': 100,
        },
        {
          'reference_doctype': 'Sales Invoice',
          'reference_name': 'INV-1',
          'allocated_amount': 20,
          'payment_term': 'نصف أول',
        },
      ]);
      expect(payload, isNot(contains('custom_keep_as_advance')));
    });
    test('an advance goes without documents', () {
      final payload = fill(120, advance: true);
      expect(payload['custom_keep_as_advance'], 1);
      expect(payload, isNot(contains('references')));
      expect(receiptToQueue(payload, allTicked: false), payload);
    });
    test('kept offline: old shares are dropped only when all is ticked', () {
      final payload = fill(120);
      expect(receiptToQueue(payload, allTicked: true)['references'], isEmpty);
      expect(receiptToQueue(payload, allTicked: false), payload);
      expect(payload['references'], hasLength(2));
      final plain = {...payload}..remove('custom_mobile_receipt_key');
      expect(receiptToQueue(plain, allTicked: true), plain);
    });
  });

  group('with a server', () {
    late Directory root;
    final asked = <RequestOptions>[];
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    setUp(() {
      asked.clear();
      AuthService.debugOverrideStore(_Store());
      root = Directory.systemTemp.createTempSync('receipt');
      final site = Directory('${root.path}/site_settings/erp.example.com')
        ..createSync(recursive: true);
      File(
        '${site.path}/features.json',
      ).writeAsStringSync('{"field_operations": true}');
      SiteSettings.debugRoot = root;
      // The saved lists go to a database of no account here.
      CacheService.useTestDatabase(
        AppDatabase.forTesting(NativeDatabase.memory()),
      );
      SiteSettings.instance.debugReset();
    });
    tearDown(() {
      SiteSettings.instance.debugReset();
      root.deleteSync(recursive: true);
    });

    void serve(Object Function(RequestOptions) answer) =>
        ErpService.debugOverrideDio(
          Dio()
            ..httpClientAdapter = _Server((o) {
              asked.add(o);
              return answer(o);
            }),
        );

    test('the chosen company goes with each request, encoded', () async {
      serve((_) => <String, dynamic>{});
      await ErpService.callMethod('/x');
      expect(asked.last.headers, isNot(contains(Companies.header)));
      addTearDown(() => Companies.instance.debugSet(const []));
      Companies.instance.debugSet(['بذور', 'مبيدات'], fallback: 'بذور');
      await ErpService.callMethod('/x');
      final sent = asked.last.headers[Companies.header] as String;
      expect(sent, matches(r'^[\x21-\x7e]+$'));
      expect(Uri.decodeComponent(sent), 'بذور');
    });

    test('the screen asks newest first, printing does not', () async {
      serve(
        (_) => {
          'company': 'c',
          'opening': 0,
          'debit': 5,
          'credit': 0,
          'closing': 5,
          'rows': [
            {'name': 'a', 'debit': 5, 'credit': 0, 'balance': 5},
          ],
          'more': false,
        },
      );
      for (final period in [
        LedgerPeriod(customer: 'x'),
        LedgerPeriod(account: 'x', team: true),
        LedgerPeriod(customer: 'x', newestFirst: false),
      ]) {
        await period.load();
        expect(period.entries.single['balance'], 5);
      }
      expect(asked[0].uri.path, endsWith('field_operations.ledger'));
      expect(asked[0].uri.queryParameters['newest_first'], '1');
      expect(asked[1].uri.path, endsWith('mobile_team_treasury.ledger'));
      expect(asked[1].uri.queryParameters['newest_first'], '1');
      expect(asked[2].uri.queryParameters, isNot(contains('newest_first')));
    });

    testWidgets('money for an invoice not approved yet is kept for it', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      serve(
        (o) => o.uri.path.endsWith('collection_draft')
            ? {'company': 'c', 'paid_from': 'a'}
            : o.uri.path.endsWith('invoice_settlement.waiting')
            ? [
                {
                  'name': 'INV-W',
                  'grand_total': 500,
                  'left': 300,
                  'workflow_state': 'في انتظار الحسابات',
                },
              ]
            : [
                {
                  'voucher_type': 'Journal Entry',
                  'voucher_no': 'JV-1',
                  'due_date': '2020-01-01',
                  'outstanding_amount': 100,
                },
              ],
      );
      await tester.runAsync(() async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: PaymentEntryScreen(
                presetCustomer: PickedRecord(name: 'x', label: 'عميل'),
                presetInvoice: 'INV-W',
              ),
            ),
          ),
        );
        for (var i = 0; i < 40 && find.text('INV-W').evaluate().isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await tester.pump();
        }
      });
      await tester.pump(const Duration(seconds: 1));
      List<bool?> ticks() => tester
          .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
          .map((t) => t.value)
          .toList();
      // Advance, the waiting invoice, the old debt.
      expect(ticks(), [false, true, false]);
      expect(find.text('محجوز للفاتورة المنتظرة'), findsOneWidget);
      expect(find.text('300.00'), findsNWidgets(2));
      await tester.enterText(find.byType(TextFormField).first, '350');
      await tester.pump();
      expect(find.text('50.00'), findsOneWidget);
      expect(find.text('دفعة مقدمة لحساب العميل'), findsOneWidget);

      await tester.tap(find.text('JV-1'));
      await tester.pump();
      expect(ticks(), [false, false, true]);
      await tester.tap(find.text('INV-W'));
      await tester.pump();
      await tester.tap(find.text('INV-W'));
      await tester.pump();
      expect(ticks(), [false, false, true]);
      expect(tester.takeException(), isNull);
    });

    test('the chosen invoice is named on the receipt, queued or not', () {
      final payload = <String, dynamic>{
        'custom_mobile_receipt_key': 'k',
        'references': [1],
      };
      fillReceipt(
        payload,
        documents: const [],
        shares: const {},
        advance: false,
        forInvoice: 'INV-W',
      );
      final queued = receiptToQueue(payload, allTicked: false);
      expect(queued['custom_for_invoice'], 'INV-W');
      expect(queued['custom_keep_as_advance'], 1);
      expect(queued, isNot(contains('references')));
      fillReceipt(
        payload,
        documents: const [],
        shares: const {},
        advance: true,
      );
      expect(payload, isNot(contains('custom_for_invoice')));
    });

    testWidgets('all ticked at first; unticking and the advance re-spread', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      serve(
        (o) => o.uri.path.endsWith('collection_draft')
            ? {'company': 'c', 'paid_from': 'a'}
            : [
                {
                  'voucher_type': 'Journal Entry',
                  'voucher_no': 'JV-1',
                  'due_date': '2020-01-01',
                  'outstanding_amount': 100,
                },
                {
                  'voucher_type': 'Journal Entry',
                  'voucher_no': 'JV-2',
                  'due_date': '2020-02-01',
                  'outstanding_amount': 80,
                },
              ],
      );
      await tester.runAsync(() async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: PaymentEntryScreen(
                presetCustomer: PickedRecord(name: 'x', label: 'عميل'),
              ),
            ),
          ),
        );
        for (
          var i = 0;
          i < 40 && find.text('تغيير طريقة التوزيع').evaluate().isEmpty;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await tester.pump();
        }
      });
      await tester.pump(const Duration(seconds: 1));
      // Spread by itself; the documents are there for whoever asks.
      expect(find.text('JV-1'), findsNothing);
      await tester.tap(find.text('تغيير طريقة التوزيع'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      List<bool?> ticks() => tester
          .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
          .map((t) => t.value)
          .toList();
      // The advance choice, then the two documents.
      expect(ticks(), [false, true, true]);

      await tester.enterText(find.byType(TextFormField).first, '120');
      await tester.pump();
      expect(find.textContaining('المخصوم: 100.00'), findsOneWidget);
      expect(find.textContaining('المخصوم: 20.00'), findsOneWidget);

      await tester.tap(find.text('JV-1'));
      await tester.pump();
      expect(ticks(), [false, false, true]);
      expect(find.textContaining('المخصوم: 80.00'), findsOneWidget);
      expect(find.text('يُخصم من أقدم المستحقات الأخرى'), findsOneWidget);
      expect(find.text('40.00'), findsOneWidget);

      await tester.tap(find.text('دفعة مقدمة'));
      await tester.pump();
      expect(ticks(), [true, false, false]);
      expect(find.textContaining('المخصوم'), findsNothing);
      expect(find.text('120.00'), findsOneWidget);

      await tester.tap(find.text('دفعة مقدمة'));
      await tester.pump();
      expect(ticks(), [false, true, true]);
      expect(tester.takeException(), isNull);
    });
  });
}
