import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:workmanager/workmanager.dart';

import '../local_db/app_database.dart';
import '../utils/companies.dart';
import 'photo_uploads.dart';
import 'sync_engine.dart';

const _name = 'redline-photo-uploads';

/// Android wakes this, with the app closed or after a restart of the phone,
/// while files are waiting and there is a network.
@pragma('vm:entry-point')
void uploadPhotosInBackground() {
  Workmanager().executeTask((_, _) async {
    DartPluginRegistrant.ensureInitialized();
    if (await _appDoesIt()) return true;
    final db = AppDatabase.instance;
    var waiting = true;
    PhotoUploads.onWaiting = (value) => waiting = value;
    try {
      await Companies.instance.load();
      await PhotoUploads(db).run(now: true);
    } catch (e) {
      debugPrint('Background upload: $e');
    } finally {
      await db.close();
    }
    if (!waiting) await Workmanager().cancelByUniqueName(_name);
    return true;
  });
}

/// The app may be open or merely out of sight. It then does the work itself,
/// for two of them would send the same files and renew the same session.
Future<bool> _appDoesIt() async {
  final app = IsolateNameServer.lookupPortByName(_name);
  if (app == null) return false;
  final port = ReceivePort();
  final answers = StreamIterator(port);
  try {
    app.send(port.sendPort);
    if (!await answers.moveNext().timeout(
      const Duration(seconds: 3),
      onTimeout: () => false,
    )) {
      return false; // Closed since it left its name.
    }
    // Android keeps the app running only as long as this task does.
    await answers.moveNext().timeout(
      const Duration(minutes: 9),
      onTimeout: () => false,
    );
    return true;
  } finally {
    port.close();
  }
}

abstract final class BackgroundUploads {
  static bool? _wanted;

  /// Called once when the app starts, before the queue does.
  static Future<void> start() async {
    if (!Platform.isAndroid) return;
    final port = ReceivePort();
    IsolateNameServer.removePortNameMapping(_name);
    IsolateNameServer.registerPortWithName(port.sendPort, _name);
    port.listen((task) async {
      if (task is! SendPort) return;
      task.send(true);
      try {
        await SyncEngine().drainQueue(now: true);
      } finally {
        task.send(true);
      }
    });
    PhotoUploads.onWaiting = (waiting) => unawaited(_want(waiting));
    try {
      await Workmanager().initialize(uploadPhotosInBackground);
    } catch (e) {
      debugPrint('Background uploads unavailable: $e');
    }
  }

  static Future<void> _want(bool wanted) async {
    if (_wanted == wanted) return;
    _wanted = wanted;
    try {
      if (wanted) {
        await Workmanager().registerPeriodicTask(
          _name,
          _name,
          frequency: const Duration(minutes: 15),
          constraints: Constraints(networkType: NetworkType.connected),
          existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
        );
      } else {
        await Workmanager().cancelByUniqueName(_name);
      }
    } catch (e) {
      _wanted = null;
      debugPrint('Background uploads unavailable: $e');
    }
  }
}
