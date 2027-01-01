import 'dart:async';
import 'dart:convert';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../firebase_options.dart';
import '../main.dart' show openDocumentFromNotification, openSyncQueue;
import '../utils/notification_taps.dart';
import '../utils/swiped_notices.dart';
import 'auth_service.dart';
import 'erp_service.dart';
import 'prefetch_service.dart';

class PushNotificationService {
  PushNotificationService._();
  static final statusError = ValueNotifier<String?>(null);
  static const _local = MethodChannel('redline/notifications');
  static final List<StreamSubscription<dynamic>> _subscriptions = [];
  static final Set<String> _seen = {};
  static final _taps = NotificationTaps();
  static bool _registering = false;
  static bool _listenersInstalled = false;
  static int _session = 0;

  static Future<void> registerForCurrentUser() async {
    if (_registering) return;
    _registering = true;
    final generation = _session;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
          options: DefaultFirebaseOptions.currentPlatform,
        );
      }
      final messaging = FirebaseMessaging.instance;
      await _installListeners(messaging);
      final initial = await messaging.getInitialMessage();
      if (initial != null) await _openMessage(initial);
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        final payload = await _local.invokeMethod<String>('initialPayload');
        if (payload != null) {
          await _open(Map<String, dynamic>.from(jsonDecode(payload) as Map));
        }
      }
      final permission = await messaging.requestPermission().timeout(
        const Duration(seconds: 8),
      );
      if (permission.authorizationStatus == AuthorizationStatus.denied) {
        statusError.value = 'الإشعارات متوقفة من إعدادات الجهاز.';
        return;
      }
      await messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );
      final token = await messaging.getToken().timeout(
        const Duration(seconds: 8),
      );
      if (generation != _session) return;
      if (token == null) {
        statusError.value =
            'لم يتم الحصول على رمز إشعارات الجهاز. أعد المحاولة.';
        return;
      }
      await _saveToken(token).timeout(const Duration(seconds: 10));
      if (generation != _session) return;
      statusError.value = null;
    } catch (e) {
      statusError.value = 'تعذر تفعيل إشعارات الجهاز: $e';
    } finally {
      _registering = false;
    }
  }

  static Future<void> _installListeners(FirebaseMessaging messaging) async {
    if (_listenersInstalled) return;
    _listenersInstalled = true;
    _subscriptions.add(
      messaging.onTokenRefresh.listen((token) async {
        try {
          await _saveToken(token).timeout(const Duration(seconds: 10));
        } catch (e) {
          statusError.value = 'تعذر تحديث تسجيل الإشعارات: $e';
        }
      }),
    );
    _subscriptions.add(
      FirebaseMessaging.onMessageOpenedApp.listen(_openMessage),
    );
    _subscriptions.add(FirebaseMessaging.onMessage.listen(_foreground));
    _local.setMethodCallHandler((call) async {
      if (call.method == 'tap' && call.arguments is String) {
        await _open(
          Map<String, dynamic>.from(
            jsonDecode(call.arguments as String) as Map,
          ),
        );
      }
    });
  }

  static Future<bool> _belongsToSession(Map<String, dynamic> data) async {
    final domain = await AuthService.currentDomain();
    if (domain == null || await AuthService.currentUserId() == null) {
      return false;
    }
    final site = data['site'];
    final recipient = data['user'];
    if (recipient != null && recipient != await AuthService.currentUserId()) {
      return false;
    }
    return site == null ||
        Uri.tryParse(site.toString())?.host == Uri.tryParse(domain)?.host;
  }

  static Future<void> _openMessage(RemoteMessage message) => _open({
    '_message_id': ?message.messageId,
    ...message.data,
    if (message.notification?.title case final String title)
      '_display_title': title,
  });

  static Future<void> _markPushRead(Map<String, dynamic> data) async {
    final explicitName =
        data['notification_log'] ??
        (data['doctype'] == 'Notification Log' ? data['name'] : null);
    try {
      if (explicitName is String && explicitName.isNotEmpty) {
        await ErpService.markNotificationRead(explicitName);
        return;
      }

      final title = data['_display_title'];
      final doctype = data['doctype'];
      final document = data['name'];
      final user = await AuthService.currentUserId();
      if (title is! String ||
          title.isEmpty ||
          doctype is! String ||
          document is! String ||
          user == null) {
        return;
      }
      final matches = await ErpService.getList(
        'Notification Log',
        filters: [
          ['for_user', '=', user],
          ['document_type', '=', doctype],
          ['document_name', '=', document],
          ['subject', '=', title],
        ],
        fields: const ['name', 'read'],
        limit: 2,
      );
      if (matches.length == 1 &&
          (matches.single['read'] == 0 || matches.single['read'] == false)) {
        final name = matches.single['name'];
        if (name is String) await ErpService.markNotificationRead(name);
      }
    } catch (_) {
      // A read receipt may fail independently of opening the document.
    }
  }

  static Future<void> _open(Map<String, dynamic> data) async {
    if (!await _belongsToSession(data)) return;
    final id = data['event_id'] ?? data['_message_id'];
    if (!await _taps.isNew(id?.toString())) return;
    if (data['open'] == 'sync-queue') return openSyncQueue();
    unawaited(_markPushRead(data));
    final doctype = data['doctype'];
    final name = data['name'];
    if (doctype is String && name is String) {
      unawaited(openDocumentFromNotification(doctype, name));
      PrefetchService.handlePushRefresh(doctype);
    }
  }

  static bool _readingSwiped = false;

  /// Marks as read what the user swiped off the phone one by one. Kept on the
  /// phone until the server has it.
  static Future<void> readSwiped() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (_readingSwiped) return;
    _readingSwiped = true;
    try {
      final user = await AuthService.currentUserId();
      if (user == null) return;
      final json = await _local.invokeMethod<String>('swiped') ?? '[]';
      final swiped = readOfSwiped(
        json,
        user: user,
        now: DateTime.now().millisecondsSinceEpoch,
      );
      for (final name in swiped.read) {
        try {
          await ErpService.markNotificationRead(name);
        } on ErpException catch (e) {
          if (e.isConnectivityFailure) return;
          // Deleted meanwhile, say: asking again would not help.
        }
      }
      await _local.invokeMethod<void>('forgetSwiped', swiped.until);
    } catch (_) {
      // The next time the app opens.
    } finally {
      _readingSwiped = false;
    }
  }

  static Future<void> _foreground(RemoteMessage message) async {
    if (!await _belongsToSession(message.data)) return;
    final id = message.data['event_id']?.toString() ?? message.messageId;
    if (id != null && !_seen.add(id)) return;
    if (_seen.length > 200) _seen.remove(_seen.first);
    final doctype = message.data['doctype'];
    if (doctype is String) PrefetchService.handlePushRefresh(doctype);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        await _local.invokeMethod<void>('show', {
          'eventId': id,
          'title': message.notification?.title ?? 'إشعار جديد',
          'body': message.notification?.body ?? '',
          'payload': jsonEncode({
            '_message_id': ?message.messageId,
            ...message.data,
            if (message.notification?.title case final String title)
              '_display_title': title,
          }),
        });
      } catch (e) {
        statusError.value = 'تعذر عرض إشعار الجهاز: $e';
      }
    }
  }

  static Future<void> _saveToken(String token) async {
    await ErpService.callMethodPost(
      '/api/method/red_app.fcm.register_device',
      params: {'token': token},
    );
  }

  static Future<void> unregister() async {
    _session++;
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    _subscriptions.clear();
    _listenersInstalled = false;
    _seen.clear();
    if (Firebase.apps.isNotEmpty) {
      try {
        final token = await FirebaseMessaging.instance.getToken();
        if (token != null) {
          await ErpService.callMethodPost(
            '/api/method/red_app.fcm.unregister_device',
            params: {'token': token},
          );
        }
      } catch (_) {
        /* Logout still invalidates the device token below. */
      }
      try {
        await FirebaseMessaging.instance.deleteToken();
      } catch (_) {}
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        await _local.invokeMethod<void>('clear');
      } catch (_) {}
    }
    statusError.value = null;
  }
}
