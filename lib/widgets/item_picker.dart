import 'dart:async';

import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import '../services/cache_service.dart';
import '../services/erp_service.dart';
import '../theme/app_theme.dart';
import '../utils/arabic_search.dart';
import '../utils/erp_error_handling.dart';
import '../utils/money.dart';
import 'editable_quantity.dart';
import 'loading_indicator.dart';

/// An item taken from the list, and how much of it.
class PickedItem {
  const PickedItem(this.code, this.name, this.quantity);

  final String code;
  final String name;
  final double quantity;
}

/// What is in the user's own car now: the quantity of each item. Kept on the
/// phone for when there is no connection.
Future<Map<String, double>> carStock() async {
  final cars = await ErpService.getCurrentRepSellingWarehouses();
  if (cars.isEmpty) throw StateError('no car');
  final rows = await CacheService.getListCached(
    cacheDoctype: 'StockBalance',
    cacheKey: '${await AuthService.currentUserId()}',
    fetch: () async => [
      for (final row in await ErpService.callMethodList(
        '/api/method/red_app.mobile_team.stock_balance',
      ))
        Map<String, dynamic>.from(row as Map),
    ],
  );
  final stock = <String, double>{};
  for (final row in rows.rows) {
    if (!cars.contains(row['warehouse'])) continue;
    final code = '${row['item_code']}';
    stock[code] = (stock[code] ?? 0) + (row['qty'] as num).toDouble();
  }
  return stock;
}

/// The price of each item in [priceList].
Future<Map<String, num>> pricesIn(String priceList) async {
  final rows = await CacheService.getSearchListCached(
    cacheDoctype: 'Item Price_master',
    searchFilter: (row) => row['price_list'] == priceList,
    fetch: () => ErpService.getList(
      'Item Price',
      filters: [
        ['price_list', '=', priceList],
      ],
      fields: const ['item_code', 'price_list', 'price_list_rate'],
      orderBy: 'modified desc',
      limit: 0,
    ),
  );
  final prices = <String, num>{};
  for (final row in rows) {
    final rate = row['price_list_rate'];
    if (rate is num) prices.putIfAbsent('${row['item_code']}', () => rate);
  }
  return prices;
}

/// «قطاع المبيدات - حشري» is known to its readers as «حشري».
String shortGroup(String group) => group.split(' - ').last.trim();

/// The items as a shelf: their price, what is left of them, and a button to
/// take as many as needed of each before going back. With [single], a tap on
/// an item takes that one.
Future<List<PickedItem>> showItemPicker(
  BuildContext context, {
  String title = 'اختيار الأصناف',
  Future<Map<String, num>> Function()? prices,
  Future<Map<String, double>> Function()? stock,
  Map<String, double> taken = const {},
  bool single = false,
  bool shortage = true,
}) async =>
    await Navigator.of(context).push<List<PickedItem>>(
      MaterialPageRoute(
        builder: (_) => _ItemPicker(
          title: title,
          prices: prices,
          stock: stock,
          taken: taken,
          single: single,
          shortage: shortage,
        ),
      ),
    ) ??
    const [];

class _ItemPicker extends StatefulWidget {
  const _ItemPicker({
    required this.title,
    required this.prices,
    required this.stock,
    required this.taken,
    required this.single,
    required this.shortage,
  });

  final String title;
  final Future<Map<String, num>> Function()? prices;
  final Future<Map<String, double>> Function()? stock;

  /// What is in the document already.
  final Map<String, double> taken;
  final bool single;

  /// Whether to warn when more is taken than the car holds.
  final bool shortage;

  @override
  State<_ItemPicker> createState() => _ItemPickerState();
}

class _ItemPickerState extends State<_ItemPicker> {
  final _search = TextEditingController();
  List<Map<String, dynamic>>? _items;
  String? _error;

  /// Null until known; the list does not wait for either.
  Map<String, num>? _prices;
  Map<String, double>? _stock;
  String? _group;
  bool _inCar = false;
  final _chosen = <String, double>{};

  @override
  void initState() {
    super.initState();
    _load();
    unawaited(_loadPrices());
    unawaited(_loadStock());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final items = await CacheService.getSearchListCached(
        cacheDoctype: 'Item_master',
        fetch: () => ErpService.getList(
          'Item',
          fields: const ['name', 'item_name', 'item_group', 'stock_uom'],
          limit: 0,
        ),
      );
      if (!mounted) return;
      setState(() {
        _items = items;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      final message = handleErpError(context, e);
      if (message != null) setState(() => _error = message);
    }
  }

  Future<void> _loadPrices() async {
    try {
      final prices = await widget.prices?.call();
      if (mounted && prices != null) setState(() => _prices = prices);
    } catch (_) {
      // The form looks the price up again and says why there is none.
    }
  }

  Future<void> _loadStock() async {
    try {
      final stock = await widget.stock?.call();
      if (mounted && stock != null) setState(() => _stock = stock);
    } catch (_) {
      // Not known: nothing is said about it.
    }
  }

  String _name(Map<String, dynamic> item) =>
      (item['item_name'] as String?) ?? item['name'] as String;

  void _set(String code, double quantity) => setState(() {
    if (quantity <= 0) {
      _chosen.remove(code);
    } else {
      _chosen[code] = quantity;
    }
  });

  void _done() {
    final names = {
      for (final item in _items!) item['name'] as String: _name(item),
    };
    Navigator.of(context).pop([
      for (final MapEntry(:key, :value) in _chosen.entries)
        PickedItem(key, names[key] ?? key, value),
    ]);
  }

  Future<bool> _leave() async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('لم تُضَف الأصناف المختارة'),
          content: const Text('هل ترغب في الرجوع دون إضافتها؟'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('الرجوع دون إضافة'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('متابعة الاختيار'),
            ),
          ],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _chosen.isEmpty,
    onPopInvokedWithResult: (popped, _) async {
      if (popped) return;
      final navigator = Navigator.of(context);
      if (await _leave() && mounted) navigator.pop();
    },
    child: Scaffold(
      backgroundColor: AppColors.lightGray,
      appBar: AppBar(title: Text(widget.title)),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'ابحث باسم الصنف',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'مسح البحث',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => setState(_search.clear),
                        ),
                ),
              ),
            ),
            ..._body(),
            if (_chosen.isNotEmpty) _basket(),
          ],
        ),
      ),
    ),
  );

  List<Widget> _body() {
    final items = _items;
    if (items == null) {
      return [
        Expanded(
          child: _error == null
              ? const LoadingIndicator()
              : _message(_error!, color: AppColors.danger, retry: _load),
        ),
      ];
    }
    final groups = <String>{
      for (final item in items)
        if ('${item['item_group'] ?? ''}'.isNotEmpty) '${item['item_group']}',
    }.toList();
    final stock = _stock;
    final shown = arabicSearch(
      items.where(
        (item) =>
            (_group == null || item['item_group'] == _group) &&
            (!_inCar || (stock?[item['name']] ?? 0) > 0),
      ),
      _search.text,
      _name,
    );
    return [
      if (groups.length > 1 || stock != null)
        SizedBox(
          height: 46,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              if (stock != null)
                _filter(
                  'المتوفر في السيارة',
                  _inCar,
                  () => _inCar = !_inCar,
                  icon: Icons.local_shipping_outlined,
                ),
              _filter('جميع الأقسام', _group == null, () => _group = null),
              for (final group in groups)
                _filter(
                  shortGroup(group),
                  _group == group,
                  () => _group = group,
                ),
            ],
          ),
        ),
      const SizedBox(height: 6),
      Expanded(
        child: shown.isEmpty
            ? _message('لا توجد أصناف مطابقة')
            : ListView.separated(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                itemCount: shown.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (_, i) => _item(shown[i]),
              ),
      ),
    ];
  }

  Widget _message(String text, {Color? color, VoidCallback? retry}) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: color ?? AppColors.midGray),
          ),
          if (retry != null)
            TextButton(
              onPressed: () {
                setState(() => _error = null);
                retry();
              },
              child: const Text('إعادة المحاولة'),
            ),
        ],
      ),
    ),
  );

  Widget _filter(
    String label,
    bool selected,
    VoidCallback change, {
    IconData? icon,
  }) => Padding(
    padding: const EdgeInsetsDirectional.only(end: 8),
    child: ChoiceChip(
      avatar: icon == null
          ? null
          : Icon(
              icon,
              size: 18,
              color: selected
                  ? AppColors.on(AppColors.accent)
                  : AppColors.midGray,
            ),
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      onSelected: (_) => setState(change),
      backgroundColor: AppColors.white,
      selectedColor: AppColors.accent,
      side: BorderSide(color: selected ? AppColors.accent : AppColors.line),
      shape: const StadiumBorder(),
      labelStyle: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: selected ? AppColors.on(AppColors.accent) : AppColors.black,
      ),
    ),
  );

  Widget _item(Map<String, dynamic> item) {
    final code = item['name'] as String;
    final quantity = _chosen[code];
    final price = _prices?[code];
    final unit = '${item['stock_uom'] ?? ''}'.trim();
    final left = _stock == null ? null : _stock![code] ?? 0.0;
    final taken = widget.taken[code];
    final over =
        widget.shortage &&
        left != null &&
        (quantity ?? 0) + (taken ?? 0) > left;
    return Material(
      color: AppColors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.field),
        side: BorderSide(
          color: quantity == null ? AppColors.line : AppColors.accentInk,
          width: quantity == null ? 1 : 1.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.single
            ? () =>
                  Navigator.of(context).pop([PickedItem(code, _name(item), 1)])
            : quantity == null
            ? () => _set(code, 1)
            : null,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 10, 12),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  groupIcon('${item['item_group'] ?? ''}'),
                  color: AppColors.accentInk,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _name(item),
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (price != null)
                      Text(
                        '${formatMoney(price)} ج.م${unit.isEmpty ? '' : ' / $unit'}',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.accentInk,
                        ),
                      )
                    else if (_prices != null)
                      const Text(
                        'السعر غير مسجل',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: AppColors.warning,
                        ),
                      ),
                    if (left != null)
                      Text(
                        left > 0
                            ? 'المتوفر في السيارة: ${formatQuantity(left)}'
                                  '${unit.isEmpty ? '' : ' $unit'}'
                            : 'غير متوفر في السيارة',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: over ? AppColors.warning : AppColors.midGray,
                          fontWeight: over ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                    if (taken != null)
                      Text(
                        'مضاف من قبل: ${formatQuantity(taken)}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.midGray,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              if (widget.single)
                const Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.midGray,
                )
              else if (quantity == null)
                _button(
                  Icons.add_rounded,
                  'إضافة ${_name(item)}',
                  () => _set(code, 1),
                )
              else ...[
                _button(
                  quantity > 1
                      ? Icons.remove_rounded
                      : Icons.delete_outline_rounded,
                  quantity > 1 ? 'إنقاص الكمية' : 'إلغاء الاختيار',
                  () => _set(code, quantity - 1),
                ),
                EditableQuantity(
                  value: quantity,
                  onChanged: (value) => _set(code, value),
                ),
                _button(
                  Icons.add_rounded,
                  'زيادة الكمية',
                  () => _set(code, quantity + 1),
                  filled: true,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _button(
    IconData icon,
    String label,
    VoidCallback onPressed, {
    bool filled = false,
  }) => IconButton(
    tooltip: label,
    onPressed: onPressed,
    icon: Icon(icon, size: 22),
    style: IconButton.styleFrom(
      fixedSize: const Size.square(44),
      minimumSize: const Size.square(44),
      padding: EdgeInsets.zero,
      foregroundColor: filled
          ? AppColors.on(AppColors.accent)
          : AppColors.accentInk,
      backgroundColor: filled
          ? AppColors.accent
          : AppColors.accent.withValues(alpha: 0.10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
    ),
  );

  /// What was chosen so far, and the way back with it.
  Widget _basket() {
    final prices = _prices;
    num? total = 0;
    for (final MapEntry(:key, :value) in _chosen.entries) {
      final price = prices?[key];
      total = price == null || total == null ? null : total + price * value;
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      decoration: const BoxDecoration(
        color: AppColors.white,
        border: Border(top: BorderSide(color: AppColors.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'الأصناف المختارة: ${_chosen.length}',
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.midGray,
                  ),
                ),
                if (total != null)
                  Text(
                    '${formatMoney(total)} ج.م',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          ElevatedButton.icon(
            onPressed: _done,
            style: ElevatedButton.styleFrom(minimumSize: const Size(132, 52)),
            icon: const Icon(Icons.check_rounded),
            label: const Text('إضافة'),
          ),
        ],
      ),
    );
  }
}

/// A picture for each kind of goods the company sells.
IconData groupIcon(String group) {
  if (group.contains('بذور')) return Icons.spa_outlined;
  if (group.contains('سمد') || group.contains('أسمدة')) {
    return Icons.compost_rounded;
  }
  if (group.contains('حشري')) return Icons.pest_control_rounded;
  if (group.contains('فطري')) return Icons.coronavirus_outlined;
  if (group.contains('حشائش')) return Icons.grass_rounded;
  return Icons.inventory_2_outlined;
}
