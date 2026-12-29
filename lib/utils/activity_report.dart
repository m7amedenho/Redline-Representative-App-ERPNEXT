import '../services/erp_service.dart';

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
  String repLabel(Object? name) => _labels[name] ?? (name as String? ?? '—');

  num total(String key) => reps.fold<num>(0, (sum, r) => sum + (r[key] as num));

  int ofType(String type) =>
      visits.where((v) => v['visit_type'] == type).length;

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
}

String dayOf(Object? datetime) {
  final text = datetime?.toString() ?? '';
  return text.length >= 10 ? text.substring(0, 10) : text;
}

String timeOf(Object? datetime) {
  final text = datetime?.toString() ?? '';
  return text.length >= 16 ? text.substring(11, 16) : '';
}

/// The visit type that may be recorded before the customer is.
const newCustomerVisit = 'استهداف عميل جديد';

/// A visit to somebody with no customer record.
bool isNewCustomer(Map<String, dynamic> visit) =>
    (visit['customer'] as String? ?? '').isEmpty;

String customerOf(Map<String, dynamic> row) =>
    ((row['customer_name'] ?? row['customer']) as String?) ?? '—';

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

/// The report as one table for PDF and Excel: each rep's totals first, then
/// everything they did in the order it happened.
List<Map<String, String>> activityTable(ActivityData data) {
  String join(List<Object?> parts) => parts
      .map((p) => p?.toString().trim() ?? '')
      .where((p) => p.isNotEmpty)
      .join(' · ');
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
    'details': join([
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
          'details': join([v['territory'], v['notes']]),
          'amount': '',
        },
      for (final c in data.collections.where(mine))
        document(
          c,
          'تحصيل',
          join([
            c['mode_of_payment'],
            if (c['receipt_number'] != null) 'إيصال ${c['receipt_number']}',
            c['name'],
          ]),
        ),
      for (final s in data.sales.where(mine))
        document(
          s,
          s['is_return'] == 1 ? 'مرتجع' : 'فاتورة',
          join([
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

/// UTF-8 BOM and CRLF, so Excel opens the Arabic correctly.
String activityCsv(ActivityData data) {
  String q(String v) => '"${v.replaceAll('"', '""')}"';
  final lines = [
    activityColumns.values.map(q).join(','),
    for (final row in activityTable(data))
      activityColumns.keys.map((k) => q(row[k] ?? '')).join(','),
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
