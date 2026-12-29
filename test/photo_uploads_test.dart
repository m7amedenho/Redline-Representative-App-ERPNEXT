import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/local_db/app_database.dart';
import 'package:red_erp/local_db/sync_job_type.dart';
import 'package:red_erp/services/auth_service.dart';
import 'package:red_erp/services/erp_service.dart';
import 'package:red_erp/services/photo_uploads.dart';
import 'package:red_erp/services/secure_store.dart';
import 'package:red_erp/services/site_settings.dart';
import 'package:red_erp/services/sync_engine.dart';
import 'package:red_erp/services/sync_status_service.dart';
import 'package:sqlite3/sqlite3.dart' as raw;

class _Store implements SecureStore {
  final data = <String, String>{};
  void signIn(String user) => data.addAll({
    'red_erp_domain': 'https://erp.example.com',
    'red_erp_access_token': 'AT',
    'red_erp_refresh_token': 'RT',
    'red_erp_session_user': 'https://erp.example.com|$user',
  });
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

/// Behaves as red_app/mobile_files.py: one key, one attachment.
class _Server implements HttpClientAdapter {
  final files = <String, String>{};
  final doctypes = <String>[];
  final sent = <String>[];
  bool offline = false, loseAnswers = false, signedIn = true;

  /// A status code to refuse the upload with, by document.
  final refuse = <String, int>{};
  int now = 0, most = 0;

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
    if (o.path.endsWith('ping')) return answer('pong');
    if (o.path.endsWith('refresh_token')) return answer({}, 401);
    // A session that is over looks like a refused permission.
    if (!signedIn) return answer({}, 403);
    if (o.path.endsWith('get_logged_user')) return answer('x');
    Object? receipt(String key) => files.containsKey(key)
        ? {'saved': true, 'key': key, 'size': 1, 'docname': files[key]}
        : null;
    if (o.path.endsWith('status')) {
      final keys = jsonDecode((o.data as Map)['keys'] as String) as List;
      return answer({for (final key in keys) key: receipt(key as String)});
    }
    if (o.path.endsWith('record_expense')) {
      return answer({'payment_entry': 'PAY-9', 'expense_claim': 'EXP-9'});
    }
    if (o.path.contains('collect')) {
      return answer({'name': 'NEW-Payment Entry'});
    }
    if (o.path.endsWith('site_features')) {
      return answer({'field_operations': true});
    }
    if (o.path.endsWith('field_operations.create')) {
      return answer({'name': 'NEW-${(o.data as Map)['doctype']}'});
    }
    if (o.path.startsWith('/api/resource/') && o.method == 'POST') {
      return answer({'name': 'NEW-${o.path.split('/').last}'});
    }
    if (!o.path.endsWith('mobile_files.upload')) return answer([]);
    most = ++now > most ? now : most;
    await Future<void>.delayed(const Duration(milliseconds: 15));
    now--;
    final fields = Map.fromEntries((o.data as FormData).fields);
    final key = fields['key']!, docname = fields['docname']!;
    expect(key, matches(RegExp(r'^[a-f0-9]{48}$')));
    expect(fields['sha256'], matches(RegExp(r'^[a-f0-9]{64}$')));
    sent.add(key);
    if (refuse[docname] case final status?) return answer({}, status);
    files[key] = docname;
    doctypes.add('${fields['doctype']}/$docname');
    if (loseAnswers) throw const SocketException('lost');
    return answer(receipt(key));
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  SyncStatusService.disableBackgroundWorkForTests = true;
  late Directory folder;
  late AppDatabase db;
  late _Server server;
  late _Store store;

  Future<List<SyncJob>> jobs() => db.select(db.syncJobs).get();
  bool exists(SyncJob job) => File(job.localPhotoPath!).existsSync();

  /// Until nothing has moved for a while.
  Future<void> settle() async {
    var before = '';
    for (var still = 0; still < 6;) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
      final jobsNow = await jobs();
      final now = '${server.sent.length} $jobsNow';
      still = now == before && jobsNow.every((j) => j.status != 'inProgress')
          ? still + 1
          : 0;
      before = now;
    }
  }

  Future<void> photos(int count, {String docname = 'V-1'}) async {
    final paths = [
      for (var i = 0; i < count; i++)
        (File('${folder.path}/$docname-$i.jpg')..writeAsStringSync('$i')).path,
    ];
    await SyncEngine().attach('Customer Visit', docname, paths);
    await settle();
  }

  /// The same database and files, as after the app was closed.
  Future<void> reopen() async {
    SyncEngine.debugUse(db);
    SyncEngine();
    await settle();
  }

  setUp(() {
    folder = Directory.systemTemp.createTempSync('photos');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    server = _Server();
    SiteSettings.debugRoot = Directory('${folder.path}/site');
    SiteSettings.instance.debugReset();
    store = _Store()..signIn('rep@x.com');
    AuthService.debugOverrideStore(store);
    final dio = Dio()..httpClientAdapter = server;
    AuthService.debugOverrideDio(
      Dio(BaseOptions(validateStatus: (s) => s! < 500))
        ..httpClientAdapter = server,
    );
    ErpService.debugOverrideDio(dio);
    SyncEngine.debugUse(db);
  });
  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await db.close();
    folder.deleteSync(recursive: true);
  });

  test('five taken offline all arrive once and leave the phone', () async {
    server.offline = true;
    await photos(5);
    final waiting = await jobs();
    expect(waiting.map((j) => j.status), everyElement('pending'));
    expect(waiting.map((j) => j.uploadKey).toSet().length, 5);
    expect(waiting.first.sha256, sha256.convert(utf8.encode('0')).toString());
    expect(waiting.first.owner, 'https://erp.example.com|rep@x.com');
    expect(waiting.every(exists), isTrue);

    server.offline = false;
    await reopen();
    expect(server.files.length, 5);
    expect(server.sent.toSet(), waiting.map((j) => j.uploadKey).toSet());
    expect(server.sent.length, 5);
    expect(server.most, 2);
    expect(waiting.any(exists), isFalse);
    expect((await jobs()).map((j) => j.status), everyElement('success'));
    expect((await jobs()).map((j) => j.localPhotoPath), everyElement(isNull));
  });

  test('each kind of document made offline gets its own picture', () async {
    server.offline = true;
    const kinds = {
      SyncJobType.salesOrderCreate: 'Sales Order',
      SyncJobType.salesInvoiceCreate: 'Sales Invoice',
      SyncJobType.paymentEntryCreate: 'Payment Entry',
      SyncJobType.customerVisitCreate: 'Customer Visit',
      SyncJobType.materialRequestCreate: 'Material Request',
      SyncJobType.customerRegistrationCreate: 'Customer',
      SyncJobType.genericApiCall: 'Issue',
      SyncJobType.expenseClaimPersonalCreate: 'Expense Claim',
    };
    for (final MapEntry(key: type, value: doctype) in kinds.entries) {
      final file = File('${folder.path}/$doctype.jpg')..writeAsStringSync('x');
      await SyncEngine().enqueue(
        type: type,
        payload: switch (type) {
          SyncJobType.genericApiCall => {
            'operation': 'create',
            'doctype': 'Issue',
            'data': {'subject': 'x'},
          },
          SyncJobType.expenseClaimPersonalCreate => {'requestId': 'a' * 48},
          SyncJobType.paymentEntryCreate => {
            'custom_mobile_receipt_key': 'b' * 48,
          },
          _ => {'customer': 'C'},
        },
        attachments: [file.path],
      );
    }
    server.offline = false;
    await reopen();
    expect(
      (await jobs())
          .map((j) => (j.jobType, j.status, j.lastError))
          .where((j) => j.$2 != 'success'),
      isEmpty,
    );
    expect(server.doctypes.toSet(), {
      for (final doctype in kinds.values)
        '$doctype/${doctype == 'Expense Claim' ? 'EXP-9' : 'NEW-$doctype'}',
    });
    expect(server.doctypes.length, kinds.length);
  });

  test('a lost answer makes neither a copy nor a loss', () async {
    server.loseAnswers = true;
    await photos(1);
    final [job] = await jobs();
    expect(job.status, 'pending');
    expect(job.retryCount, 1);
    expect(exists(job), isTrue);
    final wait = job.nextAttemptAt!.difference(DateTime.now()).inSeconds;
    expect(wait, inInclusiveRange(7, 10));

    await SyncEngine().drainQueue();
    await settle();
    expect(server.sent.length, 1, reason: 'not before its time');
    server.loseAnswers = false;
    await SyncEngine().drainQueue(now: true);
    await settle();
    expect((await jobs()).single.status, 'success');
    expect(server.sent.length, 1, reason: 'the server was asked first');
    expect(exists(job), isFalse);
  });

  test('closed while sending: goes on, with the same key', () async {
    server.offline = true;
    await photos(1);
    final [job] = await jobs();
    await db
        .update(db.syncJobs)
        .write(const SyncJobsCompanion(status: Value('inProgress')));
    server.offline = false;
    await reopen();
    expect(server.sent, [job.uploadKey]);
    expect((await jobs()).single.status, 'success');
  });

  test('closed between the receipt and the deletion: deletes later', () async {
    server.offline = true;
    await photos(1);
    final [job] = await jobs();
    await db
        .update(db.syncJobs)
        .write(const SyncJobsCompanion(status: Value('success')));
    server.offline = false;
    await reopen();
    expect(exists(job), isFalse);
    expect(server.sent, isEmpty);
  });

  test('waits grow and never end; one failure holds up no other', () async {
    server.refuse['V-1'] = 417;
    await photos(1);
    await photos(1, docname: 'V-2');
    expect((await jobs()).map((j) => j.status), ['pending', 'success']);
    final waits = <int>[];
    for (var i = 0; i < 7; i++) {
      final job = (await jobs()).first;
      waits.add(job.nextAttemptAt!.difference(DateTime.now()).inSeconds + 1);
      await SyncEngine().drainQueue(now: true);
      await settle();
    }
    for (final (i, wanted) in [10, 30, 60, 300, 900, 900, 900].indexed) {
      expect(waits[i], inInclusiveRange(wanted - 3, wanted + 1));
    }
    expect(exists((await jobs()).first), isTrue);
  });

  test('refused or no such document: for the user to review', () async {
    for (final status in [403, 404]) {
      server.refuse['V-$status'] = status;
      await photos(1, docname: 'V-$status');
    }
    final refused = await jobs();
    expect(refused.map((j) => j.status), everyElement('needsReview'));
    expect(refused.every(exists), isTrue);
    server.refuse.clear();
    for (final job in refused) {
      await SyncEngine().retry(job);
    }
    await settle();
    expect((await jobs()).map((j) => j.status), everyElement('success'));
  });

  test('a session that is over stops the queue until signing in', () async {
    server.signedIn = false;
    await photos(4);
    final waiting = await jobs();
    expect(waiting.map((j) => j.status), everyElement('pending'));
    expect(waiting.map((j) => j.retryCount), everyElement(0));
    server.signedIn = true;
    AuthService.onIdentity!();
    await settle();
    expect((await jobs()).map((j) => j.status), everyElement('success'));
    expect(server.sent.length, 4);
  });

  test('pictures of one user are never sent as another', () async {
    server.offline = true;
    await photos(2);
    final waiting = await jobs();
    await db.clearAllUserData(owner: (await AuthService.owners()).first);
    store.signIn('other@x.com');
    server.offline = false;
    await reopen();
    expect(server.sent, isEmpty);
    expect(waiting.every(exists), isTrue);
    expect(await SyncEngine().watch().first, isEmpty);

    store.signIn('rep@x.com');
    await reopen();
    expect(server.sent.length, 2);
    expect(waiting.any(exists), isFalse);
  });

  test('a user known by two names finds the same queue', () async {
    store.data['red_erp_cached_profile'] = '{"email":"rep@x.com"}';
    server.offline = true;
    await photos(1);
    store.signIn('rep');
    server.offline = false;
    await reopen();
    expect(server.sent.length, 1);
  });

  test('old copies nobody waits for go; waiting and new ones stay', () async {
    server.offline = true;
    await photos(1);
    final waiting = File((await jobs()).single.localPhotoPath!);
    final old = File('${folder.path}/old.jpg')..writeAsStringSync('x');
    final fresh = File('${folder.path}/new.jpg')..writeAsStringSync('x');
    for (final file in [waiting, old]) {
      file.setLastModifiedSync(
        DateTime.now().subtract(const Duration(days: 2)),
      );
    }
    await PhotoUploads.sweep(db, folder);
    expect(old.existsSync(), isFalse);
    expect(fresh.existsSync(), isTrue);
    expect(waiting.existsSync(), isTrue);
  });

  test('the queue of version 1.7.3 is kept by the update', () async {
    final file = File('${folder.path}/old.sqlite');
    raw.sqlite3.open(file.path)
      ..execute('''
        CREATE TABLE sync_jobs (id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
          job_type TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'pending',
          payload TEXT NOT NULL, steps TEXT, current_step_index INTEGER NOT NULL
          DEFAULT 0, retry_count INTEGER NOT NULL DEFAULT 0, last_error TEXT,
          result_doctype TEXT, result_name TEXT, depends_on_job_id INTEGER,
          local_photo_path TEXT, created_at INTEGER NOT NULL DEFAULT 0,
          updated_at INTEGER NOT NULL DEFAULT 0);
        CREATE TABLE reference_cache (doctype TEXT NOT NULL, name TEXT NOT NULL,
          data_json TEXT NOT NULL, cached_at INTEGER NOT NULL,
          PRIMARY KEY (doctype, name));
        PRAGMA user_version = 1;''')
      ..execute(
        'INSERT INTO sync_jobs (job_type, payload, local_photo_path) '
        "VALUES ('photoAttach', ?, ?)",
        [
          '{"doctype":"Issue","docname":"I-1"}',
          (File('${folder.path}/o.jpg')..writeAsStringSync('o')).path,
        ],
      )
      ..close();
    final old = AppDatabase.forTesting(NativeDatabase(file));
    await PhotoUploads(old).run();
    final job = (await old.select(old.syncJobs).get()).single;
    expect(job.status, 'success');
    expect(job.owner, 'https://erp.example.com|rep@x.com');
    expect(server.files.values, ['I-1']);
    await old.close();
  });
}
