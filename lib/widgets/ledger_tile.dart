import 'package:flutter/material.dart';

import '../utils/money.dart';
import '../theme/app_theme.dart';

/// One movement of a treasury. Shows who it was with; a tap opens the rest
/// below it. [info] comes from red_app.mobile_ledger, null while loading or
/// when it could not be fetched: the entry's own text then stands in.
class LedgerTile extends StatelessWidget {
  const LedgerTile({
    super.key,
    required this.entry,
    required this.balance,
    this.info,
    this.onOpen,
  });

  final Map<String, dynamic> entry;
  final num balance;
  final Map<String, dynamic>? info;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final debit = (entry['debit'] as num?) ?? 0;
    final credit = (entry['credit'] as num?) ?? 0;
    final isIn = debit > 0;
    final color = isIn ? AppColors.success : AppColors.danger;
    final voucher = '${entry['voucher_no'] ?? '-'}';
    final party = info?['party_name'] as String?;
    final fallback = '${entry['remarks'] ?? entry['against'] ?? ''}'.trim();
    final kind = '${info?['kind'] ?? entry['voucher_type'] ?? '-'}';
    final lines = [
      if (party != null) ['${info!['party_label']}', party],
      if (info?['party'] != null && info!['party'] != party)
        ['الكود', '${info!['party']}'],
      for (final line in info?['lines'] as List? ?? const [])
        [for (final part in line as List) '$part'],
      if (info == null && fallback.isNotEmpty) ['البيان', fallback],
      ['رقم المستند', voucher],
    ];
    const gray = TextStyle(color: AppColors.midGray, fontSize: 11.5);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
        clipBehavior: Clip.antiAlias,
        child: ExpansionTile(
          shape: const Border(),
          collapsedShape: const Border(),
          tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          leading: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              isIn ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
              size: 18,
              color: color,
            ),
          ),
          title: Text(
            party ?? (fallback.isEmpty ? kind : fallback),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          ),
          subtitle: Text(
            '$kind · ${entry['posting_date'] ?? '-'}',
            style: gray,
          ),
          trailing: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${isIn ? '+' : '-'}${formatMoney(isIn ? debit : credit)}',
                textDirection: TextDirection.ltr,
                style: TextStyle(
                  color: color,
                  fontWeight: FontWeight.w800,
                  fontSize: 13.5,
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'الرصيد: ${formatMoney(balance)}',
                    style: const TextStyle(
                      color: AppColors.midGray,
                      fontSize: 10.5,
                    ),
                  ),
                  const Icon(
                    Icons.expand_more_rounded,
                    size: 16,
                    color: AppColors.midGray,
                  ),
                ],
              ),
            ],
          ),
          children: [
            const Divider(height: 12),
            for (final line in lines)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '${line[0]}: ',
                        style: const TextStyle(color: AppColors.midGray),
                      ),
                      TextSpan(
                        text: line[1],
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            if (onOpen != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: onOpen,
                  child: const Text('افتح المستند'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
