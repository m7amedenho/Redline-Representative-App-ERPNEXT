import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/local_db/app_database.dart';
import 'package:red_erp/local_db/sync_job_type.dart';
import 'package:red_erp/services/auth_service.dart';
import 'package:red_erp/services/cache_service.dart';
import 'package:red_erp/services/erp_service.dart';
import 'package:red_erp/services/secure_store.dart';
import 'package:red_erp/services/site_settings.dart';
import 'package:red_erp/services/sync_engine.dart';
import 'package:red_erp/services/sync_status_service.dart';

class _Store implements SecureStore {
  final data = <String, String>{
    'red_erp_domain': 'https://erp.example.com',
    'red_erp_access_token': 'AT',
    'red_erp_refresh_token': 'RT',
    'red_erp_session_user': 'https://erp.example.com|rep@x.com',
  };
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

enum _Is { up, off, starting, noDatabase, cutAfterSaving }

/// Keeps one document for each key, as red_app does, and goes away.
class _Server implements HttpClientAdapter {
  _Is now = _Is.up;
  _Is Function()? next;
  final saved = <String, int>{};
  int sent = 0;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    await body?.drain<void>();
    if (next case final next?) now = next();
    ResponseBody answer(Object body, int status, String type) =>
        ResponseBody.fromString(
          body is String ? body : jsonEncode(body),
          status,
          headers: {
            Headers.contentTypeHeader: [type],
          },
        );
    switch (now) {
      case _Is.off:
        throw const SocketException('no route to host');
      case _Is.starting:
        return answer(
          '<html><h1>Bad Gateway</h1></html>',
          [502, 503, 504][sent++ % 3],
          'text/html',
        );
      case _Is.noDatabase:
        return answer(
          {
            'exc_type': 'OperationalError',
            'exception':
                "pymysql.err.OperationalError: (2003, \"Can't connect to MySQL server\")",
          },
          500,
          Headers.jsonContentType,
        );
      case _Is.up || _Is.cutAfterSaving:
    }
    Object message = 'pong';
    if (o.path.endsWith('site_features')) {
      message = {'field_operations': true};
    } else if (o.method == 'POST') {
      final data = o.data as Map;
      final payload = jsonDecode(data['payload'] as String) as Map;
      final key =
          (data['key'] ??
                  payload['requestId'] ??
                  payload['custom_mobile_receipt_key'])
              as String;
      saved.putIfAbsent(key, () => saved.length);
      if (now == _Is.cutAfterSaving) throw const SocketException('reset');
      message = {'name': 'D-${saved[key]}', 'expense_claim': 'D-${saved[key]}'};
    } else if (!o.path.endsWith('ping')) {
      return answer({'data': []}, 200, Headers.jsonContentType);
    }
    return answer({'message': message}, 200, Headers.jsonContentType);
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  SyncStatusService.disableBackgroundWorkForTests = true;
  late Directory folder;
  late AppDatabase db;
  late _Server server;

  setUp(() async {
    folder = Directory.systemTemp.createTempSync('flaky');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    server = _Server();
    SiteSettings.debugRoot = Directory('${folder.path}/site');
    SiteSettings.instance.debugReset();
    AuthService.debugOverrideStore(_Store());
    ErpService.debugOverrideDio(
      Dio(BaseOptions(validateStatus: (s) => s! < 500))
        ..httpClientAdapter = server,
    );
    expect(await ErpService.isFieldSite, isTrue);
  });
  tearDown(() async {
    await db.close();
    folder.deleteSync(recursive: true);
  });

  test('a server that is starting is away, it refuses nothing', () async {
    for (final state in [_Is.off, _Is.starting, _Is.noDatabase]) {
      server.now = state;
      for (var i = 0; i < 3; i++) {
        final fields = <String, dynamic>{'customer': 'C'};
        await expectLater(
          ErpService.createDoc('Sales Invoice', fields),
          throwsA(
            isA<ErpException>()
                .having((e) => e.isConnectivityFailure, 'kept', isTrue)
                .having((e) => e.sessionExpired, 'signed out', isFalse),
          ),
        );
        // What is then kept goes under the key already used.
        expect(fields['_mobileKey'], isA<String>());
      }
    }
  });

  test('a list saved before is still shown meanwhile', () async {
    CacheService.useTestDatabase(db);
    Future<CachedListResult> list() => CacheService.getListCached(
      cacheDoctype: 'Customer',
      cacheKey: 'mine',
      fetch: () async {
        await ErpService.getList('Customer', fields: const ['name']);
        return [
          {'name': 'C'},
        ];
      },
    );
    expect((await list()).fromCache, isFalse);
    for (final state in [_Is.off, _Is.starting, _Is.noDatabase]) {
      server.now = state;
      final shown = await list();
      expect((shown.fromCache, shown.rows.single['name']), (true, 'C'));
    }
  });

  for (var seed = 0; seed < 12; seed++) {
    test('cut again and again, each arrives once ($seed)', () async {
      final random = Random(seed);
      final keys = <String>{};
      final kinds = [
        SyncJobType.salesInvoiceCreate,
        SyncJobType.salesOrderCreate,
        SyncJobType.paymentEntryCreate,
        SyncJobType.customerVisitCreate,
        SyncJobType.materialRequestCreate,
        SyncJobType.customerRegistrationCreate,
        SyncJobType.expenseClaimPersonalCreate,
      ];
      for (var i = 0; i < 21; i++) {
        final kind = kinds[i % kinds.length];
        final key = ErpService.newRequestKey();
        keys.add(key);
        await db
            .into(db.syncJobs)
            .insert(
              SyncJobsCompanion.insert(
                jobType: kind.name,
                payload: jsonEncode({
                  switch (kind) {
                    SyncJobType.paymentEntryCreate =>
                      'custom_mobile_receipt_key',
                    SyncJobType.expenseClaimPersonalCreate => 'requestId',
                    _ => '_mobileKey',
                  }: key,
                  if (i == 0)
                    ErpService.receiptKey: {'amount': 5, 'paid_to': '1110'},
                }),
              ),
            );
      }
      // Any request may find the server in another state than the last did.
      server.next = () =>
          random.nextInt(3) > 0 ? _Is.up : _Is.values[random.nextInt(5)];
      for (var round = 0; round < 400; round++) {
        // Every round as after the app was closed and opened again.
        await SyncEngine.background(db).sendDocuments();
        await db
            .update(db.syncJobs)
            .write(
              SyncJobsCompanion(
                nextAttemptAt: Value(
                  DateTime.now().subtract(const Duration(seconds: 2)),
                ),
              ),
            );
        final jobs = await db.select(db.syncJobs).get();
        expect(
          jobs.map((job) => job.status).toSet().difference({
            'pending',
            'success',
          }),
          isEmpty,
          reason: 'nothing is left to the user',
        );
        if (jobs.every((job) => job.status == 'success')) break;
      }
      final jobs = await db.select(db.syncJobs).get();
      expect(jobs.map((job) => job.status), everyElement('success'));
      expect(server.saved.keys.toSet(), keys);
    });
  }
}
