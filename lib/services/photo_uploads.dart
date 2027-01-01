import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;

import '../local_db/app_database.dart';
import '../local_db/sync_job_type.dart';
import 'auth_service.dart';
import 'erp_service.dart';

/// Sends the `photoAttach` jobs of the queue, two at a time and apart from
/// the documents, so neither holds up the other. A file leaves the phone only
/// against the server's receipt; until then it is tried again without end.
/// Used by `SyncEngine`, and by the background task while the app is closed.
class PhotoUploads {
  PhotoUploads(this._db, {this.onLater});

  static const _waits = [
    Duration(seconds: 10),
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 5),
    Duration(minutes: 15),
  ];
  static const _together = 2;

  /// Told after every change whether files or documents are waiting, to keep
  /// the background task only as long as it is of use.
  static void Function(bool waiting)? onWaiting;

  /// Told when the next attempt is due.
  final void Function(DateTime at)? onLater;

  final AppDatabase _db;
  Future<void>? _running;
  bool _again = false, _now = false, _recovered = false, _signedOut = false;

  static Future<String?> hash(String path) async {
    try {
      return (await sha256.bind(File(path).openRead()).first).toString();
    } on FileSystemException {
      return null;
    }
  }

  /// Sends what is due; with [now], also what is waiting for its next
  /// attempt. Completes when nothing is left to send at the moment.
  Future<void> run({bool now = false}) {
    _again = true;
    _now |= now;
    return _running ??= _run();
  }

  Future<void> _run() async {
    var owners = const <String>[];
    try {
      while (_again) {
        _again = _signedOut = false;
        owners = await AuthService.owners();
        if (owners.isNotEmpty) await _db.adoptJobs(owners.first);
        if (!_recovered) await _recover();
        _recovered = true;
        if (_now) {
          _now = false;
          await (_db.update(_db.syncJobs)..where(
                (t) => _waiting(t, owners) & t.nextAttemptAt.isNotNull(),
              ))
              .write(const SyncJobsCompanion(nextAttemptAt: Value(null)));
        }
        await Future.wait([
          for (var i = 0; i < _together; i++) _sendAll(owners),
        ]);
      }
    } finally {
      _running = null;
    }
    final waiting =
        await (_db.select(_db.syncJobs)
              ..where((t) => _waiting(t, owners))
              ..orderBy([(t) => OrderingTerm.asc(t.nextAttemptAt)]))
            .get();
    // The documents too, for the same task sends them.
    final any =
        await (_db.jobsOf(owners)
              ..where((t) => t.status.equals(SyncJobStatus.pending.name))
              ..where((t) => t.dependsOnJobId.isNull())
              ..limit(1))
            .get();
    onWaiting?.call(any.isNotEmpty);
    if (waiting.isNotEmpty && !_signedOut) {
      onLater?.call(waiting.first.nextAttemptAt ?? DateTime.now());
    }
  }

  static Expression<bool> _waiting($SyncJobsTable t, List<String> owners) =>
      t.jobType.equals(SyncJobType.photoAttach.name) &
      t.status.equals(SyncJobStatus.pending.name) &
      t.dependsOnJobId.isNull() &
      AppDatabase.isMine(t, owners);

  /// After the app was closed in the middle of its work.
  Future<void> _recover() async {
    // Counted as an attempt: the server is asked first whether it arrived.
    await (_db.update(_db.syncJobs)..where(
          (t) =>
              t.jobType.equals(SyncJobType.photoAttach.name) &
              t.status.equals(SyncJobStatus.inProgress.name),
        ))
        .write(
          const SyncJobsCompanion(
            status: Value('pending'),
            retryCount: Value(1),
          ),
        );
    final kept =
        await (_db.select(_db.syncJobs)..where(
              (t) =>
                  t.jobType.equals(SyncJobType.photoAttach.name) &
                  t.status.equals(SyncJobStatus.success.name) &
                  t.localPhotoPath.isNotNull(),
            ))
            .get();
    for (final job in kept) {
      await _delete(job);
    }
  }

  Future<void> _sendAll(List<String> owners) async {
    while (!_signedOut) {
      final job = await _db.transaction(() async {
        final next =
            await (_db.select(_db.syncJobs)
                  ..where(
                    (t) =>
                        _waiting(t, owners) &
                        (t.nextAttemptAt.isNull() |
                            t.nextAttemptAt.isSmallerOrEqualValue(
                              DateTime.now(),
                            )),
                  )
                  ..orderBy([(t) => OrderingTerm.asc(t.id)])
                  ..limit(1))
                .getSingleOrNull();
        if (next != null) {
          await _update(
            next,
            const SyncJobsCompanion(status: Value('inProgress')),
          );
        }
        return next;
      });
      if (job == null) return;
      await _send(job);
    }
  }

  Future<void> _send(SyncJob job) async {
    try {
      final to = jsonDecode(job.payload) as Map<String, dynamic>;
      final doctype = to['doctype'] as String;
      final docname = to['docname'] as String;
      await _deliver(job, doctype, docname);
      // Recorded before the file goes: closed in between, the app deletes it
      // when it opens again.
      await (_db.update(_db.syncJobs)..where((t) => t.id.equals(job.id))).write(
        SyncJobsCompanion(
          status: Value(SyncJobStatus.success.name),
          resultDoctype: Value(doctype),
          resultName: Value(docname),
          lastError: const Value(null),
          nextAttemptAt: const Value(null),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _delete(job);
    } catch (e) {
      final error = e is ErpException ? e : null;
      if (error?.sessionExpired ?? false) _signedOut = true;
      final review =
          e is FileSystemException ||
          !_signedOut && const {403, 404}.contains(error?.statusCode);
      final tries = job.retryCount + (_signedOut ? 0 : 1);
      final wait = _waits[(tries - 1).clamp(0, _waits.length - 1)];
      await (_db.update(_db.syncJobs)..where(
            (t) =>
                t.id.equals(job.id) &
                t.status.equals(SyncJobStatus.inProgress.name),
          ))
          .write(
            SyncJobsCompanion(
              status: Value(
                review
                    ? SyncJobStatus.needsReview.name
                    : SyncJobStatus.pending.name,
              ),
              lastError: Value(switch (e) {
                ErpException() => e.message,
                FileSystemException() =>
                  'تعذرت قراءة الملف المحفوظ على الهاتف.',
                _ => 'حدث خطأ غير متوقع أثناء الرفع.',
              }),
              retryCount: Value(tries),
              nextAttemptAt: Value(
                review || _signedOut ? null : DateTime.now().add(wait),
              ),
              updatedAt: Value(DateTime.now()),
            ),
          );
    }
  }

  /// Returns only once the server has the file.
  Future<void> _deliver(SyncJob job, String doctype, String docname) async {
    final path = job.localPhotoPath;
    if (path == null) throw const FileSystemException();
    // Word, Excel and text files: the new endpoint does not take them.
    final other = !ErpService.photoKinds.contains(
      p.extension(path).toLowerCase(),
    );
    final key = job.uploadKey ?? ErpService.newRequestKey();
    final digest = job.sha256 ?? await hash(path);
    if (job.uploadKey == null || job.sha256 == null) {
      await _update(
        job,
        SyncJobsCompanion(uploadKey: Value(key), sha256: Value(digest)),
      );
    }
    if (job.retryCount > 0 || digest == null) {
      // The answer to an earlier attempt may have been lost on the way. One
      // made without a key is recognised by the file's name.
      if (other || job.uploadKey == null) {
        final files = await ErpService.getAttachments(doctype, docname);
        if (files.any((file) => file['file_name'] == p.basename(path))) return;
      }
      if (!other && await ErpService.photoReceipt(key) != null) return;
    }
    if (digest == null || !await File(path).exists()) {
      throw const FileSystemException();
    }
    if (other) {
      await ErpService.uploadFile(
        filePath: path,
        doctype: doctype,
        docname: docname,
      );
    } else {
      await ErpService.uploadPhoto(
        key: key,
        sha256: digest,
        filePath: path,
        doctype: doctype,
        docname: docname,
      );
    }
  }

  Future<void> _update(SyncJob job, SyncJobsCompanion change) => (_db.update(
    _db.syncJobs,
  )..where((t) => t.id.equals(job.id))).write(change);

  Future<void> _delete(SyncJob job) async {
    final path = job.localPhotoPath;
    if (path == null) return;
    final file = File(path);
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      return; // At the next start.
    }
    await _update(job, const SyncJobsCompanion(localPhotoPath: Value(null)));
  }

  /// Removes copies in [folder] that no job knows and that are over a day
  /// old: of forms that were left without saving.
  static Future<void> sweep(
    AppDatabase db,
    Directory folder, {
    Set<String> keep = const {},
  }) async {
    if (!await folder.exists()) return;
    final known = {
      ...keep,
      for (final job in await db.select(db.syncJobs).get())
        if (job.localPhotoPath case final path?) p.basename(path),
    };
    final yesterday = DateTime.now().subtract(const Duration(days: 1));
    await for (final file in folder.list()) {
      if (file is! File || known.contains(p.basename(file.path))) continue;
      try {
        if ((await file.lastModified()).isBefore(yesterday)) {
          await file.delete();
        }
      } on FileSystemException {
        // At the next start.
      }
    }
  }
}
