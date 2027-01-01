import 'package:flutter/material.dart';

import '../services/erp_service.dart';
import '../theme/app_theme.dart';
import '../utils/activity_report.dart' show dayLabel;
import '../utils/expense_export.dart';
import '../utils/money.dart';
import '../utils/stock_moves.dart' show stockQty;
import '../widgets/form_parts.dart';
import '../widgets/search_picker.dart';
import 'expenses_screen.dart';

class VehiclesScreen extends StatefulWidget {
  const VehiclesScreen({super.key});
  @override
  State<VehiclesScreen> createState() => _VehiclesState();
}

class _VehiclesState extends State<VehiclesScreen> {
  late Future<List<Map<String, dynamic>>> _vehicles = ErpService.myVehicles();

  Future<void> _refresh() async {
    final next = ErpService.myVehicles();
    setState(() => _vehicles = next);
    try {
      await next;
    } catch (_) {
      // Said on the page itself.
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.lightGray,
    appBar: AppBar(title: const Text('سياراتي')),
    body: FutureBuilder(
      future: _vehicles,
      builder: (context, snapshot) {
        final cars = snapshot.data;
        if (cars == null && !snapshot.hasError) {
          return const Center(child: CircularProgressIndicator());
        }
        return RefreshIndicator(
          color: AppColors.accent,
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              if (cars == null || cars.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    cars == null
                        ? 'تعذر تحميل السيارات. اسحب الشاشة لأسفل للمحاولة مرة أخرى.'
                        : 'لا توجد سيارة مسجلة باسمك',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppColors.midGray),
                  ),
                )
              else
                for (final car in cars)
                  _Vehicle(
                    key: ValueKey((car['name'], identityHashCode(cars))),
                    car: car,
                    only: cars.length == 1,
                    onReturn: _refresh,
                  ),
            ],
          ),
        );
      },
    ),
  );
}

/// One thing done to a car: what, when and for how much.
typedef _Entry = ({String date, String title, String details, num amount});

class _Vehicle extends StatefulWidget {
  const _Vehicle({
    super.key,
    required this.car,
    required this.only,
    required this.onReturn,
  });
  final Map<String, dynamic> car;
  final bool only;
  final VoidCallback onReturn;
  @override
  State<_Vehicle> createState() => _VehicleState();
}

class _VehicleState extends State<_Vehicle> {
  late final _name = widget.car['name'] as String;
  late final _plate = (widget.car['license_plate'] as String?) ?? _name;
  DateTimeRange? _range;
  late Future<List<_Entry>> _entries = _load();
  bool _all = false;

  static String _day(DateTime date) => date.toIso8601String().split('T').first;

  /// Fuel and service have a log with the odometer; oil and the rest are an
  /// expense only. Both are the car's.
  Future<List<_Entry>> _load() async {
    List<dynamic>? period(String field) => _range == null
        ? null
        : [
            field,
            'between',
            [_day(_range!.start), _day(_range!.end)],
          ];
    final employee = widget.car['employee'];
    final (logs, claims) = await (
      ErpService.getListSaved(
        'Vehicle Log',
        filters: [
          ['license_plate', '=', _name],
          ['docstatus', '=', 1],
          ?period('date'),
        ],
        fields: const ['date', 'odometer', 'fuel_qty', 'price', 'name'],
        limit: 0,
        orderBy: 'date desc,creation desc',
      ),
      ErpService.getListSaved(
        'Expense Claim',
        filters: [
          ['employee', '=', employee],
          ['docstatus', '=', 1],
          ?period('posting_date'),
        ],
        fields: const [
          'name',
          'posting_date',
          'grand_total',
          'total_claimed_amount',
          'vehicle_log',
          'remark',
          'docstatus',
          'status',
          'expenses.expense_type as expense_type',
        ],
        limit: 0,
        orderBy: 'posting_date desc, creation desc',
      ),
    ).wait;
    final ofLog = <String, ExpenseRow>{};
    final entries = <_Entry>[];
    final seen = <Object?>{};
    for (final claim in claims) {
      if (!seen.add(claim['name'])) continue;
      final row = ExpenseRow.fromClaim(claim);
      if (row.vehicle case final log? when log.isNotEmpty) {
        ofLog[log] = row;
      } else if (row.isVehicle &&
          expenseOfCar(row.note, _plate, onlyCar: widget.only)) {
        entries.add((
          date: row.date,
          title: row.type,
          details: noteWithoutCar(row.note, _plate),
          amount: row.amount,
        ));
      }
    }
    for (final log in logs) {
      final claim = ofLog[log['name']];
      final fuel = (log['fuel_qty'] as num?) ?? 0;
      final price = (log['price'] as num?) ?? 0;
      entries.add((
        date: '${log['date'] ?? ''}',
        title: claim?.type ?? (fuel > 0 ? 'بنزين' : 'صيانة'),
        details: [
          'العداد ${stockQty((log['odometer'] as num?) ?? 0)} كم',
          if (fuel > 0) '${stockQty(fuel)} لتر',
        ].join(' · '),
        amount: claim?.amount ?? fuel * price,
      ));
    }
    entries.sort((a, b) => b.date.compareTo(a.date));
    return entries;
  }

  Future<void> _record() async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ExpensesScreen(
          assignedVehicle: PickedRecord(name: _name, label: _plate),
        ),
      ),
    );
    if (mounted) widget.onReturn();
  }

  Future<void> _pickRange() async {
    final dates = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
      initialDateRange: _range,
      helpText: 'اختر الفترة',
      saveText: 'تم',
    );
    if (dates == null || !mounted) return;
    setState(() {
      _range = dates;
      _entries = _load();
    });
  }

  static IconData _icon(String type) => switch (type) {
    'بنزين' => Icons.local_gas_station_rounded,
    'صيانة' => Icons.build_rounded,
    'زيت' => Icons.oil_barrel_rounded,
    _ => Icons.receipt_long_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final car = widget.car;
    final kind = [
      for (final part in [car['make'], car['model']])
        if ('${part ?? ''}'.trim().isNotEmpty) '$part',
    ].join(' ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.white,
              borderRadius: BorderRadius.circular(AppRadius.card),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: AppColors.accent.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        Icons.directions_car_rounded,
                        color: AppColors.accentInk,
                        size: 28,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _plate,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          if (kind.isNotEmpty)
                            Text(
                              kind,
                              style: const TextStyle(
                                color: AppColors.midGray,
                                fontSize: 13,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'آخر قراءة للعداد: '
                  '${stockQty((car['last_odometer'] as num?) ?? 0)} كم',
                  style: const TextStyle(fontSize: 14),
                ),
                const SizedBox(height: 12),
                AddButton(label: 'تسجيل مصروف للسيارة', onPressed: _record),
              ],
            ),
          ),
          const SizedBox(height: 12),
          FutureBuilder(
            future: _entries,
            builder: (context, snapshot) =>
                _history(snapshot.data, failed: snapshot.hasError),
          ),
        ],
      ),
    );
  }

  Widget _history(List<_Entry>? entries, {required bool failed}) {
    final shown = _all ? entries : entries?.take(20).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'مصروفات السيارة',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                  if (entries != null && entries.isNotEmpty)
                    Text(
                      'الإجمالي ${formatMoney(entries.fold<num>(0, (sum, e) => sum + e.amount))} ج.م',
                      style: const TextStyle(
                        color: AppColors.midGray,
                        fontSize: 13,
                      ),
                    ),
                ],
              ),
            ),
            TextButton.icon(
              onPressed: _pickRange,
              icon: const Icon(Icons.date_range_rounded, size: 18),
              label: Text(
                _range == null
                    ? 'كل الفترات'
                    : '${_day(_range!.start)} - ${_day(_range!.end)}',
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (failed)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('تعذر تحميل مصروفات السيارة'),
          )
        else if (shown == null)
          const LinearProgressIndicator()
        else if (shown.isEmpty)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Text(
              'لا توجد مصروفات مسجلة لهذه السيارة',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.midGray),
            ),
          )
        else ...[
          for (final entry in shown)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: AppColors.white,
                borderRadius: BorderRadius.circular(AppRadius.card),
                child: ListTile(
                  leading: Icon(_icon(entry.title), color: AppColors.accentInk),
                  title: Text(
                    entry.title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                  ),
                  subtitle: Text(
                    [
                      dayLabel(entry.date),
                      if (entry.details.isNotEmpty) entry.details,
                    ].join('\n'),
                    style: const TextStyle(
                      color: AppColors.midGray,
                      fontSize: 12.5,
                    ),
                  ),
                  trailing: Text(
                    '${formatMoney(entry.amount)} ج.م',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                    ),
                  ),
                ),
              ),
            ),
          if (shown.length < entries!.length)
            TextButton(
              onPressed: () => setState(() => _all = true),
              child: const Text('عرض الكل'),
            ),
        ],
      ],
    );
  }
}
