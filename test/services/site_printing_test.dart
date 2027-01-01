// Company identity and printing: offline first, server file when online, the
// site's own design (made up here) on the phone otherwise.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart' show Color;
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/services/auth_service.dart';
import 'package:red_erp/services/erp_service.dart';
import 'package:red_erp/services/print_bundle.dart';
import 'package:red_erp/services/print_service.dart';
import 'package:red_erp/services/print_template_engine.dart';
import 'package:red_erp/services/secure_store.dart';
import 'package:red_erp/services/site_settings.dart';
import 'package:red_erp/theme/app_theme.dart';
import 'package:red_erp/utils/print_draft.dart';

class _Store implements SecureStore {
  final values = <String, String>{};
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> delete(String key) async => values.remove(key);
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);
  final ResponseBody Function(RequestOptions o) handler;
  @override
  void close({bool force = false}) {}
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => handler(options);
}

ResponseBody _json(Object body, [int status = 200]) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

ResponseBody _pdf() => ResponseBody.fromBytes(
  utf8.encode('%PDF-server'),
  200,
  headers: {
    Headers.contentTypeHeader: ['application/pdf'],
  },
);

const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

Map<String, dynamic> _identity(String version, {String color = '#123456'}) => {
  'changed': true,
  'version': version,
  'company_name': 'شركة $version',
  'primary_color': color,
  'print_methods': {
    'document': 'site_app.api.document_pdf',
    'statement': 'site_app.api.statement_pdf',
    'report': 'site_app.api.report_pdf',
  },
  'logo': {'mime': 'image/png', 'data': _png},
  'header_image': null,
  'footer_image': null,
};

/// Uses the Python habits real ERPNext formats rely on.
const _template = '''
{% macro money(v) %}{{ frappe.utils.fmt_money(v or 0, precision=2) }}{% endmacro %}
{% set panel = approval_panel(doc) if approval_panel is defined else None %}
{% set tracking = {} %}
{% for row in doc.get("items", []) %}{% set found = [] %}
{% for b in frappe.get_all("Serial and Batch Entry", filters={"parent": row.serial_and_batch_bundle}, fields=["batch_no"]) %}{% set x = found.append(b.batch_no) %}{% endfor %}
{% if found %}{% set x = tracking.update({row.name: found}) %}{% endif %}{% endfor %}
<img src="@@asset:abc123@@"><h1>{{ doc.name }}</h1>[{{ panel.stamp.text }}|{{ panel.stamp.note }}]
<i>{{ frappe.utils.formatdate(doc.get("posting_date")) }}</i>
{% for row in doc.get("items", []) %}<li>{{ loop.index }} {{ row.item_name | striptags | e }} {{ "%g" | format(row.qty or 0) }} {{ _(row.uom) }} {{ money(row.amount) }} ({% for b in tracking.get(row.name, []) %}{{ b }}@{{ frappe.utils.formatdate(frappe.db.get_value("Batch", b, "expiry_date")) }}{% endfor %})</li>{% endfor %}
<b>{{ doc.get_formatted("grand_total") }}</b>{{ frappe.db.get_value("Letter Head", "LH", "footer") }}''';

const _report = '''
<h1>{{ _(report.report_name) }}</h1>{% for k, v in filters.items() %}{{ k }}={{ v }};{% endfor %}
{% for row in data %}<p>{% for col in columns %}{{ frappe.format(row.get(col.fieldname), col, row) }}|{% endfor %}</p>{% endfor %}
{% set closing = data | selectattr("row_kind", "equalto", "closing") | list | last %}{% if closing %}END{{ (closing.debit or 0) - (closing.credit or 0) }}{% endif %}
{{ columns | map(attribute="fieldname") | list | join(",") }}''';

Map<String, dynamic> _bundle([String version = 'p1']) => {
  'changed': true,
  'version': version,
  'documents': {
    'Sales Order': {'html': _template, 'css': '.x{}'},
  },
  'reports': {
    'كشف حساب العميل': {'html': _report, 'css': ''},
  },
  'letter_heads': {
    'LH': {'content': '<u>HEAD</u>', 'footer': 'FOOT'},
  },
  'default_letter_head': 'LH',
  'currency_symbols': {'EGP': 'ج.م'},
  'translations': {'Nos': 'عدد'},
  'assets': {'abc123': 'data:image/png;base64,$_png'},
};

final _order = <String, dynamic>{
  'name': 'SO-1',
  'docstatus': 0,
  'workflow_state': 'في انتظار الحسابات',
  'posting_date': '2026-12-22',
  'currency': 'EGP',
  'grand_total': 1234.5,
  'items': [
    {
      'name': 'r1',
      'item_name': '<b>أ</b> & ب',
      'qty': 1.5,
      'uom': 'Nos',
      'amount': 1000,
      'serial_and_batch_bundle': 'BND',
      PrintTemplateEngine.batchesKey: ['B1'],
    },
    {'name': 'r2', 'item_name': 'ج', 'qty': 2, 'uom': 'Nos', 'amount': 234.5},
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Store store;
  late Directory root;
  late List<RequestOptions> calls;
  late List<String> pages;
  final settings = SiteSettings.instance;

  void server(ResponseBody Function(RequestOptions o) handler) =>
      ErpService.debugOverrideDio(
        Dio()
          ..httpClientAdapter = _Adapter((o) {
            calls.add(o);
            return handler(o);
          }),
      );

  void down() => server(
    (o) => throw DioException(
      requestOptions: o,
      type: DioExceptionType.connectionError,
    ),
  );

  void up({
    String identity = 'v1',
    String color = '#123456',
    ResponseBody Function(RequestOptions o)? print,
  }) => server((o) {
    if (o.path.endsWith('get_app_settings')) {
      return _json({
        'message': o.queryParameters['version'] == identity
            ? {'changed': false, 'version': identity}
            : _identity(identity, color: color),
      });
    }
    if (o.path.endsWith('get_print_bundle')) {
      return _json({
        'message': o.queryParameters['version'] == 'p1'
            ? {'changed': false, 'version': 'p1'}
            : _bundle(),
      });
    }
    if (o.path.endsWith('site_features')) {
      return _json({
        'message': {'field_operations': true},
      });
    }
    return print?.call(o) ?? _pdf();
  });

  /// Closes and reopens the app: memory is gone, files stay.
  Future<void> restart() async {
    settings.debugReset();
    await settings.loadStored();
  }

  setUp(() async {
    store = _Store();
    AuthService.debugOverrideStore(store);
    await store.write('red_erp_domain', 'https://one.example.com');
    await store.write('red_erp_access_token', 'AT');
    await store.write('red_erp_refresh_token', 'RT');
    root = await Directory.systemTemp.createTemp('site_settings');
    SiteSettings.debugRoot = root;
    settings.debugReset();
    calls = [];
    pages = [];
    PrintService.convertHtml = (html, {required landscape}) async {
      pages.add(html);
      return Uint8List.fromList(utf8.encode('%PDF-phone'));
    };
  });

  tearDown(() async {
    settings.debugReset();
    await root.delete(recursive: true);
  });

  group('identity', () {
    test('is stored and used offline after a restart', () async {
      up();
      await settings.refresh();
      down();
      await restart();
      await settings.refresh();
      expect(settings.identity.companyName, 'شركة v1');
      expect(settings.identity.logo, isNotEmpty);
      expect(AppColors.accent, const Color(0xFF123456));
      expect((await settings.printBundle())?.version, 'p1');
    });

    test(
      'a new logo on the site replaces the copy, unchanged does not',
      () async {
        up();
        await settings.refresh();
        await settings.refresh();
        expect(calls.last.queryParameters, isNotNull);
        expect(settings.identity.version, 'v1');
        up(identity: 'v2', color: '#abcdef');
        await settings.refresh();
        expect(settings.identity.version, 'v2');
        expect(AppColors.accent, const Color(0xFFABCDEF));
        await restart();
        expect(settings.identity.version, 'v2');
      },
    );

    test('refusals and broken answers keep the stored copy', () async {
      up();
      await settings.refresh();
      for (final answer in [
        () => _json({'exc_type': 'DoesNotExistError'}, 404),
        () => _json({
          'message': {'changed': true, 'version': 'bad'},
        }),
        () => _json('nonsense'),
      ]) {
        server(
          (o) => o.path.endsWith('get_app_settings')
              ? _json({'exc_type': 'X'}, 417)
              : answer(),
        );
        await settings.refresh();
        expect(settings.identity.version, 'v1');
        expect((await settings.printBundle())?.version, 'p1');
        expect(await settings.hasFieldOperations(), isTrue);
      }
    });

    test('copies are separate per site; an unknown site is neutral', () async {
      up();
      await settings.refresh();
      await store.write('red_erp_domain', 'https://two.example.com');
      down();
      await settings.refresh();
      expect(settings.identity.companyName, isEmpty);
      expect(AppColors.accent, AppColors.redline);
      await store.write('red_erp_domain', 'https://one.example.com');
      await settings.refresh();
      expect(settings.identity.version, 'v1');
    });
  });

  group('field operations', () {
    test('unknown and unreachable is not answered as a guess', () async {
      down();
      await expectLater(ErpService.isFieldSite, throwsA(isA<ErpException>()));
      expect(await ErpService.mayBeFieldSite, isTrue);
    });

    test('older server without site_features is asked directly', () async {
      server(
        (o) => o.path.endsWith('customer_scope')
            ? _json({
                'message': {'restricted': true},
              })
            : _json({'exc_type': 'X'}, 417),
      );
      expect(await ErpService.isFieldSite, isTrue);
    });

    test('phone-only fields never reach the server', () async {
      for (final field in [true, false]) {
        settings.debugReset();
        await root.delete(recursive: true);
        await root.create();
        Object? sent;
        server((o) {
          if (o.path.endsWith('site_features')) {
            return _json({
              'message': {'field_operations': field},
            });
          }
          sent = o.data;
          return _json({
            'message': {'name': 'SO-9'},
          });
        });
        final queued = <String, dynamic>{
          'customer': 'C',
          '_mobileKey': 'K',
          ErpService.localPrintKey: {'customer_name': 'x'},
        };
        await ErpService.createDoc('Sales Order', queued);
        final payload = field
            ? jsonDecode((sent as Map)['payload'] as String) as Map
            : sent as Map;
        expect(payload, {'customer': 'C'});
        if (field) expect((sent as Map)['key'], 'K');
        expect(queued['_mobileKey'], 'K');
      }
    });
  });

  group('document', () {
    Future<String> print({
      String? name = 'SO-1',
      String type = 'Sales Order',
    }) async => utf8.decode(
      await PrintService.document(
        doctype: type,
        name: name,
        doc: _order,
        batchExpiry: const {'B1': '2027-03-01'},
      ),
      allowMalformed: true,
    );

    test('online uses the method the site named', () async {
      up();
      await settings.refresh();
      expect(await print(), '%PDF-server');
      expect(calls.last.path, '/api/method/site_app.api.document_pdf');
      expect(calls.last.queryParameters, {
        'doctype': 'Sales Order',
        'name': 'SO-1',
        'lang': 'ar',
      });
      expect(pages, isEmpty);
    });

    test('403 is shown and never printed locally', () async {
      up(
        print: (_) => _json({
          '_server_messages': jsonEncode([
            jsonEncode({'message': 'غير مسموح'}),
          ]),
        }, 403),
      );
      await settings.refresh();
      await expectLater(
        print(),
        throwsA(
          isA<ErpException>()
              .having((e) => e.statusCode, 'status', 403)
              .having((e) => e.message, 'message', 'غير مسموح'),
        ),
      );
      expect(pages, isEmpty);
    });

    test('no connection fills the downloaded design', () async {
      up();
      await settings.refresh();
      down();
      await restart();
      expect(await print(), '%PDF-phone');
      final page = pages.single;
      expect(
        page,
        contains('[في انتظار الحسابات|آخر حالة معروفة، بدون توقيعات]'),
      );
      expect(page, contains('<i>22-12-2026</i>'));
      expect(page, contains('1 أ &amp; ب 1.5 عدد 1,000.00 (B1@01-03-2027)'));
      expect(page, contains('2 ج 2 عدد 234.50 ()'));
      expect(page, contains('ج.م 1,234.50'));
      expect(page, contains('FOOT'));
      expect(page, contains('src="data:image/png;base64,'));
      expect(page, isNot(contains('@@')));
    });

    test('a site without print methods draws on the phone', () async {
      up();
      await settings.refresh();
      final file = root
          .listSync(recursive: true)
          .whereType<File>()
          .firstWhere((f) => f.path.endsWith('identity.json'));
      file.writeAsStringSync(
        jsonEncode(_identity('v1')..remove('print_methods')),
      );
      await restart();
      expect(await print(), '%PDF-phone');
    });

    test('a site that sent nothing gets the neutral layout', () async {
      down();
      expect(await print(), startsWith('%PDF-1'));
      expect(pages, isEmpty);
    });

    test('a design that cannot run falls back to the neutral layout', () async {
      up();
      await settings.refresh();
      down();
      PrintService.convertHtml = (_, {required landscape}) async =>
          throw StateError('no converter');
      expect(await print(), startsWith('%PDF-1'));
    });

    test('an unsent document is a draft and is not asked for online', () async {
      up();
      await settings.refresh();
      calls.clear();
      expect(await print(name: null), '%PDF-phone');
      expect(calls, isEmpty);
      expect(pages.single, contains('[مسودة|'));
    });

    test(
      'an approved document never prints as approved without the server',
      () {
        final stamp = PrintService.documentStamp({
          'docstatus': 1,
          'workflow_state': 'معتمد',
        }, sent: true);
        expect(stamp.text, 'نسخة غير معتمدة');
        expect(stamp.note, contains('معتمد'));
      },
    );
  });

  group('statement', () {
    Future<Uint8List> print(void Function() onLoad) =>
        PrintService.customerStatement(
          customer: 'C-1',
          customerLabel: 'عميل',
          company: 'c',
          start: '2026-12-01',
          end: '2026-12-22',
          loadRows: () async {
            onLoad();
            return const StatementData(
              opening: 100,
              debit: 50,
              credit: 200,
              closing: -50,
              rows: [
                {
                  'date': '2026-12-02',
                  'voucherType': 'Sales Invoice',
                  'voucherNo': 'SI-1',
                  'debit': 50,
                  'credit': 0,
                  'balance': 150,
                },
              ],
            );
          },
        );

    test('online asks the server and loads no rows', () async {
      up();
      await settings.refresh();
      var loaded = false;
      expect(utf8.decode(await print(() => loaded = true)), '%PDF-server');
      expect(loaded, isFalse);
      expect(calls.last.queryParameters, {
        'customer': 'C-1',
        'company': 'c',
        'start': '2026-12-01',
        'end': '2026-12-22',
      });
    });

    test('losing the connection prints it in the site design', () async {
      up();
      await settings.refresh();
      down();
      expect(utf8.decode(await print(() {})), '%PDF-phone');
      expect(pages.single, contains('02-12-2026|Sales Invoice|SI-1|50.00|'));
      expect(pages.single, contains('END-50'));
      expect(pages.single, contains('<u>HEAD</u>'));
    });
  });

  test('a draft without every price shows no total', () {
    const a = (code: 'A', name: 'أ', qty: 2, price: 10);
    const b = (code: 'B', name: 'ب', qty: 1, price: null);
    expect(printDraft(lines: [a])['grand_total'], 20);
    expect(printDraft(lines: [a, b]).containsKey('grand_total'), isFalse);
  });

  test('a bundle that is not one is rejected', () {
    expect(() => PrintBundle.fromJson({'version': 'x'}), throwsFormatException);
  });

  test('no company name, address or logo is written in the app', () {
    final banned = RegExp(
      r'nahda|alexas|\balex\b|اليكس|red technology|redtch|red erp',
      caseSensitive: false,
    );
    final found = [
      for (final f in Directory(
        'lib',
      ).listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart') && banned.hasMatch(f.readAsStringSync()))
          f.path,
      if (File('assets/logo.svg').existsSync()) 'assets/logo.svg',
    ];
    expect(found, isEmpty);
  });
}
