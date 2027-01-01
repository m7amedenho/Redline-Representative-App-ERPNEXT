import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:printing/printing.dart';

import '../services/auth_service.dart';
import '../services/cache_service.dart';
import '../services/erp_service.dart';
import '../services/print_service.dart';
import '../theme/app_theme.dart';
import '../utils/activity_report.dart' show dayLabel;
import '../utils/erp_error_handling.dart';
import '../utils/stock_moves.dart';
import '../widgets/form_parts.dart';
import '../widgets/team_parts.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/item_picker.dart';
import '../widgets/search_picker.dart';
import 'document_detail_screen.dart';

class _MovementRow {
  const _MovementRow({
    required this.itemCode,
    required this.itemName,
    required this.warehouse,
    required this.warehouseLabel,
    required this.postingDate,
    required this.time,
    required this.uom,
    required this.qty,
    required this.qtyAfter,
    required this.voucherType,
    required this.voucherNo,
    required this.batchNos,
    required this.serialNos,
  });

  final String itemCode;
  final String itemName;
  final String warehouse;
  final String warehouseLabel;
  final String postingDate;
  final String time;
  final String uom;
  final double qty;
  final double qtyAfter;
  final String voucherType;
  final String voucherNo;
  final String batchNos;
  final String serialNos;
}

/// حركة المخزون — يعرض `Stock Ledger Entry` الحقيقية (نفس الدوكتايب اللي
/// فرابي بيسجل بيه كل حركة صنف/مخزن)، مقصور دايمًا على المخازن اللي
/// المندوب نفسه مسموح له بيها: `Sales Person.custom_car_warehouse`. "حركة المخزن" = كل الحركات في المخازن دي، و
/// "حركة صنف" = نفس الحركات لكن مفلترة على صنف واحد يتم اختياره.
///
/// `Stock User` role (المندوبين حاملينها فعليًا) عندها `read` على
/// `Stock Ledger Entry` — مفيش صلاحيات إضافية مطلوبة.
class StockMovementScreen extends StatefulWidget {
  const StockMovementScreen({super.key});

  @override
  State<StockMovementScreen> createState() => _StockMovementScreenState();
}

class _StockMovementScreenState extends State<StockMovementScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  bool _loadingWarehouses = true;
  String? _warehousesError;
  final Map<String, String> _allowedWarehouses = {}; // name -> label
  String? _selectedWarehouse; // null = كل المخازن المسموحة

  // "حركة المخزن" tab.
  bool _loadingWarehouseMovements = false;
  List<_MovementRow> _warehouseMovements = [];
  String? _warehouseMovementsError;
  bool _exportingPdf = false;

  // "حركة صنف" tab.
  PickedRecord? _selectedItem;
  bool _loadingItemMovements = false;
  List<_MovementRow> _itemMovements = [];
  String? _itemMovementsError;
  Map<String, dynamic>? _itemTotals;

  final Map<String, String> _itemNameCache = {};

  /// True: what came in only, false: what went out only.
  bool? _onlyIn;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _init();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    try {
      final roles = await AuthService.currentUserRoles();
      if (roles.contains('WF - Region Manager')) {
        await _initForRegionManager();
        return;
      }

      final salesPerson = await ErpService.resolveCurrentSalesPerson();
      if (salesPerson == null) {
        // `resolveCurrentSalesPerson` swallows its own failure reason (by
        // design — it's used elsewhere as a "never blocks" best-effort
        // resolver), so it alone can't tell us WHY it came back empty:
        // no `Sales Person.custom_user` match, or a connectivity failure
        // in the underlying `getList` call. Re-resolving just the user id
        // here (already cached from the earlier `me()` call, so this is
        // free) turns a dead-end "couldn't determine" into something
        // actually actionable — the exact value to go check in Desk.
        final userId = await AuthService.currentUserId();
        setState(() {
          _loadingWarehouses = false;
          _warehousesError = userId != null
              ? 'لا يوجد سجل "مندوب مبيعات" (Sales Person) مرتبط بحسابك '
                    '($userId) - افتح سجل مندوبك في Sales Person وتأكد من أن '
                    'حقل "مستخدم التطبيق المرتبط" (custom_user) يساوي '
                    'هذا البريد بالضبط (بدون مسافات زيادة أو اختلاف في '
                    'الأحرف الكبيرة/الصغيرة).'
              : 'تعذر تحديد هوية المستخدم الحالي - تحقق من الاتصال '
                    'بالإنترنت وحاول تسجيل الدخول من جديد.';
        });
        return;
      }

      final spDoc = (await ErpService.getDocSaved(
        'Sales Person',
        salesPerson,
      )).doc;
      final candidates = <String>{};
      // Not the transit warehouse: it is shared, and goods received leave it,
      // which reads as if the rep had lost them.
      final car = spDoc['custom_car_warehouse'] as String?;
      if (car != null && car.isNotEmpty) candidates.add(car);

      if (candidates.isEmpty) {
        setState(() {
          _loadingWarehouses = false;
          _warehousesError = 'لا يوجد مخزن مرتبط بحسابك';
        });
        return;
      }

      final rows = await ErpService.getListSaved(
        'Warehouse',
        filters: [
          ['name', 'in', candidates.toList()],
        ],
        fields: const ['name', 'warehouse_name'],
        limit: candidates.length,
      );
      if (!mounted) return;
      setState(() {
        for (final r in rows) {
          final name = r['name'] as String;
          _allowedWarehouses[name] = (r['warehouse_name'] as String?) ?? name;
        }
        _loadingWarehouses = false;
      });
      await _loadWarehouseMovements();
    } catch (e) {
      if (!mounted) return;
      final message = handleErpError(context, e);
      setState(() {
        _loadingWarehouses = false;
        _warehousesError = message ?? 'تعذر تحميل بيانات المخازن';
      });
    }
  }

  /// A region manager doesn't drive a personal car/transit warehouse
  /// route, so [ErpService.resolveCurrentSalesPerson]'s own
  /// `custom_car_warehouse`/`custom_transit_warehouse` are usually empty
  /// for them — the manager instead needs the UNION of every warehouse
  /// belonging to the reps under them. Reuses [ErpService.
  /// getExpandedUserTerritories] (already proven live in the team
  /// dashboard) to find every sub-territory in their region, reads each
  /// one's `custom_sales_person` to get the owning rep, then gathers those
  /// reps' warehouses. Falls back to including the manager's own Sales
  /// Person warehouses too (union, not replace) in case they carry stock
  /// personally as well.
  Future<void> _initForRegionManager() async {
    try {
      final territories = await ErpService.getExpandedUserTerritories();
      final repSalesPersons = <String>{};

      if (territories.isNotEmpty) {
        final territoryRows = await ErpService.getListSaved(
          'Territory',
          filters: [
            ['name', 'in', territories],
          ],
          fields: const ['custom_sales_person'],
          limit: territories.length,
        );
        for (final r in territoryRows) {
          final sp = r['custom_sales_person'] as String?;
          if (sp != null && sp.isNotEmpty) repSalesPersons.add(sp);
        }
      }

      final ownSalesPerson = await ErpService.resolveCurrentSalesPerson();
      if (ownSalesPerson != null) repSalesPersons.add(ownSalesPerson);

      if (repSalesPersons.isEmpty) {
        setState(() {
          _loadingWarehouses = false;
          _warehousesError = 'لا يوجد مناديب أو مخازن مرتبطة بمنطقتك';
        });
        return;
      }

      final spRows = await ErpService.getListSaved(
        'Sales Person',
        filters: [
          ['name', 'in', repSalesPersons.toList()],
        ],
        fields: const ['name', 'custom_car_warehouse'],
        limit: repSalesPersons.length,
      );

      final candidates = <String>{};
      for (final sp in spRows) {
        final car = sp['custom_car_warehouse'] as String?;
        if (car != null && car.isNotEmpty) candidates.add(car);
      }

      if (candidates.isEmpty) {
        setState(() {
          _loadingWarehouses = false;
          _warehousesError = 'لا يوجد مخازن مرتبطة بمناديب منطقتك';
        });
        return;
      }

      final rows = await ErpService.getListSaved(
        'Warehouse',
        filters: [
          ['name', 'in', candidates.toList()],
        ],
        fields: const ['name', 'warehouse_name'],
        limit: candidates.length,
      );
      if (!mounted) return;
      setState(() {
        for (final r in rows) {
          final name = r['name'] as String;
          _allowedWarehouses[name] = (r['warehouse_name'] as String?) ?? name;
        }
        _loadingWarehouses = false;
      });
      await _loadWarehouseMovements();
    } catch (e) {
      if (!mounted) return;
      final message = handleErpError(context, e);
      setState(() {
        _loadingWarehouses = false;
        _warehousesError = message ?? 'تعذر تحميل بيانات مخازن منطقتك';
      });
    }
  }

  List<String> get _activeWarehouseFilter {
    final selected = _selectedWarehouse;
    if (selected != null) return [selected];
    return _allowedWarehouses.keys.toList();
  }

  Future<void> _resolveItemNames(Iterable<String> itemCodes) async {
    final missing = itemCodes
        .where((c) => !_itemNameCache.containsKey(c))
        .toSet();
    if (missing.isEmpty) return;
    try {
      final rows = await ErpService.getListSaved(
        'Item',
        filters: [
          ['name', 'in', missing.toList()],
        ],
        fields: const ['name', 'item_name'],
        limit: missing.length,
      );
      for (final r in rows) {
        final name = r['name'] as String;
        _itemNameCache[name] = (r['item_name'] as String?) ?? name;
      }
    } catch (_) {
      // Best-effort — falls back to showing the raw item code.
    }
  }

  /// 9:05:12.3 → 09:05
  static String _time(String value) {
    final parts = value.split(':');
    return parts.length < 2 ? '' : '${parts[0].padLeft(2, '0')}:${parts[1]}';
  }

  List<_MovementRow> _mapRows(List<Map<String, dynamic>> raw) {
    return raw.map((r) {
      final itemCode = (r['item_code'] as String?) ?? '';
      final warehouse = (r['warehouse'] as String?) ?? '';
      return _MovementRow(
        itemCode: itemCode,
        itemName: _itemNameCache[itemCode] ?? itemCode,
        warehouse: warehouse,
        warehouseLabel: _allowedWarehouses[warehouse] ?? warehouse,
        postingDate: (r['posting_date'] as String?) ?? '',
        time: _time('${r['posting_time'] ?? ''}'),
        uom: '${r['stock_uom'] ?? ''}',
        qty: (r['actual_qty'] as num?)?.toDouble() ?? 0,
        qtyAfter: (r['qty_after_transaction'] as num?)?.toDouble() ?? 0,
        voucherType: (r['voucher_type'] as String?) ?? '',
        voucherNo: (r['voucher_no'] as String?) ?? '',
        batchNos: (r['_resolved_batch_nos'] ?? r['batch_no'] ?? '').toString(),
        serialNos: (r['_resolved_serial_nos'] ?? r['serial_no'] ?? '')
            .toString(),
      );
    }).toList();
  }

  Future<void> _resolveSerialBatchBundles(
    List<Map<String, dynamic>> rows,
  ) async {
    final bundleNames = rows
        .map((row) => row['serial_and_batch_bundle']?.toString())
        .whereType<String>()
        .where((name) => name.isNotEmpty)
        .toSet();
    if (bundleNames.isEmpty) return;
    try {
      final entries = await ErpService.getListSaved(
        'Serial and Batch Entry',
        filters: [
          ['parent', 'in', bundleNames.toList()],
        ],
        fields: const ['parent', 'batch_no', 'serial_no'],
        limit: 2000,
      );
      for (final row in rows) {
        final bundle = row['serial_and_batch_bundle']?.toString();
        if (bundle == null) continue;
        final matching = entries.where((entry) => entry['parent'] == bundle);
        row['_resolved_batch_nos'] = matching
            .map((entry) => entry['batch_no']?.toString())
            .whereType<String>()
            .where((value) => value.isNotEmpty)
            .toSet()
            .join('، ');
        row['_resolved_serial_nos'] = matching
            .map((entry) => entry['serial_no']?.toString())
            .whereType<String>()
            .where((value) => value.isNotEmpty)
            .toSet()
            .join('، ');
      }
    } catch (_) {
      // Older sites may expose only the legacy fields already on SLE.
    }
  }

  Future<void> _loadWarehouseMovements() async {
    if (_allowedWarehouses.isEmpty) return;
    setState(() {
      _loadingWarehouseMovements = true;
      _warehouseMovementsError = null;
    });
    try {
      final rows = await ErpService.getListSaved(
        'Stock Ledger Entry',
        filters: [
          ['warehouse', 'in', _activeWarehouseFilter],
          ['is_cancelled', '=', 0],
        ],
        fields: const [
          'item_code',
          'warehouse',
          'posting_date',
          'posting_time',
          'stock_uom',
          'actual_qty',
          'qty_after_transaction',
          'voucher_type',
          'voucher_no',
          'batch_no',
          'serial_no',
          'serial_and_batch_bundle',
        ],
        orderBy: 'posting_datetime desc, creation desc',
        limit: 1000,
      );
      await _resolveItemNames(
        rows.map((r) => (r['item_code'] as String?) ?? ''),
      );
      await _resolveSerialBatchBundles(rows);
      if (!mounted) return;
      setState(() {
        _warehouseMovements = _mapRows(rows);
        _loadingWarehouseMovements = false;
      });
    } catch (e) {
      if (!mounted) return;
      final message = handleErpError(context, e);
      setState(() {
        _loadingWarehouseMovements = false;
        _warehouseMovementsError = message ?? 'تعذر تحميل حركة المخزن';
      });
    }
  }

  Future<void> _pickItem() async {
    final picked = await showItemPicker(
      context,
      title: 'اختيار الصنف',
      single: true,
    );
    if (picked.isEmpty || !mounted) return;
    final result = PickedRecord(
      name: picked.single.code,
      label: picked.single.name,
    );
    setState(() => _selectedItem = result);
    await _loadItemMovements();
  }

  Future<void> _loadItemMovements() async {
    final item = _selectedItem;
    if (item == null || _allowedWarehouses.isEmpty) return;
    setState(() {
      _loadingItemMovements = true;
      _itemMovementsError = null;
      _itemTotals = null;
    });
    try {
      final rows = await ErpService.getListSaved(
        'Stock Ledger Entry',
        filters: [
          ['item_code', '=', item.name],
          ['warehouse', 'in', _activeWarehouseFilter],
          ['is_cancelled', '=', 0],
        ],
        fields: const [
          'item_code',
          'warehouse',
          'posting_date',
          'posting_time',
          'stock_uom',
          'actual_qty',
          'qty_after_transaction',
          'voucher_type',
          'voucher_no',
          'batch_no',
          'serial_no',
          'serial_and_batch_bundle',
        ],
        orderBy: 'posting_datetime desc, creation desc',
        limit: 1000,
      );
      _itemNameCache[item.name] = item.label;
      final totals = (await CacheService.getListCached(
        cacheDoctype: 'Stock_totals',
        cacheKey: '${item.name}|${_activeWarehouseFilter.join('|')}',
        fetch: () async => [
          await ErpService.callMethod(
            '/api/method/red_app.mobile_team.stock_totals',
            params: {
              'item_code': item.name,
              'warehouses': jsonEncode(_activeWarehouseFilter),
            },
          ),
        ],
      )).rows.firstOrNull;
      await _resolveSerialBatchBundles(rows);
      if (!mounted) return;
      setState(() {
        _itemMovements = _mapRows(rows);
        _itemTotals = totals;
        _loadingItemMovements = false;
      });
    } catch (e) {
      if (!mounted) return;
      final message = handleErpError(context, e);
      setState(() {
        _loadingItemMovements = false;
        _itemMovementsError = message ?? 'تعذر تحميل حركة الصنف';
      });
    }
  }

  Future<void> _openWarehouseFilter() async {
    if (_allowedWarehouses.length <= 1) return;
    final selected = await showModalBottomSheet<String?>(
      context: context,
      backgroundColor: AppColors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.card),
        ),
      ),
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'اختر المخزن',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                ),
              ),
              ListTile(
                title: const Text('كل المخازن المتاحة لك'),
                trailing: _selectedWarehouse == null
                    ? Icon(Icons.check_rounded, color: AppColors.accent)
                    : null,
                onTap: () => Navigator.of(context).pop<String?>(null),
              ),
              ..._allowedWarehouses.entries.map(
                (e) => ListTile(
                  title: Text(e.value),
                  trailing: _selectedWarehouse == e.key
                      ? Icon(Icons.check_rounded, color: AppColors.accent)
                      : null,
                  onTap: () => Navigator.of(context).pop<String?>(e.key),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );

    setState(() => _selectedWarehouse = selected);
    await Future.wait([_loadWarehouseMovements(), _loadItemMovements()]);
  }

  /// The same rows as the server's own stock report: these warehouses, over
  /// the days on screen. Null when that cannot be told, so it is drawn here.
  Future<Map<String, dynamic>?> _serverReportFilters() async {
    final selected = _selectedWarehouse;
    final warehouses = selected == null
        ? _allowedWarehouses.keys.toList()
        : [selected];
    final days = _warehouseMovements.map((r) => r.postingDate).toList()..sort();
    if (warehouses.isEmpty || days.isEmpty || days.first.isEmpty) return null;
    try {
      final rows = await ErpService.getListSaved(
        'Warehouse',
        filters: [
          ['name', 'in', warehouses],
        ],
        fields: const ['name', 'company'],
      );
      final companies = rows.map((r) => r['company']).toSet();
      if (companies.length != 1 || companies.first == null) return null;
      return {
        'company': companies.first,
        'warehouse': warehouses,
        'from_date': days.first,
        'to_date': days.last,
      };
    } catch (_) {
      return null;
    }
  }

  Future<void> _exportWarehouseStatement() async {
    if (_exportingPdf || _warehouseMovements.isEmpty) return;
    setState(() => _exportingPdf = true);
    try {
      final selected = _selectedWarehouse;
      final label = selected == null
          ? 'كل المخازن المتاحة'
          : (_allowedWarehouses[selected] ?? selected);
      final bytes = await PrintService.stockMovement(
        serverFilters: await _serverReportFilters(),
        warehouseLabel: label,
        rows: _warehouseMovements
            .map(
              (row) => {
                'date': row.postingDate,
                'item': row.itemName,
                'warehouse': row.warehouseLabel,
                'voucherType': row.voucherType,
                'voucherNo': row.voucherNo,
                'qty': row.qty,
                'balance': row.qtyAfter,
                'batch': row.batchNos,
                'serial': row.serialNos,
              },
            )
            .toList(),
      );
      if (!mounted) return;
      await Printing.sharePdf(bytes: bytes, filename: 'كشف حركة المخزن.pdf');
    } catch (error) {
      if (!mounted) return;
      final message = handleErpError(context, error);
      if (message == null) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _exportingPdf = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.lightGray,
      appBar: AppBar(
        title: const Text('حركة المخزون'),
        bottom: AppTabs(
          controller: _tabController,
          tabs: const [
            Tab(text: 'حركة المخزن'),
            Tab(text: 'حركة صنف'),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'تصدير كشف المخزن PDF',
            onPressed: _warehouseMovements.isEmpty || _exportingPdf
                ? null
                : _exportWarehouseStatement,
            icon: _exportingPdf
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.picture_as_pdf_rounded),
          ),
          if (_allowedWarehouses.length > 1)
            IconButton(
              icon: const Icon(Icons.tune_rounded),
              onPressed: _openWarehouseFilter,
            ),
        ],
      ),
      body: SafeArea(
        child: _loadingWarehouses
            ? const LoadingIndicator()
            : _warehousesError != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    _warehousesError!,
                    style: const TextStyle(color: AppColors.danger),
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            : TabBarView(
                controller: _tabController,
                children: [_buildWarehouseTab(), _buildItemTab()],
              ),
      ),
    );
  }

  Widget _message(String text, {bool error = false}) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
        text,
        style: TextStyle(
          color: error ? AppColors.danger : AppColors.midGray,
          fontSize: 14,
        ),
        textAlign: TextAlign.center,
      ),
    ),
  );

  Widget _buildWarehouseTab() {
    if (_loadingWarehouseMovements) return const LoadingIndicator();
    if (_warehouseMovementsError case final error?) {
      return _message(error, error: true);
    }
    if (_warehouseMovements.isEmpty) {
      return _message('لا توجد حركات في مخزنك حتى الآن');
    }
    return RefreshIndicator(
      color: AppColors.accent,
      onRefresh: _loadWarehouseMovements,
      child: _buildMovementList(_warehouseMovements),
    );
  }

  Widget _buildItemTab() => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: PickerField(
          icon: Icons.search_rounded,
          hint: 'اختر صنفًا لعرض حركته',
          value: _selectedItem?.label,
          onTap: _pickItem,
        ),
      ),
      Expanded(child: _buildItemTabBody()),
    ],
  );

  Widget _buildItemTabBody() {
    if (_selectedItem == null) {
      return _message('اختر صنفًا ليظهر ما دخل إليك منه وما خرج');
    }
    if (_loadingItemMovements) return const LoadingIndicator();
    if (_itemMovementsError case final error?) {
      return _message(error, error: true);
    }
    if (_itemMovements.isEmpty) {
      return _message('لا توجد حركات لهذا الصنف');
    }
    return RefreshIndicator(
      color: AppColors.accent,
      onRefresh: _loadItemMovements,
      child: _buildMovementList(_itemMovements, item: true),
    );
  }

  /// Newest first, a title for each day.
  Widget _buildMovementList(List<_MovementRow> all, {bool item = false}) {
    final shown = [
      for (final row in all)
        if (_onlyIn == null || (row.qty >= 0) == _onlyIn) row,
    ];
    final children = <Object>[];
    String? day;
    for (final row in shown) {
      if (row.postingDate != day) {
        day = row.postingDate;
        children.add(_day(row.postingDate));
      }
      children.add(row);
    }
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      itemCount: children.length + 1,
      itemBuilder: (context, i) {
        if (i == 0) return _head(all, item: item, empty: shown.isEmpty);
        final child = children[i - 1];
        if (child is _MovementRow) return _movement(child, item: item);
        return Padding(
          padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
          child: Text(
            '$child',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
          ),
        );
      },
    );
  }

  static String _day(String date) {
    final today = DateUtils.dateOnly(DateTime.now());
    final day = DateTime.tryParse(date);
    if (day == null) return 'بدون تاريخ';
    return switch (today.difference(day).inDays) {
      0 => 'اليوم',
      1 => 'أمس',
      _ => dayLabel(date),
    };
  }

  /// What came in and what went out, and the choice between them.
  Widget _head(
    List<_MovementRow> all, {
    required bool item,
    required bool empty,
  }) {
    final totals = item ? _itemTotals : null;
    final uom = '${totals?['uom'] ?? ''}';
    String value(String key, bool incoming) => totals == null
        ? '${all.where((r) => (r.qty >= 0) == incoming).length} حركة'
        : '${stockQty((totals[key] as num?) ?? 0)} $uom'.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TileGrid([
          StatTile(
            icon: Icons.south_west_rounded,
            label: 'الوارد إليك',
            value: value('incoming', true),
          ),
          StatTile(
            icon: Icons.north_east_rounded,
            label: 'المنصرف منك',
            value: value('outgoing', false),
          ),
          if (totals != null)
            StatTile(
              icon: Icons.inventory_2_outlined,
              label: 'المتبقي عندك',
              value: '${stockQty((totals['net'] as num?) ?? 0)} $uom'.trim(),
            ),
        ]),
        PillBar<bool?>(
          options: const [(null, 'الكل'), (true, 'الوارد'), (false, 'المنصرف')],
          selected: _onlyIn,
          onSelected: (value) => setState(() => _onlyIn = value),
        ),
        if (empty)
          Padding(
            padding: const EdgeInsets.all(28),
            child: Text(
              _onlyIn == true ? 'لا يوجد وارد' : 'لا يوجد منصرف',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.midGray),
            ),
          ),
      ],
    );
  }

  Widget _movement(_MovementRow row, {required bool item}) {
    final incoming = row.qty >= 0;
    final color = incoming ? AppColors.success : AppColors.danger;
    final label = stockMoveLabel(row.voucherType, row.qty);
    final many = _allowedWarehouses.length > 1;
    final details = [
      if (row.time.isNotEmpty) ('الوقت', row.time),
      ('المخزن', row.warehouseLabel),
      if (row.batchNos.isNotEmpty) ('التشغيلة', row.batchNos),
      if (row.serialNos.isNotEmpty) ('الرقم التسلسلي', row.serialNos),
      ('رقم المستند', row.voucherNo),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
        clipBehavior: Clip.antiAlias,
        child: ExpansionTile(
          key: ValueKey('${row.voucherNo}|${row.itemCode}|${row.qtyAfter}'),
          shape: const Border(),
          collapsedShape: const Border(),
          tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          leading: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              incoming ? Icons.south_west_rounded : Icons.north_east_rounded,
              color: color,
              size: 20,
            ),
          ),
          title: Text(
            item ? label : row.itemName,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          ),
          subtitle: Text(
            [
              if (!item) label,
              if (item && row.time.isNotEmpty) row.time,
              if (many) row.warehouseLabel,
            ].join(' · '),
            style: const TextStyle(color: AppColors.midGray, fontSize: 12.5),
          ),
          trailing: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${incoming ? 'دخل' : 'خرج'} ${stockQty(row.qty.abs())} ${row.uom}'
                    .trim(),
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                  color: color,
                ),
              ),
              Text(
                'الرصيد بعدها ${stockQty(row.qtyAfter)}',
                style: const TextStyle(color: AppColors.midGray, fontSize: 12),
              ),
            ],
          ),
          children: [
            const Divider(height: 12),
            for (final (name, value) in details)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '$name: ',
                        style: const TextStyle(color: AppColors.midGray),
                      ),
                      TextSpan(
                        text: value,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            if (row.voucherType.isNotEmpty && row.voucherNo.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: OutlinedButton.icon(
                  onPressed: () => context.push(
                    documentDetailRoute(row.voucherType, row.voucherNo),
                  ),
                  icon: const Icon(Icons.description_outlined, size: 18),
                  label: const Text('فتح المستند'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
