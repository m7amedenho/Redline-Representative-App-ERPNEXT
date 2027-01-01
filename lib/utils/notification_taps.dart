import 'dart:convert';

import '../services/secure_store.dart';

/// Android reports one tap on a notification more than once: as it happens,
/// and again as "the message that opened the app" the next time that is asked
/// for, even after the app was closed. Each is let through a single time.
class NotificationTaps {
  NotificationTaps([this._store = const RealSecureStore()]);

  static const _key = 'red_erp_opened_notifications';
  static const _kept = 30;

  final SecureStore _store;
  Future<void> _last = Future.value();
  List<String>? _opened;

  /// Whether the tap on [id] is new. One without an id always is.
  Future<bool> isNew(String? id) {
    if (id == null || id.isEmpty) return Future.value(true);
    final answer = _last.then((_) => _check(id));
    _last = answer.then((_) {}, onError: (_) {});
    return answer;
  }

  Future<bool> _check(String id) async {
    var opened = _opened;
    if (opened == null) {
      try {
        opened = (jsonDecode(await _store.read(_key) ?? '[]') as List)
            .cast<String>();
      } catch (_) {
        opened = [];
      }
    }
    if (opened.contains(id)) {
      _opened = opened;
      return false;
    }
    _opened = [...opened, id];
    if (_opened!.length > _kept) {
      _opened = _opened!.sublist(_opened!.length - _kept);
    }
    try {
      await _store.write(_key, jsonEncode(_opened));
    } catch (_) {
      // Remembered until the app closes, then.
    }
    return true;
  }
}
