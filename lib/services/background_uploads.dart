import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:redline_notices/redline_notices.dart';
import 'package:workmanager/workmanager.dart';

import '../local_db/app_database.dart';
import '../local_db/sync_job_type.dart';
import '../utils/companies.dart';
import 'auth_service.dart';
import 'erp_service.dart';
import 'photo_uploads.dart';
import 'secure_store.dart';
import 'sync_engine.dart';

/// Names the task, and the app to the task.
const _name = 'redline-photo-uploads';

/// Names the task to the app.
const _workerName = 'redline-background-worker';

/// Android wakes this, with the app closed or after a restart of the phone,
/// while documents or files are waiting and there is a network.
@pragma('vm:entry-point')
void uploadPhotosInBackground() {
  Workmanager().executeTask((_, _) async {
    DartPluginRegistrant.ensureInitialized();
    // Named before looking for the app, as the app does the other way round:
    // whichever comes second sees the other.
    final worker = _Worker();
    final app = IsolateNameServer.lookupPortByName(_name);
    try {
      if (await _appDoesIt(worker)) return true;
      await _sendAll(worker, app);
    } finally {
      worker.close();
    }
    return true;
  });
}

/// [app] is the name a closed app left behind, if any: another one there
/// means that the app was opened meanwhile.
Future<void> _sendAll(_Worker worker, SendPort? app) async {
  bool alone() => IsolateNameServer.lookupPortByName(_name) == app;
  final db = AppDatabase.instance;
  var waiting = true;
  PhotoUploads.onWaiting = (value) => waiting = value;
  var sent = 0, review = 0;
  SyncEngine.onSent = (s, r) {
    sent += s;
    review += r;
  };
  try {
    await Companies.instance.load();
    // Renews the session first, which may take longer than the short check
    // before every document allows.
    final reached = await ErpService.ping(timeout: const Duration(seconds: 25));
    final done =
        reached &&
        await SyncEngine.background(db, mayGoOn: alone).sendDocuments();
    worker.documentsDone();
    if (sent + review > 0) {
      await BackgroundUploads.tell(sent, review);
    } else if (!reached && alone() && await _documentsWait(db)) {
      await BackgroundUploads.tellServerIsBack();
    }
    if (done) await PhotoUploads(db).run(now: true);
  } catch (e) {
    debugPrint('Background upload: $e');
  } finally {
    await db.close();
  }
  if (!waiting && alone()) await Workmanager().cancelByUniqueName(_name);
}

Future<bool> _documentsWait(AppDatabase db) async {
  final jobs = await (db.jobsOf(
    await AuthService.owners(),
  )..where((t) => t.status.equals(SyncJobStatus.pending.name))).get();
  return jobs.any((job) => job.jobType != SyncJobType.photoAttach.name);
}

/// Answers an app that is opened while the task is sending.
class _Worker {
  _Worker() {
    IsolateNameServer.removePortNameMapping(_workerName);
    IsolateNameServer.registerPortWithName(_port.sendPort, _workerName);
    _port.listen((app) async {
      if (app is! SendPort) return;
      app.send(true);
      await _done.future;
      app.send(true);
    });
  }

  final _port = ReceivePort();
  final _done = Completer<void>();

  void documentsDone() {
    if (!_done.isCompleted) _done.complete();
  }

  void close() {
    documentsDone();
    if (IsolateNameServer.lookupPortByName(_workerName) == _port.sendPort) {
      IsolateNameServer.removePortNameMapping(_workerName);
    }
    // After the answers above have left.
    Timer(Duration.zero, _port.close);
  }
}

/// The app may be open or merely out of sight. It then does the work itself,
/// for two of them would send the same files and renew the same session.
Future<bool> _appDoesIt(_Worker worker) => _ask(
  _name,
  // Android keeps the app running only as long as this task does.
  wait: const Duration(minutes: 9),
  onAnswer: worker.documentsDone, // Or each would wait for the other.
);

/// Whether the one called [name] is there; completes when it has finished.
Future<bool> _ask(
  String name, {
  required Duration wait,
  void Function()? onAnswer,
}) async {
  final other = IsolateNameServer.lookupPortByName(name);
  if (other == null) return false;
  final port = ReceivePort();
  final answers = StreamIterator(port);
  try {
    other.send(port.sendPort);
    if (!await answers.moveNext().timeout(
      const Duration(seconds: 3),
      onTimeout: () => false,
    )) {
      return false; // Closed since it left its name.
    }
    onAnswer?.call();
    await answers.moveNext().timeout(wait, onTimeout: () => false);
    return true;
  } finally {
    port.close();
  }
}

abstract final class BackgroundUploads {
  static const _toldKey = 'red_erp_server_back_told';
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
    SyncEngine.beforeFirst = () =>
        _ask(_workerName, wait: const Duration(seconds: 90));
    SyncEngine.onSent = (sent, review) {
      // Whoever is looking at the app sees it there.
      final state = WidgetsBinding.instance.lifecycleState;
      if (state == AppLifecycleState.hidden ||
          state == AppLifecycleState.paused ||
          state == AppLifecycleState.detached) {
        unawaited(tell(sent, review));
      }
    };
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
          // The least Android allows.
          frequency: const Duration(minutes: 15),
          // The open app is already sending it.
          initialDelay: const Duration(minutes: 1),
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

  /// What the notice says after [sent] documents reached the server and
  /// [review] did not.
  @visibleForTesting
  static (String, String) words(int sent, int review) {
    final arrived = switch (sent) {
      1 => 'وصلت عملية واحدة محفوظة على الهاتف إلى الخادم.',
      2 => 'وصلت عمليتان محفوظتان على الهاتف إلى الخادم.',
      _ => 'وصلت العمليات المحفوظة على الهاتف إلى الخادم، وعددها $sent.',
    };
    if (review == 0) return ('اكتمل الإرسال إلى الخادم', arrived);
    const look = 'تعذر إرسال بعض العمليات. افتح التطبيق لمراجعتها.';
    return ('عمليات تحتاج إلى مراجعتك', sent == 0 ? look : '$arrived $look');
  }

  static Future<void> tell(int sent, int review) async {
    final (title, body) = words(sent, review);
    await _show(title, body);
    try {
      await const RealSecureStore().delete(_toldKey);
    } catch (_) {}
  }

  /// The server answers, yet this phone cannot send by itself: most often
  /// the session is over. Said at most once in six hours.
  static Future<void> tellServerIsBack() async {
    try {
      final domain = await AuthService.currentDomain();
      if (domain == null) return;
      const store = RealSecureStore();
      final told = DateTime.tryParse(await store.read(_toldKey) ?? '');
      final now = DateTime.now();
      if (told != null && now.difference(told) < const Duration(hours: 6)) {
        return;
      }
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      try {
        await dio.get<dynamic>('$domain/api/method/ping');
      } finally {
        dio.close();
      }
      await _show(
        'الخادم متاح الآن',
        'لديك عمليات محفوظة على الهاتف لم تُرسل بعد. افتح التطبيق لإتمام إرسالها.',
      );
      await store.write(_toldKey, now.toIso8601String());
    } catch (_) {
      // Still out of reach.
    }
  }

  static Future<void> _show(String title, String body) async {
    try {
      await RedlineNotices.show(
        title: title,
        body: body,
        payload: jsonEncode({
          'open': 'sync-queue',
          'event_id': 'uploads-${DateTime.now().millisecondsSinceEpoch}',
          'user': ?await AuthService.currentUserId(),
        }),
      );
    } catch (e) {
      debugPrint('Background notice not shown: $e');
    }
  }
}
