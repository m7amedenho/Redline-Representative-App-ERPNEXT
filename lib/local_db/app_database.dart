import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'tables.dart';

part 'app_database.g.dart';

/// The app's one local database — the offline `SyncJobs` queue and the
/// `ReferenceCache` read-through cache both live here rather than in
/// separate storage mechanisms, so a screen can join "is there a pending
/// job for this customer" against "what's the last cached balance" in one
/// query instead of reconciling two data sources by hand.
@DriftDatabase(tables: [SyncJobs, ReferenceCache])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  /// Test-only constructor — an in-memory database so widget/unit tests
  /// never touch the real on-device file.
  AppDatabase.forTesting(super.executor);

  /// The app has exactly one on-device database — every service
  /// (`SyncEngine`, `SyncStatusService`, the sync-queue screen) shares this
  /// single connection rather than each opening its own, matching the
  /// static-singleton style already used by `ErpService`/`AuthService`.
  static final AppDatabase instance = AppDatabase();

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.addColumn(syncJobs, syncJobs.uploadKey);
        await m.addColumn(syncJobs, syncJobs.sha256);
        await m.addColumn(syncJobs, syncJobs.nextAttemptAt);
        await m.addColumn(syncJobs, syncJobs.owner);
      }
    },
  );

  /// The queue of the signed-in user, see `AuthService.owners`.
  SimpleSelectStatement<$SyncJobsTable, SyncJob> jobsOf(List<String> owners) =>
      select(syncJobs)..where((t) => isMine(t, owners));

  static Expression<bool> isMine($SyncJobsTable t, List<String> owners) =>
      t.owner.isNull() | t.owner.isIn(owners);

  /// Jobs of an older version carry no owner; they are of whoever is signed
  /// in, for the queue used to be emptied when somebody else signed in.
  Future<void> adoptJobs(String owner) =>
      (update(syncJobs)..where((t) => t.owner.isNull())).write(
        SyncJobsCompanion(owner: Value(owner)),
      );

  /// Queries being watched look again, after a change they cannot see: made
  /// in the background, or in who is signed in.
  void lookAgain() => markTablesUpdated([syncJobs]);

  /// Removes what [owner] leaves on the phone when signing out: the cached
  /// documents and the finished jobs. Work that was not sent stays, hidden
  /// from other users, and goes on when its owner signs in again.
  Future<void> clearAllUserData({String? owner}) async {
    await transaction(() async {
      await delete(referenceCache).go();
      await adoptJobs(owner ?? '');
      // A finished job that still names a file has yet to delete it.
      await (delete(syncJobs)..where(
            (t) => t.status.equals('success') & t.localPhotoPath.isNull(),
          ))
          .go();
    });
  }
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, 'red_erp_local.sqlite'));
    return NativeDatabase.createInBackground(
      file,
      // The background upload opens the same file.
      setup: (db) => db.execute('PRAGMA busy_timeout = 10000'),
    );
  });
}
