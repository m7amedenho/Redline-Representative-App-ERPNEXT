import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../theme/app_theme.dart';
import '../utils/erp_error_handling.dart';
import '../utils/staff_orders.dart';
import '../widgets/loading_indicator.dart';

/// One order. Opening it is what counts as having seen it.
class StaffOrderScreen extends StatefulWidget {
  const StaffOrderScreen({super.key, required this.name});

  final String name;

  @override
  State<StaffOrderScreen> createState() => _StaffOrderScreenState();
}

class _StaffOrderScreenState extends State<StaffOrderScreen> {
  Json? _received;
  Json? _given;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Json? _find(List<Json> orders) =>
      orders.where((o) => o['name'] == widget.name).firstOrNull;

  Future<void> _load() async {
    setState(() {
      _loading = _received == null && _given == null;
      _error = null;
    });
    try {
      final data = await StaffOrders.load();
      if (!mounted) return;
      setState(() {
        _received = _find(data.received);
        _given = _find(data.given);
        if (_received == null && _given == null) {
          _error = 'هذا الأمر غير موجود أو لم يعد موجّهًا إليك.';
        }
      });
      if (_received case final Json order when !isSeen(order)) {
        await StaffOrders.markSeen(widget.name);
      }
    } catch (e) {
      if (!mounted) return;
      final message = handleErpError(context, e);
      if (message != null) setState(() => _error = message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggle(Json order) async {
    setState(() => _busy = true);
    try {
      await StaffOrders.setEnabled(widget.name, order['enabled'] != 1);
      await _load();
    } catch (e) {
      if (!mounted) return;
      final message = handleErpError(context, e);
      if (message != null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final order = _given ?? _received;
    return Scaffold(
      backgroundColor: AppColors.lightGray,
      appBar: AppBar(title: const Text('الأمر')),
      body: _loading
          ? const LoadingIndicator()
          : order == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error ?? '', textAlign: TextAlign.center),
                    TextButton(
                      onPressed: _load,
                      child: const Text('حاول مرة أخرى'),
                    ),
                  ],
                ),
              ),
            )
          : RefreshIndicator(
              color: AppColors.accent,
              onRefresh: _load,
              child: StaffOrderView(
                order: order,
                given: _given != null,
                onEdit: _busy
                    ? null
                    : () async {
                        await context.push('/orders/edit', extra: order);
                        if (mounted) await _load();
                      },
                onToggle: _busy ? null : () => _toggle(order),
              ),
            ),
    );
  }
}

class StaffOrderView extends StatelessWidget {
  const StaffOrderView({
    super.key,
    required this.order,
    required this.given,
    this.onEdit,
    this.onToggle,
  });

  final Json order;
  final bool given;
  final VoidCallback? onEdit;
  final VoidCallback? onToggle;

  Widget _card(List<Widget> children) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.white,
      borderRadius: BorderRadius.circular(AppRadius.card),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    ),
  );

  Widget _line(IconData icon, String text) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Row(
      children: [
        Icon(icon, size: 18, color: AppColors.midGray),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(color: AppColors.midGray, fontSize: 12.5),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final people = [
      for (final p in (order['people'] as List?) ?? const [])
        Json.from(p as Map),
    ];
    // Those still to open it come first.
    final ordered = [
      ...people.where((p) => !isSeen(p)),
      ...people.where(isSeen),
    ];
    final running = order['enabled'] == 1;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(20),
      children: [
        _card([
          Text(
            '${order['title'] ?? ''}',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
          ),
          const SizedBox(height: 10),
          SelectableText(
            '${order['message'] ?? ''}',
            style: const TextStyle(fontSize: 15, height: 1.6),
          ),
          if (!given) ...[
            _line(Icons.person_rounded, 'من ${order['sender_name'] ?? ''}'),
            _line(Icons.schedule_rounded, shortTime(order['last_sent'])),
          ],
          _line(Icons.repeat_rounded, '${order['schedule'] ?? ''}'),
          if (!running) _line(Icons.pause_circle_outline_rounded, 'موقوف'),
        ]),
        if (given) ...[
          _card([
            Text(
              'شاهده ${people.where(isSeen).length} من ${people.length}',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
            ),
            for (final p in ordered)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  isSeen(p)
                      ? Icons.visibility_rounded
                      : Icons.visibility_off_outlined,
                  color: isSeen(p) ? AppColors.success : AppColors.midGray,
                ),
                title: Text('${p['label']}'),
                subtitle: Text(
                  isSeen(p)
                      ? 'شاهده في ${shortTime(p['last_seen'])}'
                      : '${p['status'] ?? ''}',
                ),
              ),
          ]),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onEdit,
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('تعديل'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onToggle,
                  icon: Icon(
                    running ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  ),
                  label: Text(running ? 'إيقاف' : 'تشغيل'),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
