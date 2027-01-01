import 'package:flutter/material.dart';

import '../services/cache_service.dart';
import '../services/erp_service.dart';
import '../utils/arabic_search.dart';
import '../utils/companies.dart';
import '../utils/erp_error_handling.dart';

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
      if (mounted) {
        setState(() {
          _detailFutures.clear();
          _rows = rows;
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

  @override
  Widget build(BuildContext context) {
    final rows = _rows
        .where(
          (row) => arabicMatches(
            '${row['item_name']} ${row['item_code']} ${row['warehouse']}',
            _query,
          ),
        )
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('رصيد المخزون')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'ابحث عن صنف أو مخزن',
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                ? Center(child: Text(_error!))
                : RefreshIndicator(
                    onRefresh: _load,
                    child: ListView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      itemCount: rows.isEmpty ? 1 : rows.length,
                      itemBuilder: (context, index) {
                        if (rows.isEmpty) {
                          return const Padding(
                            padding: EdgeInsets.all(32),
                            child: Center(
                              child: Text('لا يوجد رصيد مخزون في مخازنك'),
                            ),
                          );
                        }
                        final row = rows[index];
                        return ExpansionTile(
                          key: ValueKey(
                            '${row['item_code']}:${row['warehouse']}',
                          ),
                          title: Text(
                            row['item_name']?.toString() ??
                                row['item_code'].toString(),
                          ),
                          subtitle: Text(
                            '${row['warehouse']} • ${row['qty']} ${row['uom']}',
                          ),
                          children: [
                            (row['has_batch_no'] == true ||
                                    row['has_serial_no'] == true)
                                ? FutureBuilder<List<String>>(
                                    future: _detailFutures.putIfAbsent(
                                      '${row['item_code']}:${row['warehouse']}',
                                      () => _details(row),
                                    ),
                                    builder: (context, snapshot) {
                                      if (snapshot.hasError) {
                                        return const ListTile(
                                          title: Text(
                                            'تعذر تحميل تفاصيل الدفعات والأرقام التسلسلية',
                                          ),
                                        );
                                      }
                                      if (!snapshot.hasData) {
                                        return const ListTile(
                                          title: LinearProgressIndicator(),
                                        );
                                      }
                                      return Column(
                                        children: snapshot.data!
                                            .map(
                                              (text) => ListTile(
                                                dense: true,
                                                title: Text(text),
                                              ),
                                            )
                                            .toList(),
                                      );
                                    },
                                  )
                                : const SizedBox.shrink(),
                          ],
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
