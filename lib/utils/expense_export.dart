/// One expense line for the "My expenses" list and its exports.
class ExpenseRow {
  const ExpenseRow({
    required this.date,
    required this.type,
    required this.amount,
    required this.isVehicle,
    required this.status,
    this.reference,
    this.note,
    this.vehicle,
    this.pending = false,
  });

  final String date;
  final String type;
  final num amount;
  final bool isVehicle;
  final String status;
  final String? reference;
  final String? note;
  final String? vehicle;

  /// Saved on the phone, not yet confirmed by the server.
  final bool pending;

  static const vehicleTypes = {
    'بنزين',
    'صيانة',
    'زيت',
    'أخرى - مصروف سيارة',
    'أخري - مصروفات سيارة',
  };

  static bool isVehicleType(String type, {String? vehicleLog}) =>
      (vehicleLog != null && vehicleLog.isNotEmpty) ||
      vehicleTypes.contains(type);

  /// From an `Expense Claim` list row (fields requested by the screen).
  factory ExpenseRow.fromClaim(Map<String, dynamic> row) {
    final type = (row['expense_type'] as String?) ?? '-';
    final log = row['vehicle_log'] as String?;
    final docstatus = row['docstatus'];
    return ExpenseRow(
      date: (row['posting_date'] as String?) ?? '',
      type: type,
      amount:
          (row['grand_total'] as num?) ??
          (row['total_claimed_amount'] as num?) ??
          0,
      isVehicle: isVehicleType(type, vehicleLog: log),
      status: docstatus == 2
          ? 'ملغي'
          : docstatus == 0
          ? 'مسودة'
          : (row['status'] == 'Paid' ? 'مدفوع' : 'معتمد'),
      reference: row['name'] as String?,
      note: (row['remark'] as String?)?.trim(),
      vehicle: log,
    );
  }

  /// From a queued (offline) expense job payload.
  factory ExpenseRow.fromQueued(Map<String, dynamic> payload, String status) {
    final type = (payload['expenseType'] as String?) ?? '-';
    final plate = payload['licensePlate'] as String?;
    return ExpenseRow(
      date: (payload['expenseDate'] as String?) ?? '',
      type: type,
      amount: (payload['amount'] as num?) ?? 0,
      isVehicle: plate != null || isVehicleType(type),
      status: status,
      note: (payload['note'] as String?)?.trim(),
      vehicle: plate,
      pending: true,
    );
  }
}

/// How the car of an expense without a log is told: the server has no field
/// for it, so it opens the note.
const _carMark = 'السيارة: ';

String noteWithCar(String? plate, String note) => plate == null
    ? note
    : [_carMark + plate, if (note.isNotEmpty) note].join(' - ');

/// The note alone, where the car is already known.
String noteWithoutCar(String? note, String plate) {
  final text = (note ?? '').trim();
  for (final start in ['$_carMark$plate - ', '$_carMark$plate']) {
    if (text.startsWith(start)) return text.substring(start.length);
  }
  return text;
}

/// Whether an expense with no log of its own belongs to the car [plate]. One
/// that names no car is the only car's.
bool expenseOfCar(String? note, String plate, {required bool onlyCar}) {
  final text = (note ?? '').trim();
  if (!text.startsWith(_carMark)) return onlyCar;
  final rest = text.substring(_carMark.length);
  return rest == plate || rest.startsWith('$plate - ');
}

/// Excel-friendly CSV: UTF-8 BOM (so Arabic opens correctly in Excel),
/// CRLF line endings, every field quoted.
String expensesToCsv(List<ExpenseRow> rows) {
  String q(Object? v) => '"${(v ?? '').toString().replaceAll('"', '""')}"';
  final lines = <String>[
    [
      'التاريخ',
      'النوع',
      'التصنيف',
      'المبلغ',
      'الحالة',
      'المرجع',
      'السيارة',
      'ملاحظات',
    ].map(q).join(','),
    for (final r in rows)
      [
        r.date,
        r.type,
        r.isVehicle ? 'سيارة' : 'شخصي',
        r.amount.toStringAsFixed(2),
        r.status,
        r.reference ?? '',
        r.vehicle ?? '',
        r.note ?? '',
      ].map(q).join(','),
    [
      'الإجمالي',
      '',
      '',
      rows.fold<num>(0, (s, r) => s + r.amount).toStringAsFixed(2),
      '',
      '',
      '',
      '',
    ].map(q).join(','),
  ];
  return '\uFEFF${lines.join('\r\n')}\r\n';
}
