import 'package:device_calendar/device_calendar.dart';
import 'package:flutter/foundation.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import 'auth_service.dart';
import 'cache_service.dart';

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

  /// Reps are reminded two days before each due date.
  static const _reminderBeforeMinutes = 2 * 24 * 60;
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
        'Red ERP - الاستحقاقات',
        localAccountName: 'Red ERP',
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

  /// Adds one reminder event for a single payment-schedule due date — a
  /// 30-minute event at 9:00 AM on [dueDate], with two reminders (the day
  /// before, and right at 9:00 AM on the day itself) so the rep actually
  /// gets a notification instead of just a silent calendar entry. Returns
  /// true on success; false means permission was denied or the device has
  /// no usable calendar — callers should surface that plainly, not treat
  /// it as "done".
  static Future<bool> addPaymentReminder({
    required String customerName,
    required String documentName,
    required num amount,
    required DateTime dueDate,
  }) async {
    lastError = null;
    try {
      _ensureTimezone();
      final calendarId = await _resolveWritableCalendarId();
      if (calendarId == null) {
        lastError ??= 'تعذر إنشاء تقويم Red ERP. تأكد من منح صلاحية التقويم.';
        return false;
      }

      final start = tz.TZDateTime(
        tz.local,
        dueDate.year,
        dueDate.month,
        dueDate.day,
        9,
      );
      final end = start.add(const Duration(minutes: 30));

      final event = Event(
        calendarId,
        title: 'استحقاق دفعة — $customerName',
        description:
            'مستند: $documentName\n'
            'المبلغ المستحق: ${amount.toStringAsFixed(2)} ج.م',
        start: start,
        end: end,
        reminders: [
          Reminder(minutes: 0),
          Reminder(minutes: _reminderBeforeMinutes),
        ],
      );

      final result = await _plugin.createOrUpdateEvent(event);
      if (result?.data != null) return true;
      lastError = result?.errors
          .map((e) => e.errorMessage)
          .whereType<String>()
          .join('\n');
      if (lastError?.isEmpty ?? true) {
        lastError = 'رفض تطبيق التقويم إضافة الحدث.';
      }
      return false;
    } catch (e) {
      lastError = e.toString();
      return false;
    }
  }

  // ─── Automatic due-date sync ───────────────────────────────────────────

  static const _settingDoctype = 'CalendarDueSync';
  static const _mapDoctype = 'CalendarDueEvents';

  static Future<String> _scope() async =>
      '${await AuthService.currentDomain()}|${await AuthService.currentUserId()}';

  /// Whether the rep turned on automatic due-date sync (per user).
  static Future<bool> isDueSyncEnabled() async {
    try {
      final row = await CacheService.read(_settingDoctype, await _scope());
      return row?.rows.firstOrNull?['on'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Turns sync on (asks for calendar permission and adds every upcoming due
  /// date now) or off (removes the events this app added). Returns how many
  /// due dates are in the calendar after the change, or null on failure
  /// ([lastError] says why).
  static Future<int?> setDueSyncEnabled(
    bool on,
    List<Map<String, dynamic>> dueRows,
  ) async {
    final scope = await _scope();
    if (!on) {
      await _syncDue(const [], prompt: false, removeAll: true);
      await CacheService.put(_settingDoctype, scope, [
        {'on': false},
      ]);
      return 0;
    }
    final count = await _syncDue(dueRows, prompt: true);
    if (count == null) return null;
    await CacheService.put(_settingDoctype, scope, [
      {'on': true},
    ]);
    return count;
  }

  /// Called after the due list is refreshed. Does nothing unless the rep
  /// turned sync on, and never prompts for permission.
  static Future<void> syncDueIfEnabled(
    List<Map<String, dynamic>> dueRows,
  ) async {
    if (!await isDueSyncEnabled()) return;
    await _syncDue(dueRows, prompt: false);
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

  /// One event per invoice due date (or payment term), at 9:00 on the due
  /// date, reminding two days before and on the day. Unchanged rows are left
  /// alone, changed ones updated, paid/removed ones deleted. Returns the
  /// number of due dates in the calendar, or null without permission.
  static Future<int?> _syncDue(
    List<Map<String, dynamic>> dueRows, {
    required bool prompt,
    bool removeAll = false,
  }) async {
    lastError = null;
    try {
      _ensureTimezone();
      final scope = await _scope();
      final saved = await CacheService.read(_mapDoctype, scope);
      final known = <String, Map<String, dynamic>>{
        for (final r in saved?.rows ?? const <Map<String, dynamic>>[])
          if (r['key'] is String) r['key'] as String: r,
      };

      final calendarId = await _resolveWritableCalendarId(prompt: prompt);
      if (calendarId == null) {
        lastError ??= 'لا توجد صلاحية للتقويم.';
        return null;
      }

      final now = tz.TZDateTime.now(tz.local);
      final wanted = removeAll
          ? const <Map<String, dynamic>>[]
          : upcomingDue(dueRows, DateTime(now.year, now.month, now.day));
      final next = <Map<String, dynamic>>[];

      for (final r in wanted) {
        final key = _dueKey(r);
        final label = '${r['customerLabel'] ?? r['customer'] ?? ''}';
        final amount = (r['outstandingAmount'] as num).toStringAsFixed(2);
        final dueText = '${r['dueDate']}'.split(' ').first.split('T').first;
        final signature = '$label|$amount|$dueText';
        final old = known.remove(key);
        if (old != null &&
            old['sig'] == signature &&
            old['calendarId'] == calendarId) {
          next.add(old);
          continue;
        }
        final due = DateTime.parse(dueText);
        final start = tz.TZDateTime(tz.local, due.year, due.month, due.day, 9);
        final event = Event(
          calendarId,
          eventId: old?['calendarId'] == calendarId
              ? (old?['eventId'] as String?)
              : null,
          title: 'استحقاق — $label',
          description:
              'العميل: $label\n'
              'فاتورة: ${r['name']}\n'
              'المبلغ المستحق: $amount ج.م\n'
              'تاريخ الاستحقاق: $dueText',
          start: start,
          end: start.add(const Duration(minutes: 30)),
          reminders: [
            Reminder(minutes: _reminderBeforeMinutes),
            Reminder(minutes: 0),
          ],
        );
        final result = await _plugin.createOrUpdateEvent(event);
        final id = result?.data;
        if (id == null || id.isEmpty) continue;
        next.add({
          'key': key,
          'eventId': id,
          'calendarId': calendarId,
          'sig': signature,
        });
      }

      // Paid, cancelled or past: remove what this app added before.
      for (final old in known.values) {
        final cal = old['calendarId'] as String?;
        final id = old['eventId'] as String?;
        if (cal != null && id != null) {
          try {
            await _plugin.deleteEvent(cal, id);
          } catch (_) {}
        }
      }

      await CacheService.put(_mapDoctype, scope, next);
      return next.length;
    } catch (e) {
      lastError = e.toString();
      return null;
    }
  }
}
