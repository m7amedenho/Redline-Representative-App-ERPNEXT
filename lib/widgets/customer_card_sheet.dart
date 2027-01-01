import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../services/cache_service.dart';
import '../theme/app_theme.dart';
import '../utils/activity_report.dart';
import '../utils/money.dart';
import '../utils/erp_error_handling.dart';
import '../utils/phone.dart';
import 'cached_at_banner.dart';
import 'contact_buttons.dart';
import 'search_picker.dart';

/// A customer's details with what can be done for them next. [visit] is the
/// visit it was opened from, if any.
Future<void> showCustomerCard(
  BuildContext context, {
  required String customer,
  required String label,
  Map<String, dynamic>? visit,
  VoidCallback? onLogVisit,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: AppColors.white,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.card)),
  ),
  builder: (_) => _CustomerCard(
    // Pages are opened from the screen below, after this sheet has closed.
    page: context,
    customer: customer,
    label: label,
    visit: visit,
    onLogVisit: onLogVisit,
  ),
);

class _CustomerCard extends StatefulWidget {
  const _CustomerCard({
    required this.page,
    required this.customer,
    required this.label,
    this.visit,
    this.onLogVisit,
  });

  final BuildContext page;
  final String customer, label;
  final Map<String, dynamic>? visit;
  final VoidCallback? onLogVisit;

  @override
  State<_CustomerCard> createState() => _CustomerCardState();
}

class _CustomerCardState extends State<_CustomerCard> {
  CachedListResult? _result;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final result = await CacheService.getListCached(
        cacheDoctype: 'CustomerCard',
        cacheKey: widget.customer,
        fetch: () async => [await ActivityApi.customer(widget.customer)],
      );
      if (mounted) setState(() => _result = result);
    } catch (e) {
      if (!mounted) return;
      final message = handleErpError(context, e);
      if (message != null) setState(() => _error = message);
    }
  }

  void _go(void Function(BuildContext page) open) {
    Navigator.of(context).pop();
    if (widget.page.mounted) open(widget.page);
  }

  Widget _line(String label, Object? value) {
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: SelectableText.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$label: ',
              style: const TextStyle(color: AppColors.midGray),
            ),
            TextSpan(
              text: text,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ],
        ),
        style: const TextStyle(fontSize: 13),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visit = widget.visit;
    final result = _result;
    final card = result?.rows.firstOrNull;
    final currency = card?['currency'] ?? '';
    String? dated(String key) {
      final value = card?[key];
      return value is Map
          ? '${formatMoney(value['amount'] as num)} $currency بتاريخ ${value['date']}'
          : null;
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.label,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          if (visit != null) ...[
            _line('الزيارة', visit['visit_type']),
            _line(
              'الوقت',
              '${dayOf(visit['visit_datetime'])}  ${timeOf(visit['visit_datetime'])}',
            ),
            _line('رقم الوصل', visit['receipt_number']),
            _line('ملاحظات', visit['notes']),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => _go(
                  (page) => page.push(
                    '/document/${Uri.encodeComponent('Customer Visit')}'
                    '/${Uri.encodeComponent(visit['name'] as String)}',
                  ),
                ),
                child: const Text('تفاصيل الزيارة والتحصيل'),
              ),
            ),
            const Divider(height: 24),
          ],
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                _error!,
                style: const TextStyle(color: AppColors.danger),
              ),
            )
          else if (card == null)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else ...[
            if (result!.fromCache) ...[
              const SizedBox(height: 8),
              CachedAtBanner(cachedAt: result.cachedAt),
            ],
            _line('المندوب', card['sales_person']),
            _line('خط السير', card['territory']),
            _line('الهاتف', (card['phones'] as List).join(' - ')),
            ContactButtons(phones: dialable(card['phones'] as List)),
            _line('العنوان', card['address']),
            _line('الرصيد', '${formatMoney(card['balance'] as num)} $currency'),
            _line('آخر تحصيل', dated('last_receipt')),
            _line('آخر فاتورة', dated('last_invoice')),
            const SizedBox(height: 14),
            const Text(
              'آخر الزيارات',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
            ),
            if ((card['visits'] as List).isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  'لم تُسجَّل له زيارة من قبل',
                  style: TextStyle(color: AppColors.midGray, fontSize: 13),
                ),
              ),
            for (final v in card['visits'] as List)
              _line(
                dayOf(v['visit_datetime']),
                [
                  v['visit_type'],
                  v['sales_person'],
                  v['notes'],
                ].where((p) => p != null && '$p'.isNotEmpty).join(' · '),
              ),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              if (widget.onLogVisit != null)
                OutlinedButton.icon(
                  onPressed: () => _go((_) => widget.onLogVisit!()),
                  icon: const Icon(Icons.add_location_alt_rounded, size: 18),
                  label: const Text('تسجيل زيارة'),
                ),
              OutlinedButton(
                onPressed: () => _go(
                  (page) => page.push(
                    '/customer-statement/${Uri.encodeComponent(widget.customer)}'
                    '?label=${Uri.encodeComponent(widget.label)}',
                  ),
                ),
                child: const Text('كشف حساب'),
              ),
              OutlinedButton(
                onPressed: () => _go(
                  (page) => page.push(
                    '/payment-entry',
                    extra: PickedRecord(
                      name: widget.customer,
                      label: widget.label,
                    ),
                  ),
                ),
                child: const Text('تحصيل'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
