import '../services/cache_service.dart';
import '../services/erp_service.dart';
import 'companies.dart';

typedef LastItem = ({String code, String name, double qty});

/// The items of the customer's latest [doctype], to fill a new one. Empty
/// when there is none. What was fetched once is there offline too.
Future<({List<LastItem> items, String date, int dropped})> lastItems(
  String doctype,
  String customer,
) async {
  final isInvoice = doctype == 'Sales Invoice';
  final result = await CacheService.getListCached(
    cacheDoctype: 'Last $doctype',
    cacheKey: Companies.key(customer),
    fetch: () async {
      final latest = await ErpService.getList(
        doctype,
        filters: [
          ['customer', '=', customer],
          ['docstatus', '!=', 2],
          if (isInvoice) ...[
            ['is_return', '=', 0],
            ['is_opening', '=', 'No'],
          ],
        ],
        fields: const ['name'],
        orderBy: 'creation desc',
        limit: 1,
      );
      if (latest.isEmpty) return [];
      final doc = await ErpService.getDoc(
        doctype,
        latest.single['name'] as String,
      );
      final rows = (doc['items'] as List? ?? const []).cast<Map>();
      // An item no longer sold would be refused on saving.
      final sold = {
        for (final item in await ErpService.getList(
          'Item',
          filters: [
            [
              'name',
              'in',
              [for (final row in rows) row['item_code']],
            ],
            ['disabled', '=', 0],
          ],
          fields: const ['name'],
          limit: 0,
        ))
          item['name'],
      };
      return [
        {
          'date': doc[isInvoice ? 'posting_date' : 'transaction_date'],
          'dropped': {
            for (final row in rows)
              if (!sold.contains(row['item_code'])) row['item_code'],
          }.length,
          'items': [
            for (final row in rows)
              if (sold.contains(row['item_code']) && row['is_free_item'] != 1)
                {
                  'code': row['item_code'],
                  'name': row['item_name'] ?? row['item_code'],
                  'qty': row['qty'],
                },
          ],
        },
      ];
    },
  );
  final last = result.rows.firstOrNull;
  // One item in two batches was two rows.
  final items = <String, LastItem>{};
  for (final row in (last?['items'] as List? ?? const []).cast<Map>()) {
    final code = row['code'] as String;
    items[code] = (
      code: code,
      name: row['name'] as String,
      qty: (items[code]?.qty ?? 0) + (row['qty'] as num).toDouble(),
    );
  }
  return (
    items: items.values.toList(),
    date: '${last?['date'] ?? ''}',
    dropped: last?['dropped'] as int? ?? 0,
  );
}
