import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../theme/app_theme.dart';
import '../utils/erp_error_handling.dart';
import '../utils/staff_orders.dart';
import '../widgets/cached_at_banner.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/staff_order_card.dart';

/// "الأوامر": what the user received and, for a manager, what they gave.
class StaffOrdersScreen extends StatefulWidget {
  const StaffOrdersScreen({super.key});

  @override
  State<StaffOrdersScreen> createState() => _StaffOrdersScreenState();
}

class _StaffOrdersScreenState extends State<StaffOrdersScreen> {
  StaffOrdersData? _data;
  String? _error;

  @override
  void initState() {
    super.initState();
    StaffOrders.changed.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    StaffOrders.changed.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final data = await StaffOrders.load();
      if (!mounted) return;
      setState(() {
        _data = data;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      final message = handleErpError(context, e);
      if (message != null) setState(() => _error = message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    if (data == null) {
      return Scaffold(
        backgroundColor: AppColors.lightGray,
        appBar: AppBar(title: const Text('الأوامر')),
        body: _error == null
            ? const LoadingIndicator()
            : Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppColors.danger),
                      ),
                      TextButton(
                        onPressed: () {
                          setState(() => _error = null);
                          _load();
                        },
                        child: const Text('حاول مرة أخرى'),
                      ),
                    ],
                  ),
                ),
              ),
      );
    }
    final received = _list(data, data.received, false);
    if (!data.canSend) {
      return Scaffold(
        backgroundColor: AppColors.lightGray,
        appBar: AppBar(title: const Text('الأوامر')),
        body: received,
      );
    }
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: AppColors.lightGray,
        appBar: AppBar(
          title: const Text('الأوامر'),
          bottom: const AppTabs(
            tabs: [
              Tab(text: 'المُرسَلة'),
              Tab(text: 'الواردة'),
            ],
          ),
        ),
        floatingActionButton: FloatingActionButton.extended(
          backgroundColor: AppColors.accent,
          foregroundColor: AppColors.on(AppColors.accent),
          onPressed: () => context.push('/orders/edit'),
          icon: const Icon(Icons.add_rounded),
          label: const Text('أمر جديد'),
        ),
        body: TabBarView(children: [_list(data, data.given, true), received]),
      ),
    );
  }

  Widget _list(StaffOrdersData data, List<Json> orders, bool given) =>
      RefreshIndicator(
        color: AppColors.accent,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 96),
          children: [
            if (data.savedAt case final DateTime at)
              CachedAtBanner(cachedAt: at),
            if (orders.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  given ? 'لم ترسل أي أوامر بعد' : 'لا توجد أوامر واردة',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.midGray),
                ),
              ),
            for (final order in orders)
              StaffOrderCard(
                order: order,
                given: given,
                onTap: () => context.push(
                  '/orders/${Uri.encodeComponent('${order['name']}')}',
                ),
              ),
          ],
        ),
      );
}
