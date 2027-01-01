import 'dart:async';
import 'dart:convert';

import 'package:device_calendar/device_calendar.dart';
import 'package:flutter/foundation.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../utils/companies.dart';
import '../utils/due_reminders.dart';
import '../utils/money.dart';
import 'auth_service.dart';
import 'cache_service.dart';
import 'erp_service.dart';
import 'secure_store.dart';

/// Adds payment-due reminders straight into the device's own calendar app
/// (`device_calendar` — the standard Android Calendar Provider, not a
/// separate Google API integration). Whichever account already syncs that
/// calendar on the phone (a signed-in Google account, in the common case)
/// picks the event up automatically; the calendar app's own reminder/
/// notification system is what actually alerts the rep — this app doesn't
/// need to run in the background or manage its own notification schedule
/// for this.
class CalendarService {
  static final _plugin = DeviceCalendarPlugin();

  @visibleForTesting
  static SecureStore store = const RealSecureStore();
  static bool _timezoneReady = false;
  static String? lastError;

  static void _ensureTimezone() {
    if (_timezoneReady) return;
    tz_data.initializeTimeZones();
    // The ERP installation and its sales operation use Cairo dates.  A
    // named IANA zone preserves DST rules, unlike a fixed UTC offset.
    tz.setLocalLocation(tz.getLocation('Africa/Cairo'));
    _timezoneReady = true;
  }

  /// Ensures calendar permission, then picks a real writable calendar to
  /// add events to — prefers one that isn't read-only (a genuine synced
  /// account calendar, not e.g. a read-only holiday calendar). Returns
  /// null if permission is denied or the device genuinely has no calendar
  /// at all (callers should show that as a clear, specific failure, not a
  /// silent no-op).
  static Future<String?> _resolveWritableCalendarId({
    bool prompt = true,
  }) async {
    var hasPermissions = await _plugin.hasPermissions();
    if (hasPermissions.data != true) {
      // Background sync never shows the permission dialog.
      if (!prompt) return null;
      final requested = await _plugin.requestPermissions();
      if (requested.data != true) return null;
    }

    final calendarsResult = await _plugin.retrieveCalendars();
    final calendars = calendarsResult.data ?? const <Calendar>[];

    final writable = calendars
        .where((c) => c.isReadOnly == false && c.id != null)
        .toList();
    if (writable.isEmpty) {
      // Some Android phones expose only read-only holiday calendars until
      // an account calendar is created. Create an app-owned local calendar
      // once so reminders still work without requiring a Google account.
      final created = await _plugin.createCalendar(
        'مواعيد الاستحقاق',
        localAccountName: 'REDLINE',
      );
      if (created.data != null && created.data!.isNotEmpty) {
        return created.data;
      }
      lastError = created.errors
          .map((e) => e.errorMessage)
          .whereType<String>()
          .join('\n');
      if (lastError?.isEmpty ?? true) {
        lastError = 'لا يوجد تقويم قابل للكتابة وتعذر إنشاء تقويم محلي.';
      }
      return null;
    }

    final defaults = writable.where((c) => c.isDefault == true).toList();
    return (defaults.isNotEmpty ? defaults.first : writable.first).id;
  }

  // ─── The user's choice ─────────────────────────────────────────────────

  static const _oldSettingDoctype = 'CalendarDueSync';
  static const _autoDoctype = 'CalendarDueEvents';
  static const _manualDoctype = 'CalendarManualEvents';

  static Future<String> _scope() async =>
      '${await AuthService.currentDomain()}|${await AuthService.currentUserId()}';

  static String _settingKey(String scope) => 'red_erp_due_reminders|$scope';

  /// Kept apart from the cached documents, so signing out does not lose it.
  static Future<DueReminders> reminders() async {
    try {
      final scope = await _scope();
      final saved = await store.read(_settingKey(scope));
      if (saved != null) {
        return DueReminders.fromJson(jsonDecode(saved) as Map<String, dynamic>);
      }
      // Versions before 1.10 could only turn it on.
      final old = await CacheService.read(_oldSettingDoctype, scope);
      return DueReminders(auto: old?.rows.firstOrNull?['on'] == true);
    } catch (_) {
      return const DueReminders();
    }
  }

  /// Keeps [chosen] and brings the calendar in line with it, asking for the
  /// calendar permission where it is needed. Returns how many due dates have
  /// a reminder now, or null when nothing was changed ([lastError] says why).
  static Future<int?> saveReminders(DueReminders chosen) =>
      _oneAtATime(() async {
        lastError = null;
        try {
          _ensureTimezone();
          final scope = await _scope();
          final manual = await _rows(_manualDoctype, scope);
          final calendarId = chosen.auto || manual.isNotEmpty
              ? await _resolveWritableCalendarId()
              : null;
          if (chosen.auto && calendarId == null) {
            lastError ??= 'لم يُسمح للتطبيق باستخدام التقويم.';
            return null;
          }
          final due = chosen.auto ? await _dueRows(scope) : _nothingDue;
          await store.write(_settingKey(scope), jsonEncode(chosen.toJson()));
          final count = await _apply(scope, calendarId, due, chosen);
          for (final row in manual) {
            if (calendarId == null) break;
            await _putManual(scope, calendarId, row, chosen);
          }
          return count;
        } on ErpException catch (e) {
          lastError = e.message;
          return null;
        } catch (e) {
          debugPrint('Reminders not saved: $e');
          lastError = 'تعذر تحديث مواعيد التقويم.';
          return null;
        }
      });

  static const _nothingDue = <Map<String, dynamic>>[];

  static Future<List<Map<String, dynamic>>> _dueRows(String scope) async =>
      (await CacheService.getListCached(
        cacheDoctype: 'DueInvoices',
        cacheKey: Companies.key('v2|$scope'),
        fetch: () async => (await ErpService.callMethodList(
          '${ErpService.operations}due',
        )).map((x) => Map<String, dynamic>.from(x as Map)).toList(),
      )).rows;

  /// Called after the due list is refreshed. Does nothing unless the user
  /// turned it on, and never prompts for permission.
  static Future<void> syncDueIfEnabled(List<Map<String, dynamic>> dueRows) =>
      _oneAtATime(() async {
        final chosen = await reminders();
        if (!chosen.auto) return;
        _ensureTimezone();
        final calendarId = await _resolveWritableCalendarId(prompt: false);
        if (calendarId == null) return;
        await _apply(await _scope(), calendarId, dueRows, chosen);
      });

  /// Takes what this app added out of the calendar, when its user signs out:
  /// the next one must neither see it nor get it a second time.
  static Future<void> forget() => _oneAtATime(() async {
    for (final doctype in const [_autoDoctype, _manualDoctype]) {
      for (final row in await CacheService.readAll(doctype)) {
        await _remove(row);
      }
      await CacheService.invalidate(doctype);
    }
  });

  /// Two updates at once would each add the same date.
  static Future<void> _last = Future.value();
  static Future<T> _oneAtATime<T>(Future<T> Function() work) {
    final result = _last.then((_) => work());
    _last = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  // ─── Events ────────────────────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> _rows(
    String doctype,
    String scope,
  ) async => (await CacheService.read(doctype, scope))?.rows ?? const [];

  static Future<void> _remove(Map<String, dynamic> row) async {
    final calendar = row['calendarId'], event = row['eventId'];
    if (calendar is! String || event is! String) return;
    try {
      await _plugin.deleteEvent(calendar, event);
    } catch (_) {
      // Already gone, or the permission was taken back.
    }
  }

  /// Minutes before [start] at which to remind. The time of day stays the
  /// same over a change to summer time. When every chosen day has passed
  /// already, the due date itself is used, so there is always a reminder.
  @visibleForTesting
  static List<int> reminderMinutes(
    tz.TZDateTime start,
    List<int> days,
    tz.TZDateTime now,
  ) {
    final minutes =
        [
              for (final d in days)
                (
                  at: tz.TZDateTime(
                    start.location,
                    start.year,
                    start.month,
                    start.day - d,
                    start.hour,
                    start.minute,
                  ),
                ),
            ]
            .where((r) => r.at.isAfter(now))
            .map((r) => start.difference(r.at).inMinutes);
    return minutes.isEmpty ? const [0] : minutes.toList();
  }

  /// Returns the new event's id, or null with [lastError] set.
  static Future<String?> _add(
    String calendarId, {
    required String customer,
    required String document,
    required num amount,
    required String currency,
    required DateTime due,
    required DueReminders chosen,
  }) async {
    final start = tz.TZDateTime(
      tz.local,
      due.year,
      due.month,
      due.day,
      chosen.hour,
      chosen.minute,
    );
    final result = await _plugin.createOrUpdateEvent(
      Event(
        calendarId,
        title: 'استحقاق — $customer',
        description:
            'العميل: $customer\n'
            'المستند: $document\n'
            'المبلغ المستحق: ${formatMoney(amount)} $currency',
        start: start,
        end: start.add(const Duration(minutes: 30)),
        reminders: [
          for (final m in reminderMinutes(
            start,
            chosen.days,
            tz.TZDateTime.now(tz.local),
          ))
            Reminder(minutes: m),
        ],
      ),
    );
    final id = result?.data;
    if (id != null && id.isNotEmpty) return id;
    lastError = 'رفض تطبيق التقويم إضافة الموعد.';
    return null;
  }

  static String _currency(Object? code) =>
      code == null || code == '' || code == 'EGP' ? 'ج.م' : '$code';

  static String _dateOf(Object? date) =>
      '$date'.split(' ').first.split('T').first;

  /// Adds a reminder for one due date of one document. Adding it again
  /// replaces it. False means it was not added; [lastError] says why.
  static Future<bool> addPaymentReminder({
    required String customerName,
    required String documentName,
    required num amount,
    required DateTime dueDate,
    String? currency,
  }) => _oneAtATime(() async {
    lastError = null;
    try {
      _ensureTimezone();
      final calendarId = await _resolveWritableCalendarId();
      if (calendarId == null) {
        lastError ??= 'لم يُسمح للتطبيق باستخدام التقويم.';
        return false;
      }
      final scope = await _scope();
      final date = _dateOf(dueDate.toIso8601String());
      final auto = await _rows(_autoDoctype, scope);
      if (auto.any((r) => r['doc'] == documentName && r['date'] == date)) {
        return true; // Already there, with all the other due dates.
      }
      return await _putManual(scope, calendarId, {
        'doc': documentName,
        'date': date,
        'customer': customerName,
        'amount': amount,
        'currency': currency,
      }, await reminders());
    } catch (e) {
      debugPrint('Reminder not added: $e');
      lastError = 'تعذر إضافة التذكير إلى التقويم.';
      return false;
    }
  });

  static Future<bool> _putManual(
    String scope,
    String calendarId,
    Map<String, dynamic> row,
    DueReminders chosen,
  ) async {
    final rows = (await _rows(_manualDoctype, scope)).toList();
    for (final old in rows.toList()) {
      if (old['doc'] != row['doc'] || old['date'] != row['date']) continue;
      await _remove(old);
      rows.remove(old);
    }
    final id = await _add(
      calendarId,
      customer: '${row['customer']}',
      document: '${row['doc']}',
      amount: row['amount'] as num,
      currency: _currency(row['currency']),
      due: DateTime.parse('${row['date']}'),
      chosen: chosen,
    );
    if (id != null) {
      rows.add({...row, 'eventId': id, 'calendarId': calendarId});
    }
    await CacheService.put(_manualDoctype, scope, rows);
    return id != null;
  }

  static String _dueKey(Map<String, dynamic> r) =>
      '${r['name']}|${r['term'] ?? ''}|${r['dueDate']}';

  @visibleForTesting
  static List<Map<String, dynamic>> upcomingDue(
    List<Map<String, dynamic>> rows,
    DateTime today,
  ) {
    final start = DateTime(today.year, today.month, today.day);
    return rows.where((r) {
      final due = DateTime.tryParse('${r['dueDate'] ?? ''}');
      final amount = r['outstandingAmount'];
      return due != null &&
          !due.isBefore(start) &&
          amount is num &&
          amount > 0 &&
          r['name'] != null;
    }).toList();
  }

  /// One event per invoice due date (or payment term). Unchanged rows are
  /// left alone, changed ones replaced, paid and past ones removed. Returns
  /// the number of due dates in the calendar.
  static Future<int> _apply(
    String scope,
    String? calendarId,
    List<Map<String, dynamic>> dueRows,
    DueReminders chosen,
  ) async {
    final known = {
      for (final r in await _rows(_autoDoctype, scope))
        if (r['key'] is String) r['key'] as String: r,
    };
    final manual = (await _rows(_manualDoctype, scope)).toList();
    final manualBefore = manual.length;
    final now = tz.TZDateTime.now(tz.local);
    final next = <Map<String, dynamic>>[];
    try {
      for (final r in upcomingDue(dueRows, now)) {
        if (calendarId == null) break;
        final key = _dueKey(r);
        final label = '${r['customerLabel'] ?? r['customer'] ?? ''}';
        final amount = r['outstandingAmount'] as num;
        final date = _dateOf(r['dueDate']);
        final signature = '$label|$amount|$date|${chosen.signature}';
        final old = known[key];
        if (old != null &&
            old['sig'] == signature &&
            old['calendarId'] == calendarId) {
          next.add(known.remove(key)!);
          continue;
        }
        final id = await _add(
          calendarId,
          customer: label,
          document: '${r['name']}',
          amount: amount,
          currency: _currency(r['currency']),
          due: DateTime.parse(date),
          chosen: chosen,
        );
        if (id == null) {
          // Better the old reminder than none; tried again next time.
          if (old != null) next.add(known.remove(key)!);
          continue;
        }
        next.add({
          'key': key,
          'doc': r['name'],
          'date': date,
          'eventId': id,
          'calendarId': calendarId,
          'sig': signature,
        });
        for (final own in manual.toList()) {
          if (own['doc'] != r['name'] || own['date'] != date) continue;
          await _remove(own);
          manual.remove(own);
        }
      }
      for (final entry in known.entries.toList()) {
        await _remove(entry.value);
        known.remove(entry.key);
      }
    } finally {
      // Whatever stopped it, what is in the calendar stays known.
      await CacheService.put(_autoDoctype, scope, [...next, ...known.values]);
      if (manual.length != manualBefore) {
        await CacheService.put(_manualDoctype, scope, manual);
      }
    }
    return next.length;
  }
}
