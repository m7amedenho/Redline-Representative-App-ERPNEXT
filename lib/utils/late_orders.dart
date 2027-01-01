import '../services/auth_service.dart';
import '../services/cache_service.dart';
import '../services/erp_service.dart';
import '../widgets/approval_path.dart' show daysText;
import 'companies.dart';

/// Sales orders past their delivery date. The server says which ones the user
/// may see: a rep their own, a manager those of every rep below.
abstract final class LateOrders {
  static const cache = 'LateOrders';

  static Future<String> _key() async => '${await AuthService.currentUserId()}';

  /// How many days ago the order should have been delivered; null when it is
  /// not late. Counted on the phone, so that a saved list stays right.
  static int? days(Map<String, dynamic> order, [DateTime? now]) {
    final due = DateTime.tryParse('${order['delivery_date']}');
    if (due == null || order['skip_delivery_note'] == 1) return null;
    final closed = const {
      'Closed',
      'Completed',
      'Cancelled',
    }.contains(order['status']);
    final open = switch (order['docstatus']) {
      1 => !closed && ((order['per_delivered'] as num?) ?? 0) < 100,
      0 => '${order['workflow_state']}'.startsWith('في انتظار'),
      _ => false,
    };
    if (!open) return null;
    final today = now ?? DateTime.now();
    // By the calendar, whatever the hour or the clock change between them.
    final late = DateTime.utc(
      today.year,
      today.month,
      today.day,
    ).difference(DateTime.utc(due.year, due.month, due.day)).inDays;
    return late > 0 ? late : null;
  }

  static String label(int days) => 'متأخرة منذ ${daysText(days)}';

  static String count(int n) => switch (n) {
    1 => 'طلبية متأخرة',
    2 => 'طلبيتان متأخرتان',
    <= 10 => '$n طلبيات متأخرة',
    _ => '$n طلبية متأخرة',
  };

  /// Of the chosen company and still late today, the longest waiting first.
  static List<Map<String, dynamic>> open(List<Map<String, dynamic>> rows) {
    final company = Companies.instance.current;
    return [
      for (final row in rows)
        if (days(row) != null && (company == null || row['company'] == company))
          row,
    ]..sort(
      (a, b) => '${a['delivery_date']}'.compareTo('${b['delivery_date']}'),
    );
  }

  static Future<CachedListResult> load() async => CacheService.getListCached(
    cacheDoctype: cache,
    cacheKey: await _key(),
    fetch: () async => (await ErpService.callMethodList(
      '/api/method/red_app.late_orders.late',
    )).cast<Map<String, dynamic>>(),
  );

  /// As last told, without asking the server.
  static Future<List<Map<String, dynamic>>> saved() async =>
      (await CacheService.read(cache, await _key()))?.rows ?? const [];
}
