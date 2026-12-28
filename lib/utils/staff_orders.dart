import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../services/auth_service.dart';
import '../services/cache_service.dart';
import '../services/erp_service.dart';

typedef Json = Map<String, dynamic>;

/// The orders ("الأوامر") the signed-in user received and those they gave.
class StaffOrdersData {
  StaffOrdersData(Json raw, {this.savedAt})
    : canSend = raw['can_send'] == true,
      received = _rows(raw['received']),
      given = _rows(raw['given']);

  final bool canSend;
  final List<Json> received;
  final List<Json> given;

  /// Set when the server was unreachable and this is the last saved copy.
  final DateTime? savedAt;

  /// Still in force and not opened since they were last sent: the home screen.
  List<Json> get waiting =>
      received.where((o) => !isSeen(o) && o['enabled'] == 1).toList();

  static List<Json> _rows(dynamic value) =>
      ((value as List?) ?? const []).map((e) => Json.from(e as Map)).toList();
}

bool isSeen(Json row) => row['seen'] == true || row['seen'] == 1;

String shortTime(dynamic value) {
  final text = '${value ?? ''}';
  return text.length >= 16 ? text.substring(0, 16) : text;
}

/// See erpnext/red_app_patch/staff_orders.py: the server decides who may send
/// and to whom.
class StaffOrders {
  static const doctype = 'Staff Order';
  static const _module = '/api/method/red_app.staff_orders.';

  /// Bumped when orders changed, so the home screen reads them again.
  static final changed = ValueNotifier<int>(0);

  static Future<String> _key() async =>
      '${await AuthService.currentDomain()}|${await AuthService.currentUserId()}';

  static Future<StaffOrdersData> load() async {
    final key = await _key();
    final unsent = await _unsent(key);
    for (final name in unsent.toList()) {
      try {
        await _postSeen(name);
        unsent.remove(name);
      } on ErpException catch (e) {
        if (e.isConnectivityFailure) break;
        unsent.remove(name);
      }
    }
    await _saveUnsent(key, unsent);
    final result = await CacheService.getListCached(
      cacheDoctype: 'StaffOrders',
      cacheKey: key,
      fetch: () async => [await ErpService.callMethod('${_module}mine')],
    );
    final data = StaffOrdersData(
      result.rows.isEmpty ? const {} : result.rows.first,
      savedAt: result.fromCache ? result.cachedAt : null,
    );
    for (final order in data.received) {
      if (unsent.contains(order['name'])) order['seen'] = true;
    }
    return data;
  }

  /// Tells the sender this user opened the order. Without a connection it is
  /// kept and told with the next [load].
  static Future<void> markSeen(String name) async {
    try {
      await _postSeen(name);
    } on ErpException catch (e) {
      if (!e.isConnectivityFailure) return;
      final key = await _key();
      await _saveUnsent(key, {...await _unsent(key), name});
    }
    changed.value++;
  }

  static Future<void> _postSeen(String name) =>
      ErpService.callMethodPost('${_module}seen', params: {'name': name});

  static Future<Set<String>> _unsent(String key) async {
    final saved = await CacheService.read('StaffOrdersSeen', key);
    return {for (final row in saved?.rows ?? const <Json>[]) '${row['name']}'};
  }

  static Future<void> _saveUnsent(String key, Set<String> names) async {
    if (names.isEmpty && (await _unsent(key)).isEmpty) return;
    await CacheService.getListCached(
      cacheDoctype: 'StaffOrdersSeen',
      cacheKey: key,
      fetch: () async => [
        for (final name in names) {'name': name},
      ],
    );
  }

  static Future<List<Json>> people() async => (await ErpService.callMethodList(
    '${_module}people',
  )).map((e) => Json.from(e as Map)).toList();

  static Future<Json> save(Json order) async {
    final saved = await ErpService.callMethodPost(
      '${_module}save',
      params: {'data': jsonEncode(order)},
    );
    changed.value++;
    return saved;
  }

  static Future<void> setEnabled(String name, bool enabled) async {
    await ErpService.callMethodPost(
      '${_module}set_enabled',
      params: {'name': name, 'enabled': enabled ? 1 : 0},
    );
    changed.value++;
  }
}
