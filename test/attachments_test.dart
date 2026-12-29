import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/local_db/app_database.dart';
import 'package:red_erp/local_db/sync_job_type.dart';
import 'package:red_erp/services/auth_service.dart';
import 'package:red_erp/services/erp_service.dart';
import 'package:red_erp/services/secure_store.dart';
import 'package:red_erp/services/sync_engine.dart';
import 'package:red_erp/services/sync_status_service.dart';
import 'package:red_erp/utils/attachment_draft.dart';
import 'package:red_erp/widgets/attachment_field.dart';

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
  /// Returns the answer, or throws a status code.
  late Object Function(RequestOptions) answer;
  final uploads = <String, String>{};
  @override
  void close({bool force = false}) {}
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    await requestStream?.drain<void>();
    var status = 200;
    Object body;
    try {
      body = answer(options);
      if (options.path.contains('upload')) {
        final form = options.data as FormData;
        final fields = Map.fromEntries(form.fields);
        final name = form.files.single.value.filename!;
        uploads[name] = '${fields['doctype']}/${fields['docname']}';
        body = {
          'saved': true,
          'key': fields['key'],
          'name': 'F',
          'file_url': '/f',
        };
      }
    } on int catch (code) {
      status = code;
      body = <String, dynamic>{};
    }
    return ResponseBody.fromString(
      jsonEncode({'message': body, 'data': body}),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  SyncStatusService.disableBackgroundWorkForTests = true;
  late Directory folder;
  late AppDatabase db;
  late _Server server;
  late AttachmentDraft draft;

  Future<List<SyncJob>> jobs() => db.select(db.syncJobs).get();
  Future<void> add(String name, {bool document = false}) async {
    final source = File('${folder.path}/$name')..writeAsStringSync('x');
    await draft.add(source.path, name: document ? name : null);
  }

  Future<void> settle() async {
    for (var i = 0; i < 100; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      if ((await jobs()).every((j) => j.status != 'inProgress') && i > 10) {
        return;
      }
    }
  }

  setUp(() async {
    folder = Directory.systemTemp.createTempSync('attachments');
    AttachmentDraft.debugFolder = Directory('${folder.path}/kept');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    server = _Server()..answer = (_) => throw 503;
    AuthService.debugOverrideStore(_Store());
    ErpService.debugOverrideDio(Dio()..httpClientAdapter = server);
    SyncEngine.debugUse(db);
    draft = AttachmentDraft();
  });
  tearDown(() async {
    await settle();
    await db.close();
    folder.deleteSync(recursive: true);
  });

  Future<int> queueExpense() => draft.handOver(
    (files) => SyncEngine().enqueue(
      type: SyncJobType.expenseClaimPersonalCreate,
      payload: {'requestId': 'a' * 48},
      attachments: files,
    ),
  );

  test('wait for their document, then go to it and leave the phone', () async {
    await add('a.jpg');
    await add('عقد 1.pdf', document: true);
    final kept = draft.paths;
    await queueExpense();
    expect(draft.paths, isEmpty);
    await settle();
    expect((await jobs()).map((j) => j.status), everyElement('pending'));
    expect(server.uploads, isEmpty);

    server.answer = (o) => o.path.endsWith('record_expense')
        ? {'payment_entry': 'PE-1', 'expense_claim': 'EXP-1'}
        : <String, dynamic>{};
    await SyncEngine().drainQueue();
    await settle();
    expect((await jobs()).map((j) => j.status), everyElement('success'));
    expect(server.uploads.values, everyElement('Expense Claim/EXP-1'));
    expect(server.uploads.length, 2);
    expect(server.uploads.keys.last, endsWith('_عقد 1.pdf'));
    expect(kept.any((path) => File(path).existsSync()), isFalse);
  });

  test('a refused document keeps its files; the form has its own', () async {
    await add('a.jpg');
    final handed = draft.paths;
    server.answer = (o) =>
        o.path.endsWith('record_expense') ? throw 417 : <String, dynamic>{};
    await queueExpense();
    await settle();
    await draft.takeBack(handed);
    final [parent, photo] = await jobs();
    expect(parent.status, 'failed');
    expect(photo.status, 'pending');
    expect(server.uploads, isEmpty);
    expect(draft.paths.single, isNot(handed.single));

    await SyncEngine().discard(parent);
    expect(await jobs(), isEmpty);
    expect(File(handed.single).existsSync(), isFalse);
    expect(File(draft.paths.single).existsSync(), isTrue);
  });

  test('one of an older version that arrived is not sent again', () async {
    await add('a.jpg');
    final path = draft.paths.single;
    final name = Uri.file(path).pathSegments.last;
    await db
        .into(db.syncJobs)
        .insert(
          SyncJobsCompanion.insert(
            jobType: 'photoAttach',
            payload: jsonEncode({'doctype': 'Issue', 'docname': 'I-1'}),
            status: const Value('inProgress'),
            localPhotoPath: Value(path),
          ),
        );
    server.answer = (o) => o.path.contains('/File')
        ? [
            {'file_name': name},
          ]
        : <String, dynamic>{};
    SyncEngine.debugUse(db);
    await SyncEngine().drainQueue();
    await settle();
    expect((await jobs()).single.status, 'success');
    expect(server.uploads, isEmpty);
  });

  test('a saved document stays saved when its files cannot go', () async {
    await add('a.jpg');
    server.answer = (o) => o.path.endsWith('mobile_files.upload')
        ? throw 403
        : <String, dynamic>{};
    await draft.attachTo('Customer Visit', 'V-1');
    await settle();
    final job = (await jobs()).single;
    expect(job.status, 'needsReview');
    expect(File(job.localPhotoPath!).existsSync(), isTrue);
  });

  test('leaving the form removes what was not handed over', () async {
    await add('a.jpg');
    final path = draft.paths.single;
    draft.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(File(path).existsSync(), isFalse);
  });

  testWidgets('the form offers three sources and removes a file', (
    tester,
  ) async {
    await tester.runAsync(() => add('عقد.pdf', document: true));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AttachmentField(draft: draft)),
      ),
    );
    expect(find.text('عقد.pdf'), findsOneWidget);
    await tester.tap(find.byTooltip('إزالة المرفق'));
    await tester.pump();
    expect(find.text('عقد.pdf'), findsNothing);
    await tester.tap(find.text('إرفاق صور أو ملفات'));
    await tester.pumpAndSettle();
    expect(find.byType(ListTile), findsNWidgets(3));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
  });
}
