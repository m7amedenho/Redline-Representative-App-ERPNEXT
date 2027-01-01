import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/local_db/app_database.dart';
import 'package:red_erp/screens/due_invoices_screen.dart';
import 'package:red_erp/services/auth_service.dart';
import 'package:red_erp/services/cache_service.dart';
import 'package:red_erp/services/calendar_service.dart';
import 'package:red_erp/services/secure_store.dart';
import 'package:red_erp/utils/due_reminders.dart';
import 'package:red_erp/utils/money.dart';
import 'package:red_erp/widgets/reminder_sheet.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

class _Store implements SecureStore {
  final values = <String, String>{};
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> delete(String key) async => values.remove(key);
}

const _channel = MethodChannel('plugins.builttoroam.com/device_calendar');

/// A phone calendar: its events by id.
final _events = <String, Map<String, dynamic>>{};
var _nextId = 1;
var _allowed = true;
var _refuseEvents = false;

Future<Object?> _calendar(MethodCall call) async {
  final args = call.arguments as Map?;
  switch (call.method) {
    case 'hasPermissions' || 'requestPermissions':
      return _allowed;
    case 'retrieveCalendars':
      return jsonEncode([
        {'id': '1', 'name': 'x', 'isReadOnly': false, 'isDefault': true},
      ]);
    case 'createOrUpdateEvent':
      if (_refuseEvents) throw PlatformException(code: '500');
      final id = '${args!['eventId'] ?? _nextId++}';
      _events[id] = Map<String, dynamic>.from(args);
      return id;
    case 'deleteEvent':
      return _events.remove(args!['eventId']) != null;
  }
  return null;
}

List<int> _minutes(Map<String, dynamic> event) => [
  for (final r in event['reminders'] as List) (r as Map)['minutes'] as int,
];

Map<String, dynamic> _due(String name, int inDays, {num amount = 1500}) {
  final date = DateTime.now().add(Duration(days: inDays));
  return {
    'name': name,
    'customerLabel': 'محل $name',
    'dueDate': date.toIso8601String().substring(0, 10),
    'outstandingAmount': amount,
    'currency': 'EGP',
  };
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    CacheService.useTestDatabase(db);
    AuthService.debugOverrideStore(_Store());
    CalendarService.store = _Store();
    _events.clear();
    _allowed = true;
    _refuseEvents = false;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _channel,
      _calendar,
    );
  });
  tearDown(() => db.close());

  Future<void> choose(DueReminders chosen) async => CalendarService.store.write(
    'red_erp_due_reminders|${await AuthService.currentDomain()}|'
    '${await AuthService.currentUserId()}',
    jsonEncode(chosen.toJson()),
  );

  test('reminds on the chosen days at the chosen time', () async {
    await choose(
      const DueReminders(auto: true, days: [7, 1], hour: 18, minute: 30),
    );
    await CalendarService.syncDueIfEnabled([_due('A', 20)]);
    final event = _events.values.single;
    expect(_minutes(event), hasLength(2));
    // A change to summer time may fall in between.
    expect(_minutes(event).first, closeTo(7 * 1440, 60));
    expect(_minutes(event).last, closeTo(1440, 60));
    expect('${event['eventDescription']}', contains('1,500.00 ج.م'));
  });

  test('nothing is added unless it was turned on', () async {
    await CalendarService.syncDueIfEnabled([_due('A', 20)]);
    expect(_events, isEmpty);
  });

  test('a second update changes only what changed', () async {
    await choose(const DueReminders(auto: true));
    await CalendarService.syncDueIfEnabled([_due('A', 20), _due('B', 20)]);
    final before = _events.keys.toSet();
    expect(before, hasLength(2));
    await CalendarService.syncDueIfEnabled([_due('A', 20), _due('B', 20)]);
    expect(_events.keys.toSet(), before);

    // B is paid, and A in part.
    await CalendarService.syncDueIfEnabled([_due('A', 20, amount: 9)]);
    expect(
      '${_events.values.single['eventDescription']}',
      contains('9.00 ج.م'),
    );

    // Other days: the same invoice, still once.
    await choose(const DueReminders(auto: true, days: [3]));
    await CalendarService.syncDueIfEnabled([_due('A', 20, amount: 9)]);
    expect(_minutes(_events.values.single).single, closeTo(3 * 1440, 60));
  });

  test('two updates at once do not add a date twice', () async {
    await choose(const DueReminders(auto: true));
    final rows = [_due('A', 20)];
    await Future.wait([
      CalendarService.syncDueIfEnabled(rows),
      CalendarService.syncDueIfEnabled(rows),
    ]);
    expect(_events, hasLength(1));
  });

  test('a refusal by the calendar loses no reminder', () async {
    await choose(const DueReminders(auto: true));
    await CalendarService.syncDueIfEnabled([_due('A', 20)]);
    _refuseEvents = true;
    await CalendarService.syncDueIfEnabled([_due('A', 20, amount: 9)]);
    expect(_events, hasLength(1));
    _refuseEvents = false;
    await CalendarService.syncDueIfEnabled([_due('A', 20, amount: 9)]);
    expect(_events, hasLength(1));
  });

  test('signing out empties the calendar and keeps the choice', () async {
    await choose(const DueReminders(auto: true, days: [5]));
    await CalendarService.syncDueIfEnabled([_due('A', 20)]);
    await CalendarService.forget();
    expect(_events, isEmpty);
    await db.clearAllUserData();
    expect((await CalendarService.reminders()).days, [5]);
    await CalendarService.syncDueIfEnabled([_due('A', 20)]);
    expect(_events, hasLength(1));
  });

  test('one invoice by hand is there once, and not beside the rest', () async {
    final due = DateTime.now().add(const Duration(days: 20));
    Future<bool> add() => CalendarService.addPaymentReminder(
      customerName: 'محل',
      documentName: 'A',
      amount: 5,
      dueDate: due,
    );
    expect(await add(), isTrue);
    expect(await add(), isTrue);
    expect(_events, hasLength(1));

    // The new time holds for it too.
    await CalendarService.saveReminders(const DueReminders(days: [1]));
    expect(_minutes(_events.values.single).single, closeTo(1440, 60));

    await choose(const DueReminders(auto: true));
    await CalendarService.syncDueIfEnabled([_due('A', 20)]);
    expect(_events, hasLength(1));
    expect(await add(), isTrue);
    expect(_events, hasLength(1));
  });

  test('without the permission nothing is changed', () async {
    _allowed = false;
    expect(
      await CalendarService.saveReminders(const DueReminders(auto: true)),
      isNull,
    );
    expect(CalendarService.lastError, isNotNull);
    expect((await CalendarService.reminders()).auto, isFalse);
  });

  test('there is always a reminder, at the same hour all year', () {
    tz_data.initializeTimeZones();
    final cairo = tz.getLocation('Africa/Cairo');
    final start = tz.TZDateTime(cairo, 2027, 1, 10, 9);
    final now = tz.TZDateTime(cairo, 2027, 1, 8, 12);
    expect(CalendarService.reminderMinutes(start, [7, 2], now), [0]);
    expect(CalendarService.reminderMinutes(start, [7, 1, 0], now), [1440, 0]);
    // Summer time starts on the last Friday of April.
    final may = tz.TZDateTime(cairo, 2027, 5, 1, 9);
    expect(CalendarService.reminderMinutes(may, [7], now), [7 * 1440 - 60]);
  });

  test('a damaged choice falls back to the usual one', () {
    final read = DueReminders.fromJson({'on': true, 'days': [], 'hour': 99});
    expect((read.auto, read.hour), (true, 9));
    expect(read.days, [2, 0]);
    expect(const DueReminders(hour: 0).timeLabel, '12:00 صباحًا');
    expect(const DueReminders(hour: 13, minute: 5).timeLabel, '1:05 مساءً');
  });

  test('amounts and due dates are written to be read', () {
    expect(formatMoney(1234567.5), '1,234,567.50');
    expect(formatMoney(-1000, 0), '-1,000');
    expect(formatMoney(-0.001), '0.00');
    expect(formatMoney(999), '999.00');
    final now = DateTime(2027, 1, 10, 15);
    expect(dueStatus('2027-01-05', now).label, 'متأخرة 5 أيام');
    expect(dueStatus('2027-01-08', now).label, 'متأخرة يومين');
    expect(dueStatus('2027-01-10', now).label, 'تستحق اليوم');
    expect(dueStatus('2027-01-22', now).label, 'بعد 12 يومًا');
    expect(dueStatus(null, now).label, 'بدون تاريخ');
  });

  testWidgets('the sheet saves what was chosen', (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    DueReminders? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: ReminderSheet(
              current: const DueReminders(),
              save: (chosen) async {
                saved = chosen;
                return null;
              },
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('قبله بأسبوع'));
    await tester.tap(find.text('قبله بيومين'));
    await tester.tap(find.byType(Switch));
    await tester.pump();

    // Any hour and minute, typed into the clock.
    await tester.tap(find.text('وقت التنبيه'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.keyboard_outlined));
    await tester.pumpAndSettle();
    final clock = find.descendant(
      of: find.byType(TimePickerDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(clock.first, '7');
    await tester.enterText(clock.last, '45');
    await tester.tap(find.text('اختيار'));
    await tester.pumpAndSettle();
    expect(find.text('7:45 صباحًا'), findsOneWidget);

    await tester.tap(find.text('حفظ'));
    await tester.pump();
    expect(saved!.days, [7, 0]);
    expect(saved!.auto, isTrue);
    expect((saved!.hour, saved!.minute), (7, 45));

    await tester.tap(find.text('قبله بأسبوع'));
    await tester.tap(find.text('يوم الاستحقاق'));
    await tester.pump();
    expect(find.text('اختر موعدًا واحدًا على الأقل'), findsOneWidget);
  });
}
