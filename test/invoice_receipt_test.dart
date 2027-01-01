import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/local_db/app_database.dart';
import 'package:red_erp/local_db/sync_job_type.dart';
import 'package:red_erp/services/auth_service.dart';
import 'package:red_erp/services/erp_service.dart';
import 'package:red_erp/services/secure_store.dart';
import 'package:red_erp/services/site_settings.dart';
import 'package:red_erp/services/sync_engine.dart';
import 'package:red_erp/services/sync_status_service.dart';
import 'package:red_erp/utils/treasury_funds.dart';

/// Versions 2.3.0 to 2.3.2 took the money with the invoice. What they left in
/// a queue is still sent.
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

class _Server implements HttpClientAdapter {
  bool field = true;
  final sent = <(String, Map)>[];
  @override
  void close({bool force = false}) {}
  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    await body?.drain<void>();
    Object? message = 'pong';
    if (o.path.endsWith('site_features')) {
      message = {'field_operations': field};
    } else if (o.method == 'POST') {
      sent.add((o.path, o.data as Map));
      message = {'name': 'INV-1'};
    }
    return ResponseBody.fromString(
      jsonEncode({'message': message}),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

void main() {
  group('sent', () {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    SyncStatusService.disableBackgroundWorkForTests = true;
    late Directory folder;
    late AppDatabase db;
    late _Server server;
    setUp(() {
      folder = Directory.systemTemp.createTempSync('receipt');
      db = AppDatabase.forTesting(NativeDatabase.memory());
      server = _Server();
      SiteSettings.debugRoot = Directory('${folder.path}/site');
      SiteSettings.instance.debugReset();
      AuthService.debugOverrideStore(_Store());
      ErpService.debugOverrideDio(Dio()..httpClientAdapter = server);
    });
    tearDown(() async {
      await db.close();
      folder.deleteSync(recursive: true);
    });

    Map<String, dynamic> invoice({bool paid = true}) => {
      'customer': 'C',
      '_mobileKey': 'a' * 48,
      '_print': {'x': 1},
      if (paid)
        ErpService.receiptKey: {
          'amount': 500,
          'full': 1,
          'paid_to': '1110',
          'mode_of_payment': 'Cash',
        },
    };

    test('from the queue, both in one request under one key', () async {
      await db
          .into(db.syncJobs)
          .insert(
            SyncJobsCompanion.insert(
              jobType: SyncJobType.salesInvoiceCreate.name,
              payload: jsonEncode(invoice()),
            ),
          );
      final waiting = await db.select(db.syncJobs).get();
      // It enters the treasury with the approval, not before.
      expect(waitingFunds(waiting, '1110'), 0);

      await SyncEngine.background(db).sendDocuments();
      final (path, data) = server.sent.single;
      expect(path, endsWith('red_app.invoice_receipt.save'));
      expect(data['key'], 'a' * 48);
      expect(jsonDecode(data['payload'] as String), {'customer': 'C'});
      expect((jsonDecode(data['receipt'] as String) as Map)['amount'], 500);
      final job = (await db.select(db.syncJobs).get()).single;
      expect((job.status, job.resultName), ('success', 'INV-1'));
    });

    test('without money it goes the way it always did', () async {
      await ErpService.createDoc('Sales Invoice', invoice(paid: false));
      expect(server.sent.single.$1, endsWith('field_operations.create'));
    });

    test('a site that cannot take it refuses, never forgets it', () async {
      server.field = false;
      await expectLater(
        ErpService.createDoc('Sales Invoice', invoice()),
        throwsA(isA<ErpException>()),
      );
      expect(server.sent, isEmpty);
    });
  });
}
