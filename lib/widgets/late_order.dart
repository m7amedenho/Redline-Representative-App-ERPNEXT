import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../theme/app_theme.dart';
import '../utils/late_orders.dart';

/// «متأخرة منذ 4 أيام»
class LateBadge extends StatelessWidget {
  const LateBadge(this.days, {super.key});

  final int days;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
    decoration: BoxDecoration(
      color: AppColors.danger.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.schedule_rounded, size: 14, color: AppColors.danger),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            LateOrders.label(days),
            style: const TextStyle(
              color: AppColors.danger,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    ),
  );
}

/// On the home screen: how many are late, and the way to them. Nothing when
/// none is.
class LateOrdersCard extends StatelessWidget {
  const LateOrdersCard({required this.orders, this.onTap, super.key});

  /// As [LateOrders.open] gives them.
  final List<Map<String, dynamic>> orders;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final oldest = orders.isEmpty ? null : LateOrders.days(orders.first);
    if (oldest == null) return const SizedBox.shrink();
    final reps = {for (final order in orders) order['rep']};
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Material(
        color: Color.lerp(AppColors.white, AppColors.danger, 0.07),
        borderRadius: BorderRadius.circular(AppRadius.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                const CircleAvatar(
                  radius: 22,
                  backgroundColor: AppColors.danger,
                  child: Icon(
                    Icons.local_shipping_rounded,
                    color: AppColors.white,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${reps.length > 1 ? 'لدى فريقك' : 'لديك'} '
                        '${LateOrders.count(orders.length)}',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        orders.length == 1
                            ? LateOrders.label(oldest)
                            : 'أقدمها ${LateOrders.label(oldest)}',
                        style: const TextStyle(
                          color: AppColors.danger,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.danger,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// In a late order: what can be done about it.
class LateOrderActions extends StatefulWidget {
  const LateOrderActions({
    super.key,
    required this.order,
    required this.days,
    required this.canInvoice,
  });

  final Map<String, dynamic> order;
  final int days;

  /// Whether this user sells from a car of their own.
  final bool canInvoice;

  @override
  State<LateOrderActions> createState() => _LateOrderActionsState();
}

class _LateOrderActionsState extends State<LateOrderActions> {
  /// Made from it already and not approved yet.
  String? _invoice;

  String get _name => widget.order['name'] as String;

  @override
  void initState() {
    super.initState();
    unawaited(_look());
  }

  Future<void> _look() async {
    try {
      for (final row in (await LateOrders.load()).rows) {
        if (row['name'] == _name && mounted) {
          setState(() => _invoice = row['invoice'] as String?);
        }
      }
    } catch (_) {
      // Then an invoice is offered, as from the list of orders.
    }
  }

  @override
  Widget build(BuildContext context) {
    final approved = widget.order['docstatus'] == 1;
    final invoice = _invoice;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Color.lerp(AppColors.white, AppColors.danger, 0.07),
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.schedule_rounded, color: AppColors.danger),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'الطلبية ${LateOrders.label(widget.days)}',
                  style: const TextStyle(
                    color: AppColors.danger,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            !approved
                ? 'لم يكتمل اعتماد الطلبية بعد.'
                : invoice != null
                ? 'توجد فاتورة من هذه الطلبية لم يكتمل اعتمادها بعد.'
                : 'تجاوزت الطلبية موعد التسليم ولم تكتمل فوترتها.',
            style: const TextStyle(fontSize: 13, height: 1.6),
          ),
          if (approved && (invoice != null || widget.canInvoice))
            const SizedBox(height: 12),
          if (approved && invoice != null)
            FilledButton.icon(
              onPressed: () =>
                  context.push('/document/Sales%20Invoice/$invoice'),
              icon: const Icon(Icons.receipt_long_rounded, size: 18),
              label: const Text('عرض الفاتورة'),
            )
          else if (approved && widget.canInvoice)
            FilledButton.icon(
              onPressed: () async {
                await context.push(
                  '/sales-invoice?order=${Uri.encodeQueryComponent(_name)}',
                );
                // Made meanwhile, it is not offered again.
                if (mounted) await _look();
              },
              icon: const Icon(Icons.receipt_long_rounded, size: 18),
              label: const Text('إنشاء فاتورة من الطلبية'),
            ),
        ],
      ),
    );
  }
}
