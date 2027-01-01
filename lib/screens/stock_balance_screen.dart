import 'package:flutter/material.dart';

import '../services/cache_service.dart';
import '../services/erp_service.dart';
import '../theme/app_theme.dart';
import '../utils/arabic_search.dart';
import '../utils/companies.dart';
import '../utils/erp_error_handling.dart';
import '../utils/stock_moves.dart';
import '../widgets/team_parts.dart';
import '../widgets/fold.dart';

class StockBalanceScreen extends StatefulWidget {
  const StockBalanceScreen({super.key});

  @override
  State<StockBalanceScreen> createState() => _StockBalanceScreenState();
}

class _StockBalanceScreenState extends State<StockBalanceScreen> {
  List<Map<String, dynamic>> _rows = [];
  bool _loading = true;
  String? _error;
  String _query = '';
  final Map<String, Future<List<String>>> _detailFutures = {};

  /// The one warehouse looked at; null for all.
  String? _store;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = (await CacheService.getListCached(
        cacheDoctype: 'Stock_balance',
        cacheKey: Companies.key('mine'),
        fetch: () async => [
          for (final row in (await ErpService.callMethodList(
            '/api/method/red_app.mobile_team.stock_balance',
          )).whereType<Map>())
            Map<String, dynamic>.from(row),
        ],
      )).rows;
      // Shared by several reps and only passed through, so not in hand.
      final transit = await transitWarehouses();
      if (mounted) {
        setState(() {
          _detailFutures.clear();
          _rows = [
            for (final row in rows)
              if (!transit.contains(row['warehouse'])) row,
          ];
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = errorText(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<List<String>> _details(Map<String, dynamic> row) async {
    final item = row['item_code'].toString();
    final warehouse = row['warehouse'].toString();
    final details = <String>[];
    if (row['has_batch_no'] == true) {
      final batches = await ErpService.getAvailableBatches(
        itemCode: item,
        warehouse: warehouse,
      );
      final active = batches
          .where((batch) => ((batch['qty'] as num?) ?? 0) > 0)
          .toList();
      for (final batch in active) {
        final name = batch['batch_no'].toString();
        final date = batch['expiry_date']?.toString();
        details.add(
          'التشغيلة $name: ${batch['qty']} ${row['uom']}'
          '${date == null || date.isEmpty ? '' : ' • الصلاحية: $date'}',
        );
      }
    }
    if (row['has_serial_no'] == true) {
      final serials = await ErpService.getAvailableSerialNumbers(
        itemCode: item,
        warehouse: warehouse,
      );
      for (final serial in serials) {
        details.add('الرقم التسلسلي: ${serial['serial_no'] ?? serial['name']}');
      }
    }
    return details;
  }

  /// What is in hand, by item. Goods still on their way are not.
  List<Map<String, dynamic>> get _shown => [
    for (final row in _rows)
      if (arabicMatches(
        '${row['item_name']} ${row['item_code']} ${row['warehouse']}',
        _query,
      ))
        row,
  ];

  @override
  Widget build(BuildContext context) {
    final rows = _shown;
    final stores = <String, int>{};
    for (final row in rows) {
      stores.update('${row['warehouse']}', (n) => n + 1, ifAbsent: () => 1);
    }
    final many = _rows.map((row) => row['warehouse']).toSet().length > 1;
    final store = stores.containsKey(_store) ? _store : null;
    // By warehouse when there are several, each under its name.
    final lines = <Object>[
      if (!many)
        ...rows
      else
        for (final MapEntry(:key, :value) in stores.entries)
          if (store == null || store == key) ...[
            (key, value),
            ...rows.where((row) => '${row['warehouse']}' == key),
          ],
    ];
    return Scaffold(
      backgroundColor: AppColors.lightGray,
      appBar: AppBar(title: const Text('رصيد المخزون')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search_rounded),
                hintText: 'ابحث عن صنف',
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
          ),
          if (many && !_loading && _error == null && stores.length > 1)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: PillBar<String?>(
                  options: [
                    (null, 'كل المخازن'),
                    for (final name in stores.keys)
                      (name, storeName(name, short: true)),
                  ],
                  selected: store,
                  onSelected: (name) => setState(() => _store = name),
                ),
              ),
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_error!, textAlign: TextAlign.center),
                    ),
                  )
                : RefreshIndicator(
                    color: AppColors.accent,
                    onRefresh: _load,
                    child: ListView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                      itemCount: lines.length + 1,
                      itemBuilder: (context, index) => index == 0
                          ? Padding(
                              padding: EdgeInsets.fromLTRB(
                                4,
                                rows.isEmpty ? 32 : 0,
                                4,
                                10,
                              ),
                              child: Text(
                                rows.isEmpty
                                    ? _query.trim().isEmpty
                                          ? 'لا يوجد رصيد في مخزنك حاليًا'
                                          : 'لا يوجد صنف بهذا الاسم في مخزنك'
                                    : many
                                    ? 'عدد المخازن: ${stores.length}'
                                    : 'عدد الأصناف: ${rows.length}',
                                textAlign: rows.isEmpty
                                    ? TextAlign.center
                                    : TextAlign.start,
                                style: const TextStyle(
                                  color: AppColors.midGray,
                                  fontSize: 13,
                                ),
                              ),
                            )
                          : switch (lines[index - 1]) {
                              (final String name, final int count) => _header(
                                name,
                                count,
                              ),
                              final row => _item(row as Map<String, dynamic>),
                            },
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _grows(Widget child) => AnimatedSize(
    duration: foldStyle.duration!,
    curve: foldStyle.curve!,
    alignment: Alignment.topCenter,
    child: child,
  );

  Widget _header(String name, int count) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
    child: Row(
      children: [
        Icon(Icons.warehouse_rounded, size: 20, color: AppColors.accentInk),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            storeName(name),
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          ),
        ),
        Text(
          'الأصناف: $count',
          style: const TextStyle(color: AppColors.midGray, fontSize: 12.5),
        ),
      ],
    ),
  );

  Widget _item(Map<String, dynamic> row) {
    final id = '${row['item_code']}:${row['warehouse']}';
    final detailed =
        row['has_batch_no'] == true || row['has_serial_no'] == true;
    final subtitle = detailed ? 'اضغط لعرض التشغيلات' : '';
    final name = Text(
      '${row['item_name'] ?? row['item_code']}',
      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
    );
    final note = subtitle.isEmpty
        ? null
        : Text(
            subtitle,
            style: const TextStyle(color: AppColors.midGray, fontSize: 12.5),
          );
    // Never higher than the line, however large the writing.
    final quantity = FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            stockQty((row['qty'] as num?) ?? 0),
            style: TextStyle(
              color: AppColors.accentInk,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
          Text(
            '${row['uom'] ?? ''}',
            style: const TextStyle(color: AppColors.midGray, fontSize: 12),
          ),
        ],
      ),
    );
    const padding = EdgeInsets.symmetric(horizontal: 14, vertical: 6);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
        clipBehavior: Clip.antiAlias,
        child: !detailed
            ? ListTile(
                contentPadding: padding,
                title: name,
                subtitle: note,
                trailing: quantity,
              )
            : ExpansionTile(
                key: ValueKey(id),
                shape: const Border(),
                collapsedShape: const Border(),
                tilePadding: padding,
                title: name,
                subtitle: note,
                trailing: quantity,
                children: [
                  _grows(
                    FutureBuilder<List<String>>(
                      future: _detailFutures.putIfAbsent(
                        id,
                        () => _details(row),
                      ),
                      builder: (context, snapshot) => snapshot.hasError
                          ? const ListTile(
                              title: Text('تعذر تحميل تفاصيل التشغيلات'),
                            )
                          : !snapshot.hasData
                          ? const ListTile(title: LinearProgressIndicator())
                          : Column(
                              children: [
                                for (final text in snapshot.data!)
                                  ListTile(dense: true, title: Text(text)),
                              ],
                            ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
