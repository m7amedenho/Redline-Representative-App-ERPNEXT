import '../services/auth_service.dart';
import '../services/cache_service.dart';
import '../services/erp_service.dart';
import 'late_orders.dart';
import 'phone.dart';

const _fields = ['custom_رقم_الهاتف', 'custom_رقم_الهاتف_اخر', 'mobile_no'];

/// Of a customer's own record, ready to be dialled.
List<String> phonesOf(Map<String, dynamic> customer) =>
    dialable([for (final field in _fields) customer[field]]);

/// The numbers of [customer]: from the server, else whatever on the phone
/// knows them.
Future<List<String>> customerPhones(String customer) async {
  try {
    final found = await CacheService.getListCached(
      cacheDoctype: 'CustomerPhones',
      cacheKey: customer,
      fetch: () => ErpService.getList(
        'Customer',
        filters: [
          ['name', '=', customer],
        ],
        fields: const ['name', ..._fields],
        limit: 1,
      ),
    );
    return phonesOf(found.rows.firstOrNull ?? const {});
  } catch (_) {
    final due = await CacheService.read(
      'DuePhones',
      '${await AuthService.currentUserId()}',
    );
    for (final row in due?.rows ?? const <Map<String, dynamic>>[]) {
      if (row['name'] == customer) return phonesOf(row);
    }
    for (final row in await LateOrders.saved()) {
      if (row['customer'] == customer) return dialable(row['phones'] as List);
    }
    return const [];
  }
}
