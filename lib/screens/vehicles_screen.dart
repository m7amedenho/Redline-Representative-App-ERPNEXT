import 'package:flutter/material.dart';
import '../services/erp_service.dart';
import '../widgets/search_picker.dart';
import 'expenses_screen.dart';

class VehiclesScreen extends StatefulWidget {
  const VehiclesScreen({super.key});
  @override
  State<VehiclesScreen> createState() => _VehiclesState();
}

class _VehiclesState extends State<VehiclesScreen> {
  late Future<List<Map<String, dynamic>>> vehicles = ErpService.myVehicles();
  void refresh() => setState(() => vehicles = ErpService.myVehicles());
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('سياراتي'),
      actions: [
        IconButton(onPressed: refresh, icon: const Icon(Icons.refresh)),
      ],
    ),
    body: FutureBuilder(
      future: vehicles,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(
            child: Text('تعذر تحميل السيارات. حاول التحديث.'),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.data!.isEmpty) {
          return const Center(
            child: Text('لا توجد سيارة مرتبطة بموظف نشط لهذا الحساب'),
          );
        }
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            for (final car in snapshot.data!)
              _Vehicle(car: car, onReturn: refresh),
          ],
        );
      },
    ),
  );
}

class _Vehicle extends StatefulWidget {
  const _Vehicle({required this.car, required this.onReturn});
  final Map<String, dynamic> car;
  final VoidCallback onReturn;
  @override
  State<_Vehicle> createState() => _VehicleState();
}

class _VehicleState extends State<_Vehicle> {
  late final String name = widget.car['name'];
  DateTimeRange? range;
  late Future<List<Map<String, dynamic>>> logs = fetch();
  Future<List<Map<String, dynamic>>> fetch() => ErpService.getList(
    'Vehicle Log',
    filters: [
      ['license_plate', '=', name],
      ['docstatus', '=', 1],
      if (range != null)
        [
          'date',
          'between',
          [
            range!.start.toIso8601String().split('T').first,
            range!.end.toIso8601String().split('T').first,
          ],
        ],
    ],
    fields: const ['date', 'odometer', 'fuel_qty', 'price', 'name'],
    limit: 0,
    orderBy: 'date desc,creation desc',
  );
  @override
  Widget build(BuildContext context) {
    final v = widget.car;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            ListTile(
              leading: const Icon(Icons.directions_car),
              title: Text(v['license_plate'] ?? name),
              subtitle: Text(
                "${v['make'] ?? ''} • ${v['model'] ?? ''}\nالعداد ${v['last_odometer'] ?? '-'} كم • الوقود ${v['fuel_type'] ?? '-'}",
              ),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => ExpensesScreen(
                      assignedVehicle: PickedRecord(
                        name: name,
                        label: v['license_plate'] ?? name,
                      ),
                    ),
                  ),
                );
                if (mounted) {
                  setState(() => logs = fetch());
                  widget.onReturn();
                }
              },
              icon: const Icon(Icons.add),
              label: const Text('تسجيل مصروف سيارة'),
            ),
            TextButton.icon(
              icon: const Icon(Icons.date_range),
              label: const Text('تحديد فترة السجل'),
              onPressed: () async {
                final dates = await showDateRangePicker(
                  context: context,
                  firstDate: DateTime(2000),
                  lastDate: DateTime.now(),
                  initialDateRange: range,
                );
                if (dates != null && mounted) {
                  setState(() {
                    range = dates;
                    logs = fetch();
                  });
                }
              },
            ),
            FutureBuilder(
              future: logs,
              builder: (context, s) {
                if (s.hasError) return const Text('تعذر قراءة سجل السيارة');
                if (!s.hasData) return const LinearProgressIndicator();
                if (s.data!.isEmpty) return const Text('لا توجد حركات معتمدة');
                return Column(
                  children: [
                    for (final r in s.data!)
                      ListTile(
                        title: Text("${r['date']} • ${r['odometer']} كم"),
                        subtitle: Text(
                          (r['fuel_qty'] ?? 0) > 0
                              ? "${r['fuel_qty']} لتر • ${r['price']} ج.م للتر"
                              : "صيانة • ${r['name']}",
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
