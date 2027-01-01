import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../theme/app_theme.dart';
import '../utils/activity_report.dart' show dayOf, timeOf;
import '../utils/erp_error_handling.dart';
import '../utils/money.dart';
import '../utils/phone.dart';
import '../utils/team_data.dart';
import '../widgets/activity_report.dart';
import '../widgets/cached_at_banner.dart';
import '../widgets/contact_buttons.dart';
import '../widgets/customer_card_sheet.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/team_parts.dart';
import 'document_detail_screen.dart' show documentDetailRoute;
import 'team_dashboard_screen.dart' show lastVisit;

/// Everything the manager may know about one rep for a month.
class TeamMemberScreen extends StatefulWidget {
  const TeamMemberScreen({
    super.key,
    required this.rep,
    required this.month,
    required this.currency,
    required this.now,
  });

  /// The rep's row in the team's summary.
  final Map<String, dynamic> rep;
  final DateTime month;
  final String currency;

  /// The time at the server when it answered.
  final DateTime now;

  @override
  State<TeamMemberScreen> createState() => _TeamMemberScreenState();
}

class _TeamMemberScreenState extends State<TeamMemberScreen> {
  TeamData? _data;
  String? _error;

  Map<String, dynamic> get rep => widget.rep;
  String get _label => '${rep['label']}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await TeamData.member(
        rep['sales_person'] as String,
        widget.month,
      );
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

  String _money(num value) => '${formatMoney(value, 0)} ${widget.currency}';

  void _customer(Map<String, dynamic> row) => showCustomerCard(
    context,
    customer: row['name'] as String,
    label: '${row['label'] ?? row['name']}',
  );

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return Scaffold(
      backgroundColor: AppColors.lightGray,
      appBar: AppBar(title: const Text('بيانات المندوب')),
      body: SafeArea(
        child: RefreshIndicator(
          color: AppColors.accent,
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              if (data?.savedAt case final at?) CachedAtBanner(cachedAt: at),
              _header(data),
              _today(),
              _tiles(),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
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
                        child: const Text('إعادة المحاولة'),
                      ),
                    ],
                  ),
                )
              else if (data == null)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: LoadingIndicator(),
                )
              else
                ..._details(data),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(TeamData? data) {
    final lines = (data?.json['lines'] as List? ?? const []).join('، ');
    final position = '${rep['position'] ?? ''}';
    final email = '${data?.json['email'] ?? ''}';
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 30,
            backgroundColor: AppColors.accent.withValues(alpha: 0.12),
            foregroundColor: AppColors.accentInk,
            child: Text(
              _label.characters.firstOrNull ?? '',
              textScaler: TextScaler.noScaling,
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _label,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                for (final text in [
                  position,
                  if (lines.isNotEmpty) 'خط السير: $lines',
                  if (data?.json['car'] case final String car)
                    'مخزن السيارة: $car',
                  email,
                ])
                  if (text.isNotEmpty)
                    Text(
                      text,
                      style: const TextStyle(
                        color: AppColors.midGray,
                        fontSize: 13,
                      ),
                    ),
                ContactButtons(phones: dialable([rep['phone']])),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Where the rep is today, and the way to the whole route.
  Widget _today() {
    final last = rep['last_visit'] as Map?;
    final count = rep['visits_today'] as num?;
    final first = rep['first_today'];
    return TeamCard(
      icon: Icons.today_rounded,
      title: 'نشاط اليوم',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (count != null)
            Text(
              count == 0
                  ? 'لم تُسجَّل زيارات اليوم'
                  : 'عدد الزيارات: $count'
                        '${first == null ? '' : ' | أول زيارة ${timeOf(first)}'}',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
          if (last != null)
            Text(
              'آخر زيارة: ${lastVisit(last, widget.now)}'
              '${last['territory'] == null ? '' : ' | ${last['territory']}'}',
              style: const TextStyle(color: AppColors.midGray, fontSize: 13),
            ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => Scaffold(
                  backgroundColor: AppColors.lightGray,
                  appBar: AppBar(title: Text('زيارات $_label')),
                  body: SafeArea(
                    child: ActivityReport(
                      mine: false,
                      rep: rep['sales_person'] as String,
                    ),
                  ),
                ),
              ),
            ),
            icon: const Icon(Icons.route_outlined),
            label: const Text('الزيارات وخط السير على الخريطة'),
          ),
        ],
      ),
    );
  }

  Widget _tiles() {
    final sales = rep['achieved'] as num;
    final target = rep['target'] as num?;
    final invoices = rep['invoices'] as num?;
    final overdue = rep['overdue'] as num?;
    final cash = rep['cash'] as num?;
    final fresh = rep['new_customers'] as num?;
    final returned = rep['returned'] as num? ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 10),
          child: Text(
            'أداء شهر ${MonthBar.name(widget.month)}',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
        ),
        if (target != null && target > 0)
          TeamCard(
            icon: Icons.flag_outlined,
            title: 'المستهدف',
            child: TargetBar(
              sales: sales,
              target: target,
              currency: widget.currency,
            ),
          ),
        TileGrid([
          StatTile(
            icon: Icons.point_of_sale_rounded,
            label: 'المبيعات',
            value: _money(sales),
            change: changeOf(sales, rep['last_sales'] as num?),
          ),
          StatTile(
            icon: Icons.payments_outlined,
            label: 'التحصيل',
            value: _money(rep['collections'] as num),
            change: changeOf(
              rep['collections'] as num,
              rep['last_collections'] as num?,
            ),
          ),
          if (invoices != null)
            StatTile(
              icon: Icons.description_outlined,
              label: 'الفواتير المعتمدة',
              value: '$invoices',
              note: invoices > 0
                  ? 'متوسط الفاتورة: ${_money((sales + returned) / invoices)}'
                  : null,
            ),
          if (invoices != null)
            StatTile(
              icon: Icons.assignment_return_outlined,
              label: 'المرتجعات',
              value: _money(returned),
              warn: returned > 0,
            ),
          StatTile(
            icon: Icons.account_balance_outlined,
            label: 'مديونية عملائه',
            value: _money(rep['debt'] as num),
            note: rep['customers'] == null
                ? null
                : 'عدد العملاء: ${rep['customers']}',
          ),
          if (overdue != null)
            StatTile(
              icon: Icons.event_busy_outlined,
              label: 'مستحقات متأخرة',
              value: _money(overdue),
              warn: overdue > 0,
              note: 'عدد العملاء: ${rep['overdue_customers']}',
            ),
          if (cash != null)
            StatTile(
              icon: Icons.account_balance_wallet_outlined,
              label: 'رصيد خزينته',
              value: _money(cash),
            ),
          StatTile(
            icon: Icons.receipt_long_outlined,
            label: 'المصروفات',
            value: _money(rep['expenses'] as num),
          ),
          StatTile(
            icon: Icons.place_outlined,
            label: 'الزيارات',
            value: '${rep['visit_count']}',
          ),
          if (fresh != null)
            StatTile(
              icon: Icons.person_add_alt_outlined,
              label: 'عملاء جدد',
              value: '$fresh',
            ),
        ]),
      ],
    );
  }

  List<Widget> _details(TeamData data) {
    final pending = data.rows('pending');
    final stock = data.rows('stock');
    return [
      if (data.rows('days').isNotEmpty)
        DaysCard(data.rows('days'), currency: widget.currency),
      TeamCard(
        icon: Icons.pending_actions_rounded,
        title: 'مستندات بانتظار الاعتماد (${pending.length})',
        folded: true,
        child: pending.isEmpty
            ? const Text(
                'لا توجد مستندات معلقة',
                style: TextStyle(color: AppColors.midGray),
              )
            : Column(children: [for (final row in pending) _pending(row)]),
      ),
      TeamCard(
        icon: Icons.account_balance_outlined,
        title: 'أكبر المديونيات',
        folded: true,
        child: RankList(debtorRows(data, _customer), empty: 'لا توجد مديونيات'),
      ),
      TeamCard(
        icon: Icons.storefront_outlined,
        title: 'أكثر العملاء شراءً',
        folded: true,
        child: RankList(
          buyerRows(data, _customer),
          empty: 'لا توجد مبيعات معتمدة في هذا الشهر',
        ),
      ),
      TeamCard(
        icon: Icons.inventory_2_outlined,
        title: 'الأصناف الأكثر مبيعًا',
        folded: true,
        child: RankList(
          itemRows(data),
          empty: 'لا توجد مبيعات معتمدة في هذا الشهر',
        ),
      ),
      TeamCard(
        icon: Icons.local_shipping_outlined,
        title: 'بضاعة السيارة (${stock.length} صنف)',
        folded: true,
        child: RankList([
          for (final row in stock)
            RankRow(
              label: '${row['label'] ?? row['code']}',
              value: '${plainNumber(row['qty'])} ${row['uom'] ?? ''}',
              amount: row['qty'] as num,
            ),
        ], empty: 'لا توجد بضاعة في مخزن السيارة'),
      ),
      TeamCard(
        icon: Icons.category_outlined,
        title: 'أنواع الزيارات',
        folded: true,
        child: RankList([
          for (final row in data.rows('visit_types'))
            RankRow(
              label: '${row['label']}',
              value: '${row['count']}',
              amount: row['count'] as num,
            ),
        ], empty: 'لا توجد زيارات في هذا الشهر'),
      ),
      TeamCard(
        icon: Icons.receipt_long_outlined,
        title: 'المصروفات حسب النوع',
        folded: true,
        child: RankList([
          for (final row in data.rows('expense_types'))
            RankRow(
              label: '${row['label']}',
              value: _money(row['amount'] as num),
              amount: row['amount'] as num,
            ),
        ], empty: 'لا توجد مصروفات معتمدة في هذا الشهر'),
      ),
    ];
  }

  Widget _pending(Map<String, dynamic> row) {
    final amount = row['amount'] as num?;
    final customer = '${row['label'] ?? ''}';
    final kind = switch (row['doctype']) {
      'Sales Invoice' => 'فاتورة مبيعات',
      'Sales Order' => 'طلبية مبيعات',
      _ => 'طلب مواد',
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        customer.isEmpty ? kind : customer,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      ),
      subtitle: Text(
        [
          if (customer.isNotEmpty) kind,
          dayOf(row['at']),
          if (row['state'] != null) '${row['state']}',
        ].join(' | '),
        style: const TextStyle(color: AppColors.midGray, fontSize: 12.5),
      ),
      trailing: amount == null
          ? const Icon(Icons.chevron_right_rounded, color: AppColors.midGray)
          : Text(
              formatMoney(amount, 0),
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
            ),
      onTap: () => context.push(
        documentDetailRoute(row['doctype'] as String, row['name'] as String),
      ),
    );
  }
}
