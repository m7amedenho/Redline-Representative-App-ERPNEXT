import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../services/cache_service.dart';
import '../theme/app_theme.dart';
import '../utils/erp_error_handling.dart';
import '../utils/late_orders.dart';
import '../utils/money.dart';
import '../utils/phone.dart';
import '../widgets/cached_at_banner.dart';
import '../widgets/contact_buttons.dart';
import '../widgets/late_order.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/team_parts.dart';
import 'document_detail_screen.dart';

/// Every order past its delivery date, the longest waiting first; a manager
/// can look at one rep at a time.
class LateOrdersScreen extends StatefulWidget {
  const LateOrdersScreen({super.key});

  @override
  State<LateOrdersScreen> createState() => _LateOrdersScreenState();
}

class _LateOrdersScreenState extends State<LateOrdersScreen> {
  CachedListResult? _result;
  String? _error;
  String? _rep;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final result = await LateOrders.load();
      if (!mounted) return;
      setState(() {
        _result = result;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      final message = handleErpError(context, e);
      if (message != null) setState(() => _error = message);
    }
  }

  Future<void> _openOrder(String name) async {
    await context.push(documentDetailRoute('Sales Order', name));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final orders = LateOrders.open(result?.rows ?? const []);
    final counts = <String, int>{};
    for (final order in orders) {
      counts.update('${order['rep']}', (n) => n + 1, ifAbsent: () => 1);
    }
    final rep = counts.containsKey(_rep) ? _rep : null;
    return Scaffold(
      backgroundColor: AppColors.lightGray,
      appBar: AppBar(title: const Text('الطلبيات المتأخرة')),
      body: SafeArea(
        child: result == null && _error == null
            ? const LoadingIndicator()
            : RefreshIndicator(
                color: AppColors.accent,
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    if (result != null && result.fromCache)
                      CachedAtBanner(cachedAt: result.cachedAt),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: AppColors.danger),
                        ),
                      ),
                    if (counts.length > 1) ...[
                      PillBar<String?>(
                        options: [
                          (null, 'الكل (${orders.length})'),
                          for (final MapEntry(:key, :value) in counts.entries)
                            (key, '$key ($value)'),
                        ],
                        selected: rep,
                        onSelected: (value) => setState(() => _rep = value),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (orders.isEmpty && _error == null)
                      const Padding(
                        padding: EdgeInsets.all(40),
                        child: Column(
                          children: [
                            Icon(
                              Icons.task_alt_rounded,
                              size: 48,
                              color: AppColors.success,
                            ),
                            SizedBox(height: 12),
                            Text(
                              'لا توجد طلبيات متأخرة',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ],
                        ),
                      ),
                    for (final order in orders)
                      if (rep == null || order['rep'] == rep)
                        _card(order, showRep: counts.length > 1),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _card(Map<String, dynamic> order, {required bool showRep}) {
    final name = order['name'] as String;
    final total = order['grand_total'];
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _openOrder(name),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${order['customer_name'] ?? order['customer']}',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            [name, if (showRep) '${order['rep']}'].join(' · '),
                            style: const TextStyle(
                              color: AppColors.midGray,
                              fontSize: 12.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (total is num)
                      Text(
                        '${formatMoney(total)} ج.م',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    LateBadge(LateOrders.days(order)!),
                    Text(
                      'الموعد: ${order['delivery_date']}',
                      style: const TextStyle(
                        color: AppColors.midGray,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
                ContactButtons(
                  phones: dialable(order['phones'] as List? ?? const []),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
