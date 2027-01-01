import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/local_db/app_database.dart';
import 'package:red_erp/local_db/sync_job_type.dart';
import 'package:red_erp/services/auth_service.dart';
import 'package:red_erp/services/background_uploads.dart';
import 'package:red_erp/services/erp_service.dart';
import 'package:red_erp/services/photo_uploads.dart';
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

/// Behaves as red_app/mobile_expenses.py: one key, one expense.
class _Server implements HttpClientAdapter {
  bool offline = false, loseAnswers = false;

  /// Answers a recording with this status instead.
  int? refuse;
  final expenses = <String>{};
  int asked = 0;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    if (offline) throw const SocketException('offline');
    await body?.drain<void>();
    ResponseBody answer(Object? message, [int status = 200]) =>
        ResponseBody.fromString(
          jsonEncode({'message': message}),
          status,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
    if (o.path.endsWith('refresh_token')) return answer({}, 401);
    if (o.path.endsWith('site_features')) {
      return answer({'field_operations': true});
    }
    if (o.path.endsWith('record_expense') || o.path.contains('/resource/')) {
      asked++;
      if (refuse case final status?) return answer({}, status);
      final key = o.path.endsWith('record_expense')
          ? (jsonDecode((o.data as Map)['payload'] as String)
                    as Map)['requestId']
                as String
          : 'no key $asked';
      expenses.add(key);
      if (loseAnswers) throw const SocketException('lost');
      return answer({'name': 'X-1', 'expense_claim': 'EXP-$key'});
    }
    return answer('pong');
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  SyncStatusService.disableBackgroundWorkForTests = true;
  late Directory folder;
  late AppDatabase db;
  late _Server server;
  late List<(int, int)> told;
  late List<bool> wanted;

  Future<List<SyncJob>> jobs() => db.select(db.syncJobs).get();
  Future<List<String>> states() async =>
      (await jobs()).map((job) => job.status).toList();

  Future<void> save(
    Map<String, dynamic> payload, {
    SyncJobType type = SyncJobType.expenseClaimPersonalCreate,
    String status = 'pending',
  }) => db
      .into(db.syncJobs)
      .insert(
        SyncJobsCompanion.insert(
          jobType: type.name,
          payload: jsonEncode(payload),
          status: Value(status),
        ),
      );
  const issue = {
    'operation': 'create',
    'doctype': 'Issue',
    'data': {'subject': 'x'},
  };

  /// As if two minutes had passed.
  Future<void> later() => db
      .update(db.syncJobs)
      .write(
        SyncJobsCompanion(
          nextAttemptAt: Value(
            DateTime.now().subtract(const Duration(seconds: 2)),
          ),
        ),
      );

  setUp(() {
    folder = Directory.systemTemp.createTempSync('documents');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    server = _Server();
    SiteSettings.debugRoot = Directory('${folder.path}/site');
    SiteSettings.instance.debugReset();
    AuthService.debugOverrideStore(_Store());
    AuthService.debugOverrideDio(
      Dio(BaseOptions(validateStatus: (s) => s! < 500))
        ..httpClientAdapter = server,
    );
    ErpService.debugOverrideDio(Dio()..httpClientAdapter = server);
    told = [];
    wanted = [];
    SyncEngine.onSent = (sent, review) => told.add((sent, review));
    PhotoUploads.onWaiting = wanted.add;
  });
  tearDown(() async {
    SyncEngine.onSent = null;
    SyncEngine.beforeFirst = null;
    PhotoUploads.onWaiting = null;
    await db.close();
    folder.deleteSync(recursive: true);
  });

  test('the closed app sends what was saved, and says so', () async {
    await save({'requestId': 'a'});
    await save({'requestId': 'b'});
    server.offline = true;
    expect(await SyncEngine.background(db).sendDocuments(), isFalse);
    expect(await states(), ['pending', 'pending']);
    expect(told, isEmpty);

    server.offline = false;
    expect(await SyncEngine.background(db).sendDocuments(), isTrue);
    expect(await states(), ['success', 'success']);
    expect(server.expenses, {'a', 'b'});
    expect(told, [(2, 0)]);
  });

  test(
    'saving asks Android for the task at once; none is left after',
    () async {
      server.offline = true;
      SyncEngine.debugUse(db);
      await SyncEngine().enqueue(
        type: SyncJobType.expenseClaimPersonalCreate,
        payload: {'requestId': 'a'},
      );
      expect(wanted.first, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(wanted, everyElement(isTrue));
      server.offline = false;
      await SyncEngine().drainQueue(now: true);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(await states(), ['success']);
      expect(wanted.last, isFalse);
    },
  );

  test('a lost answer goes again after a while, and makes one', () async {
    await save({'requestId': 'a'});
    server.loseAnswers = true;
    final engine = SyncEngine.background(db);
    await engine.sendDocuments();
    final job = (await jobs()).single;
    expect((job.status, job.retryCount), ('pending', 1));
    expect(
      job.nextAttemptAt!.difference(DateTime.now()).inSeconds,
      inInclusiveRange(110, 121),
    );
    server.loseAnswers = false;
    await engine.sendDocuments();
    expect(server.asked, 1, reason: 'not before its time');
    await later();
    await engine.sendDocuments();
    expect(await states(), ['success']);
    expect(server.expenses, {'a'});
  });

  test('the proxy saying the server is away is not a refusal', () async {
    await save({'requestId': 'a'});
    for (final status in [502, 503, 504]) {
      server.refuse = status;
      await SyncEngine.background(db).sendDocuments();
      expect(await states(), ['pending']);
      await later();
    }
    expect(told, isEmpty);
    server.refuse = 417;
    await SyncEngine.background(db).sendDocuments();
    expect(await states(), ['failed']);
    expect(told, [(0, 1)]);
  });

  test('without a key a lost answer is for the user to check', () async {
    await save(issue, type: SyncJobType.genericApiCall);
    server.loseAnswers = true;
    await SyncEngine.background(db).sendDocuments();
    expect(await states(), ['needsReview']);
    await later();
    await SyncEngine.background(db).sendDocuments();
    expect(server.asked, 1);
  });

  test('it does not go round for ever', () async {
    await save({'requestId': 'a'});
    server.loseAnswers = true;
    for (var i = 0; i < 11; i++) {
      await SyncEngine.background(db).sendDocuments();
      if (i < 10) await later();
    }
    // Less and less often, before it is left to the user.
    final job = (await jobs()).single;
    expect(job.status, 'pending');
    expect(
      job.nextAttemptAt!.difference(DateTime.now()).inMinutes,
      inInclusiveRange(28, 30),
    );
    for (var i = 0; i < 90; i++) {
      await later();
      await SyncEngine.background(db).sendDocuments();
    }
    expect(await states(), ['needsReview']);
    expect(server.expenses, {'a'});
  });

  test('closed while sending: with a key again, else to check', () async {
    await save({'requestId': 'a'}, status: 'inProgress');
    await save(issue, type: SyncJobType.genericApiCall, status: 'inProgress');
    await SyncEngine.background(db).sendDocuments();
    expect(await states(), ['pending', 'needsReview']);
    await later();
    await SyncEngine.background(db).sendDocuments();
    expect(await states(), ['success', 'needsReview']);
  });

  test('a session that is over keeps the document waiting', () async {
    await save({'requestId': 'a'});
    server.refuse = 401;
    expect(await SyncEngine.background(db).sendDocuments(), isFalse);
    final job = (await jobs()).single;
    expect((job.status, job.retryCount), ('pending', 0));
    expect(job.nextAttemptAt, isNull);
  });

  test('the task stops as soon as the app is opened', () async {
    await save({'requestId': 'a'});
    await save({'requestId': 'b'});
    await SyncEngine.background(
      db,
      mayGoOn: () => server.expenses.isEmpty,
    ).sendDocuments();
    expect(await states(), ['success', 'pending']);
  });

  test('two at work together send each document once', () async {
    for (var i = 0; i < 6; i++) {
      await save({'requestId': '$i'});
    }
    await Future.wait([
      for (var i = 0; i < 2; i++) SyncEngine.background(db).sendDocuments(),
    ]);
    expect(await states(), everyElement('success'));
    expect(server.asked, 6);
  });

  test('what the notice says', () {
    expect(BackgroundUploads.words(1, 0).$2, contains('عملية واحدة'));
    expect(BackgroundUploads.words(2, 0).$2, contains('عمليتان'));
    expect(BackgroundUploads.words(7, 0).$2, contains('7'));
    expect(BackgroundUploads.words(0, 1).$2, startsWith('تعذر'));
    expect(BackgroundUploads.words(3, 1).$1, contains('مراجعتك'));
  });
}
