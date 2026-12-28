import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/staff_orders.dart';

/// One order in a list. [given] shows how many saw it, otherwise who sent it.
class StaffOrderCard extends StatelessWidget {
  const StaffOrderCard({
    super.key,
    required this.order,
    required this.onTap,
    this.given = false,
    this.highlight = false,
  });

  final Json order;
  final VoidCallback onTap;
  final bool given;

  /// The strong look of the home screen.
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final people = (order['people'] as List?) ?? const [];
    final seen = people.where((p) => isSeen(Json.from(p as Map))).length;
    final fresh = !given && !isSeen(order);
    final color = highlight ? AppColors.white : AppColors.black;
    final soft = highlight ? Colors.white70 : AppColors.midGray;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: highlight ? AppColors.black : AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.campaign_rounded,
                      size: 20,
                      color: fresh || highlight
                          ? AppColors.accent
                          : AppColors.midGray,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${order['title'] ?? ''}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 14.5,
                          color: color,
                        ),
                      ),
                    ),
                    if (order['enabled'] != 1)
                      Text('موقوف', style: TextStyle(color: soft, fontSize: 12))
                    else if (fresh)
                      Text(
                        'جديد',
                        style: TextStyle(
                          color: highlight ? AppColors.white : AppColors.accent,
                          fontWeight: FontWeight.w800,
                          fontSize: 12,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${order['message'] ?? ''}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: color),
                ),
                const SizedBox(height: 8),
                Text(
                  given
                      ? 'شافها $seen من ${people.length}، ${order['schedule'] ?? ''}'
                      : 'من ${order['sender_name'] ?? ''}، ${shortTime(order['last_sent'])}',
                  style: TextStyle(fontSize: 11.5, color: soft),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
