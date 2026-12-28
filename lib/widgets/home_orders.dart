import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../utils/staff_orders.dart';
import 'staff_order_card.dart';

/// Orders not opened yet, on the home screen. Takes no room when there are none.
class HomeOrders extends StatefulWidget {
  const HomeOrders({super.key});

  @override
  State<HomeOrders> createState() => _HomeOrdersState();
}

class _HomeOrdersState extends State<HomeOrders> {
  static const _shown = 3;
  List<Json> _orders = const [];
  late final AppLifecycleListener _resume;

  @override
  void initState() {
    super.initState();
    StaffOrders.changed.addListener(_load);
    _resume = AppLifecycleListener(onResume: _load);
    _load();
  }

  @override
  void dispose() {
    StaffOrders.changed.removeListener(_load);
    _resume.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final data = await StaffOrders.load();
      if (mounted) setState(() => _orders = data.waiting);
    } catch (_) {
      // The rest of the home screen does not depend on it.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_orders.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final order in _orders.take(_shown))
            StaffOrderCard(
              order: order,
              highlight: true,
              onTap: () => context.push(
                '/orders/${Uri.encodeComponent('${order['name']}')}',
              ),
            ),
          if (_orders.length > _shown)
            TextButton(
              onPressed: () => context.push('/orders'),
              child: Text('كل الأوامر الجديدة (${_orders.length})'),
            ),
        ],
      ),
    );
  }
}
