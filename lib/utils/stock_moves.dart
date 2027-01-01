import '../services/erp_service.dart';

/// What a line of the stock ledger was, in words.
String stockMoveLabel(String voucherType, num qty) => switch (voucherType) {
  'Sales Invoice' || 'Delivery Note' => qty < 0 ? 'بيع لعميل' : 'مرتجع من عميل',
  'Stock Entry' => qty < 0 ? 'تحويل من المخزن' : 'استلام بضاعة',
  'Stock Reconciliation' => 'تسوية جرد',
  'Purchase Receipt' ||
  'Purchase Invoice' => qty < 0 ? 'مرتجع إلى مورد' : 'توريد من مورد',
  _ => 'حركة مخزون',
};

/// 5.0 → 5, 2.50 → 2.5
String stockQty(num qty) {
  final text = qty.toStringAsFixed(3);
  return text.replaceFirst(RegExp(r'\.?0+$'), '');
}

/// «مخزن سيارة - أحمد سامي - XYZ» without the company's letters, and for
/// [short] only whose it is.
String storeName(String warehouse, {bool short = false}) {
  final parts = warehouse.split(' - ');
  if (parts.length > 1 && RegExp(r'^[A-Z0-9]+$').hasMatch(parts.last.trim())) {
    parts.removeLast();
  }
  if (short && parts.length > 1 && parts.first.trim().startsWith('مخزن')) {
    parts.removeAt(0);
  }
  return parts.join(' - ');
}

/// The warehouses goods only pass through on their way. They are shared by
/// several reps, so what goes in and out of them is nobody's own stock.
Future<Set<String>> transitWarehouses() async {
  final found = <String>{};
  void add(Map<String, dynamic>? row) {
    final name = row?['custom_transit_warehouse'];
    if (name is String && name.isNotEmpty) found.add(name);
  }

  try {
    final own = await ErpService.resolveCurrentSalesPerson();
    if (own != null) {
      add((await ErpService.getDocSaved('Sales Person', own)).doc);
    }
  } catch (_) {}
  try {
    final rows = await ErpService.getListSaved(
      'Sales Person',
      fields: const ['name', 'custom_transit_warehouse'],
      limit: 0,
    );
    rows.forEach(add);
  } catch (_) {
    // Whoever may not list them has only his own.
  }
  return found;
}
