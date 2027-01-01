import 'package:latlong2/latlong.dart';

import '../services/auth_service.dart';
import '../services/cache_service.dart';
import '../services/erp_service.dart';
import 'companies.dart';
import 'money.dart' show formatMoney;

/// What the server sends for a period; see
/// erpnext/red_app_patch/mobile_activity.py. The server alone decides whose
/// work is in it.
class ActivityData {
  ActivityData(this.json);

  final Map<String, dynamic> json;

  static List<Map<String, dynamic>> _rows(dynamic value) =>
      (value as List? ?? const []).cast<Map<String, dynamic>>();

  late final reps = _rows(json['reps']);
  late final choices = _rows(json['choices']);
  late final visits = _rows(json['visits']);
  late final collections = _rows(json['collections']);
  late final sales = _rows(json['sales']);
  late final visitTypes = (json['visit_types'] as List? ?? const [])
      .cast<String>();
  String get currency => (json['currency'] as String?) ?? '';
  bool get truncated => json['truncated'] == true;
  bool get oneDay => json['from_date'] == json['to_date'];

  late final _labels = {
    for (final r in [...choices, ...reps])
      r['name'] as String: r['label'] as String,
  };
  String repLabel(Object? name) => _labels[name] ?? (name as String? ?? '-');

  num total(String key) => reps.fold<num>(0, (sum, r) => sum + (r[key] as num));

  int ofType(String type) =>
      visits.where((v) => visitTypesOf(v['visit_type']).contains(type)).length;

  /// Different customers over all reps, so one seen by two reps counts once.
  /// Someone who is not a customer yet is known by name only.
  int get customers => visits
      .map((v) => isNewCustomer(v) ? customerOf(v) : v['customer'])
      .toSet()
      .length;

  /// Each visit's place in its rep's day: 1, 2, 3...
  late final Map<String, int> order = () {
    final next = <String, int>{};
    return {
      for (final v in visits)
        v['name'] as String: next.update(
          '${v['sales_person']}|${dayOf(v['visit_datetime'])}',
          (n) => n + 1,
          ifAbsent: () => 1,
        ),
    };
  }();

  /// The stop before each visit, by the same rep on the same day.
  late final Map<String, Map<String, dynamic>> before = () {
    final last = <String, Map<String, dynamic>>{};
    final result = <String, Map<String, dynamic>>{};
    for (final v in visits) {
      final day = '${v['sales_person']}|${dayOf(v['visit_datetime'])}';
      final previous = last[day];
      if (previous != null) result[v['name'] as String] = previous;
      last[day] = v;
    }
    return result;
  }();

  /// The receipts taken at a visit: the one it points to, else those of the
  /// same rep, customer and day with the same paper number. A visit with more
  /// than one time has those of each.
  List<Map<String, dynamic>> receiptsOf(Map<String, dynamic> visit) {
    if (isNewCustomer(visit)) return const [];
    final times = timesOf(visit);
    if (times.isEmpty) return _receiptsAt(visit);
    return {
      for (final time in times)
        for (final receipt in _receiptsAt({
          ...time,
          'customer': visit['customer'],
          'sales_person': visit['sales_person'],
        }))
          receipt['name']: receipt,
    }.values.toList();
  }

  List<Map<String, dynamic>> _receiptsAt(Map<String, dynamic> visit) {
    if (visit['reference_doctype'] == 'Payment Entry') {
      final linked = collections
          .where((c) => c['name'] == visit['reference_name'])
          .toList();
      if (linked.isNotEmpty) return linked;
    }
    final paper = '${visit['receipt_number'] ?? ''}'.trim();
    if (paper.isEmpty) return const [];
    return collections
        .where(
          (c) =>
              c['customer'] == visit['customer'] &&
              c['sales_person'] == visit['sales_person'] &&
              dayOf(c['posting_date']) == dayOf(visit['visit_datetime']) &&
              '${c['receipt_number'] ?? ''}'.trim() == paper,
        )
        .toList();
  }

  /// Straight-line distance from the stop before, where both are known.
  double? kmFromLast(Map<String, dynamic> visit) {
    final a = pointOf(before[visit['name']]), b = pointOf(visit);
    return a == null || b == null ? null : const Distance()(a, b) / 1000;
  }
}

LatLng? pointOf(Map<String, dynamic>? visit) {
  final point = visit?['point'];
  return point is List && point.length == 2
      ? LatLng((point[0] as num).toDouble(), (point[1] as num).toDouble())
      : null;
}

const _weekdays = [
  'الاثنين',
  'الثلاثاء',
  'الأربعاء',
  'الخميس',
  'الجمعة',
  'السبت',
  'الأحد',
];

/// 2026-12-20 → الأحد 20-12-2026
String dayLabel(String day) {
  final date = DateTime.tryParse(day);
  return date == null
      ? day
      : '${_weekdays[date.weekday - 1]} ${day.split('-').reversed.join('-')}';
}

String joinDetails(List<Object?> parts) => parts
    .map((p) => p?.toString().trim() ?? '')
    .where((p) => p.isNotEmpty)
    .join(' · ');

/// A receipt in words: its amount, how it was paid and its paper number.
String receiptLabel(Map<String, dynamic> receipt) => joinDetails([
  formatMoney(receipt['amount'] as num, 2),
  receipt['mode_of_payment'],
  if ('${receipt['receipt_number'] ?? ''}'.trim().isNotEmpty)
    'إيصال ${receipt['receipt_number']}',
]);

String dayOf(Object? datetime) {
  final text = datetime?.toString() ?? '';
  return text.length >= 10 ? text.substring(0, 10) : text;
}

String timeOf(Object? datetime) {
  final text = datetime?.toString() ?? '';
  return text.length >= 16 ? text.substring(11, 16) : '';
}

/// What a visit was for: «تجارب، تحصيل» is two things.
List<String> visitTypesOf(Object? value) => [
  for (final part in '${value ?? ''}'.split('،'))
    if (part.trim().isNotEmpty) part.trim(),
];

/// The visit type that may be recorded before the customer is.
const newCustomerVisit = 'استهداف عميل جديد';

/// Each time the customer was visited that day, when it was more than once.
List<Map<String, dynamic>> timesOf(Map<String, dynamic> visit) => [
  for (final row in visit['stops'] as List? ?? const [])
    Map<String, dynamic>.from(row as Map),
];

/// A visit to somebody with no customer record.
bool isNewCustomer(Map<String, dynamic> visit) =>
    (visit['customer'] as String? ?? '').isEmpty;

String customerOf(Map<String, dynamic> row) =>
    ((row['customer_name'] ?? row['customer']) as String?) ?? '-';

String money(num value) => value.toStringAsFixed(2);

/// The time a visit saved without a connection was really made. Without it
/// the server would stamp the moment it was uploaded, and the day's route
/// would come out in the wrong order.
String visitTimeNow([DateTime? now]) => (now ?? DateTime.now())
    .toIso8601String()
    .substring(0, 19)
    .replaceFirst('T', ' ');

const activityColumns = {
  'rep': 'المندوب',
  'date': 'التاريخ',
  'time': 'الوقت',
  'kind': 'البيان',
  'customer': 'العميل',
  'details': 'التفاصيل',
  'amount': 'المبلغ',
};

/// Keys avoid the names the site's print design treats in its own way
/// ("customer" is never wrapped there, for one).
const visitColumns = {
  'when': 'اليوم والوقت',
  'who': 'العميل',
  'contact': 'الهاتف والعنوان',
  'line': 'خط السير',
  'kind': 'نوع الزيارة',
  'receipt': 'التحصيل',
  'route': 'المسار',
  'remark': 'الملاحظات',
};

/// Marks the rows that sum up the ones below them.
const summaryKey = 'row_kind';

/// Every visit in full, under its rep: a line with the rep's totals, then
/// the visits in the order they were made.
List<Map<String, String>> visitTable(ActivityData data) {
  final rows = <Map<String, String>>[];
  for (final rep in data.reps) {
    final own = data.visits
        .where((v) => v['sales_person'] == rep['name'])
        .toList();
    // With one rep only, an empty report still says whose it is.
    if (own.isEmpty && data.reps.length > 1) continue;
    final types = rep['types'] as Map;
    final km = own.fold<double>(0, (sum, v) => sum + (data.kmFromLast(v) ?? 0));
    rows.add({
      summaryKey: 'rep',
      'when': '${own.length} زيارة',
      'who': rep['label'] as String,
      'contact': '${rep['customers']} عميل',
      'line': '',
      'kind': joinDetails([
        for (final t in data.visitTypes)
          if ((types[t] as num? ?? 0) > 0) '$t ${types[t]}',
      ]),
      'receipt': formatMoney(rep['collections'] as num, 2),
      'route': km >= 0.1 ? '${km.toStringAsFixed(1)} كم' : '',
      'remark': (rep['sales'] as num) == 0
          ? ''
          : 'مبيعات ${formatMoney(rep['sales'] as num, 2)}',
    });
    for (final v in own) {
      final distance = data.kmFromLast(v);
      final paper = '${v['receipt_number'] ?? ''}'.trim();
      final receipts = data.receiptsOf(v);
      rows.add({
        'when':
            '${dayLabel(dayOf(v['visit_datetime']))} ${timeOf(v['visit_datetime'])}',
        'who': isNewCustomer(v) ? '${customerOf(v)} (غير مسجل)' : customerOf(v),
        'contact': joinDetails([v['phone'], v['address']]),
        'line': '${v['territory'] ?? ''}',
        'kind': '${v['visit_type'] ?? ''}',
        'receipt': receipts.isNotEmpty
            ? receipts.map(receiptLabel).join('، ')
            : paper.isEmpty
            ? ''
            : 'إيصال $paper',
        'route': joinDetails([
          'الزيارة ${data.order[v['name']]}',
          if (distance != null) '${distance.toStringAsFixed(1)} كم عن السابقة',
          if (pointOf(v) == null) 'الموقع غير مسجل',
        ]),
        'remark': '${v['notes'] ?? ''}'.trim(),
      });
    }
  }
  return rows;
}

/// The report as one table for PDF and Excel: each rep's totals first, then
/// everything they did in the order it happened.
List<Map<String, String>> activityTable(ActivityData data) {
  Map<String, String> summary(
    String label,
    num visits,
    num customers,
    int Function(String) ofType,
    num collections,
    num sales,
  ) => {
    'rep': label,
    'date': '',
    'time': '',
    'kind': 'إجمالي',
    'customer': '$customers عميل',
    'details': joinDetails([
      '$visits زيارة',
      for (final t in data.visitTypes) '$t ${ofType(t)}',
      'مبيعات ${money(sales)}',
      'تحصيلات ${money(collections)}',
    ]),
    'amount': '',
  };

  final rows = <Map<String, String>>[
    if (data.reps.length > 1)
      summary(
        'الكل',
        data.visits.length,
        data.customers,
        data.ofType,
        data.total('collections'),
        data.total('sales'),
      ),
    for (final r in data.reps)
      summary(
        r['label'] as String,
        r['visits'] as num,
        r['customers'] as num,
        (t) => ((r['types'] as Map)[t] as num?)?.toInt() ?? 0,
        r['collections'] as num,
        r['sales'] as num,
      ),
  ];
  for (final rep in data.reps) {
    bool mine(Map<String, dynamic> row) => row['sales_person'] == rep['name'];
    Map<String, String> document(
      Map<String, dynamic> row,
      String kind,
      String details,
    ) {
      final day = dayOf(row['posting_date']);
      return {
        'rep': rep['label'] as String,
        'date': day,
        // Entered on another day: that time says nothing about this one.
        'time': dayOf(row['creation']) == day ? timeOf(row['creation']) : '',
        'kind': kind,
        'customer': customerOf(row),
        'details': details,
        'amount': money(row['amount'] as num),
      };
    }

    final own = [
      for (final v in data.visits.where(mine))
        {
          'rep': rep['label'] as String,
          'date': dayOf(v['visit_datetime']),
          'time': timeOf(v['visit_datetime']),
          'kind': 'زيارة ${data.order[v['name']]} - ${v['visit_type']}',
          'customer': customerOf(v),
          'details': joinDetails([v['territory'], v['notes']]),
          'amount': '',
        },
      for (final c in data.collections.where(mine))
        document(
          c,
          'تحصيل',
          joinDetails([
            c['mode_of_payment'],
            if (c['receipt_number'] != null) 'إيصال ${c['receipt_number']}',
            c['name'],
          ]),
        ),
      for (final s in data.sales.where(mine))
        document(
          s,
          s['is_return'] == 1 ? 'مرتجع' : 'فاتورة',
          joinDetails([
            if (s['pending'] == true) 'لم تُعتمد، خارج الإجمالي',
            s['name'],
          ]),
        ),
    ];
    // List.sort is not stable; the index keeps the server's order on ties.
    final keyed = own.indexed.toList()
      ..sort((a, b) {
        final byTime = '${a.$2['date']} ${a.$2['time']}'.compareTo(
          '${b.$2['date']} ${b.$2['time']}',
        );
        return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
      });
    rows.addAll(keyed.map((e) => e.$2));
  }
  return rows;
}

String activityCsv(ActivityData data) =>
    _csv(activityColumns, activityTable(data));

String visitCsv(ActivityData data) => _csv(visitColumns, visitTable(data));

/// UTF-8 BOM and CRLF, so Excel opens the Arabic correctly.
String _csv(Map<String, String> columns, List<Map<String, String>> rows) {
  String q(String v) => '"${v.replaceAll('"', '""')}"';
  final lines = [
    columns.values.map(q).join(','),
    for (final row in rows) columns.keys.map((k) => q(row[k] ?? '')).join(','),
  ];
  return '\uFEFF${lines.join('\r\n')}\r\n';
}

class ActivityApi {
  static const _module = '/api/method/red_app.mobile_activity.';

  static Future<Map<String, dynamic>> report({
    required String from,
    required String to,
    required bool mine,
    String? rep,
  }) => ErpService.callMethod(
    '${_module}report',
    params: {
      'from_date': from,
      'to_date': to,
      'mine': mine ? 1 : 0,
      'sales_person': ?rep,
    },
  );

  /// The report, saved on the phone for when there is no connection.
  static Future<CachedListResult> saved({
    required DateTime from,
    required DateTime to,
    required bool mine,
    String? rep,
  }) async {
    final user = await AuthService.currentUserId();
    final start = dayOf(from.toIso8601String());
    final end = dayOf(to.toIso8601String());
    return CacheService.getListCached(
      cacheDoctype: 'ActivityReport',
      cacheKey: Companies.key('$user|$mine|$rep|$start|$end'),
      fetch: () async => [
        await report(from: start, to: end, mine: mine, rep: rep),
      ],
    );
  }

  static Future<CachedListResult> savedDueVisits() async =>
      CacheService.getListCached(
        cacheDoctype: 'DueVisits',
        cacheKey: '${await AuthService.currentUserId()}',
        fetch: dueVisits,
      );

  static Future<List<Map<String, dynamic>>> dueVisits() async =>
      (await ErpService.callMethodList(
        '${_module}due_visits',
      )).cast<Map<String, dynamic>>();

  static Future<Map<String, dynamic>> customer(String name) =>
      ErpService.callMethod(
        '${_module}customer_card',
        params: {'customer': name},
      );
}
