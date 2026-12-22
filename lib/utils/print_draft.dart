/// What the rep saw on screen for a document saved offline: item names and
/// the prices known then. Stored next to the queued document so its draft
/// can be printed before the server ever sees it.
Map<String, dynamic> printDraft({
  String? customerName,
  required Iterable<({String code, String name, num qty, num? price})> lines,
}) {
  final items = [
    for (final l in lines)
      {
        'item_code': l.code,
        'item_name': l.name,
        'qty': l.qty,
        if (l.price != null) 'rate': l.price,
        if (l.price != null) 'amount': l.price! * l.qty,
      },
  ];
  final priced = items.isNotEmpty && items.every((i) => i['amount'] is num);
  final total = priced
      ? items.fold<num>(0, (sum, i) => sum + (i['amount'] as num))
      : null;
  final today = DateTime.now().toIso8601String().split('T').first;
  return {
    'customer_name': ?customerName,
    'posting_date': today,
    'transaction_date': today,
    'items': items,
    'net_total': ?total,
    'grand_total': ?total,
  };
}
