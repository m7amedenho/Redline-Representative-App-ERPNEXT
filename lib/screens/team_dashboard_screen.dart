import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/activity_report.dart' show customerOf, timeOf;
import '../utils/arabic_search.dart';
import '../utils/erp_error_handling.dart';
import '../utils/money.dart';
import '../utils/team_data.dart';
import '../widgets/activity_report.dart';
import '../widgets/cached_at_banner.dart';
import '../widgets/customer_card_sheet.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/team_parts.dart';
import 'team_member_screen.dart';

/// What the reps are put in order by, the largest first. The manager judges;
/// no single score does.
enum _Order {
  sales('المبيعات', 'achieved'),
  collections('التحصيل', 'collections'),
  visits('الزيارات', 'visit_count'),
  overdue('المتأخرات', 'overdue'),
  debt('المديونية', 'debt'),
  expenses('المصروفات', 'expenses');

  const _Order(this.label, this.field);
  final String label;
  final String field;
}

/// The manager's team: the whole of it, each rep, and where they have been.
class TeamDashboardScreen extends StatefulWidget {
  const TeamDashboardScreen({super.key});

  @override
  State<TeamDashboardScreen> createState() => _TeamDashboardScreenState();
}

class _TeamDashboardScreenState extends State<TeamDashboardScreen> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  TeamData? _data;
  String? _error;
  int _request = 0;
  String _query = '';
  _Order _order = _Order.sales;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final request = ++_request;
    try {
      final data = await TeamData.load(_month);
      if (!mounted || request != _request) return;
      setState(() {
        _data = data;
        _error = null;
      });
    } catch (e) {
      if (!mounted || request != _request) return;
      final message = handleErpError(context, e);
      if (message != null) setState(() => _error = message);
    }
  }

  void _show(DateTime month) {
    setState(() {
      _month = month;
      _data = null;
      _error = null;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    child: Scaffold(
      backgroundColor: AppColors.lightGray,
      appBar: AppBar(
        title: const Text('فريق العمل'),
        bottom: const AppTabs(
          tabs: [
            Tab(text: 'ملخص الفريق'),
            Tab(text: 'المندوبون'),
            Tab(text: 'الزيارات'),
          ],
        ),
      ),
      body: SafeArea(
        child: TabBarView(
          children: [
            _page(_summary),
            _page(_reps),
            const ActivityReport(mine: false),
          ],
        ),
      ),
    ),
  );

  Widget _page(List<Widget> Function(TeamData data) content) {
    final data = _data;
    return RefreshIndicator(
      color: AppColors.accent,
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          MonthBar(month: _month, onChanged: _show),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppColors.danger),
                  ),
                  TextButton(
                    onPressed: () => _show(_month),
                    child: const Text('إعادة المحاولة'),
                  ),
                ],
              ),
            )
          else if (data == null)
            const Padding(
              padding: EdgeInsets.only(top: 80),
              child: LoadingIndicator(),
            )
          else ...[
            if (data.savedAt case final at?) CachedAtBanner(cachedAt: at),
            if (data.reps.isEmpty)
              const Padding(
                padding: EdgeInsets.all(28),
                child: Text(
                  'لا يوجد مندوبون مسجلون ضمن فريقك',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.midGray),
                ),
              )
            else
              ...content(data),
          ],
        ],
      ),
    );
  }

  DateTime _now(TeamData data) =>
      DateTime.tryParse('${data.json['now']}') ?? DateTime.now();

  void _customer(Map<String, dynamic> row) => showCustomerCard(
    context,
    customer: row['name'] as String,
    label: '${row['label'] ?? row['name']}',
  );

  List<Widget> _summary(TeamData data) {
    final currency = data.currency;
    String money(num value) => '${formatMoney(value, 0)} $currency';
    final sales = data.total('achieved') ?? 0;
    final target = data.totalOfKnown('target');
    final collections = data.total('collections') ?? 0;
    final overdue = data.total('overdue');
    final cash = data.totalOfKnown('cash');
    final today = data.total('visits_today');
    final active = data.reps
        .where((r) => (r['visits_today'] as num? ?? 0) > 0)
        .length;
    final now = _now(data);
    final current = now.year == _month.year && now.month == _month.month;
    final notes = [
      for (final rep in data.reps)
        (rep: rep, notes: attention(rep, _month, now, currency)),
    ].where((n) => n.notes.isNotEmpty).toList();
    final change = changeOf(sales, data.total('last_sales'));
    final invoices = data.total('invoices');
    final returned = data.total('returned');
    final fresh = data.total('new_customers');
    return [
      Container(
        padding: const EdgeInsets.all(18),
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: AppColors.deep,
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'مبيعات الفريق',
              style: TextStyle(color: Colors.white70, fontSize: 13.5),
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                money(sales),
                style: const TextStyle(
                  color: AppColors.white,
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            if (change != null) ChangeLabel(change, color: AppColors.white),
            if (target != null && target > 0) ...[
              const SizedBox(height: 12),
              TargetBar(
                sales: sales,
                target: target,
                currency: currency,
                dark: true,
              ),
            ],
          ],
        ),
      ),
      TileGrid([
        StatTile(
          icon: Icons.payments_outlined,
          label: 'التحصيل',
          value: money(collections),
          change: changeOf(collections, data.total('last_collections')),
        ),
        StatTile(
          icon: Icons.receipt_long_outlined,
          label: 'المصروفات',
          value: money(data.total('expenses') ?? 0),
        ),
        StatTile(
          icon: Icons.account_balance_outlined,
          label: 'مديونية العملاء',
          value: money(data.total('debt') ?? 0),
        ),
        if (overdue != null)
          StatTile(
            icon: Icons.event_busy_outlined,
            label: 'مستحقات متأخرة',
            value: money(overdue),
            warn: overdue > 0,
            note: 'عدد العملاء: ${data.total('overdue_customers') ?? 0}',
          ),
        if (cash != null)
          StatTile(
            icon: Icons.account_balance_wallet_outlined,
            label: 'النقدية لدى المندوبين',
            value: money(cash),
          ),
        StatTile(
          icon: Icons.place_outlined,
          label: 'زيارات الشهر',
          value: '${data.total('visit_count') ?? 0}',
          note: current && today != null
              ? 'اليوم: $today | مندوبون في الميدان: $active من ${data.reps.length}'
              : null,
        ),
        if (invoices != null)
          StatTile(
            icon: Icons.description_outlined,
            label: 'الفواتير المعتمدة',
            value: '$invoices',
            note: returned != null && returned > 0
                ? 'المرتجعات: ${money(returned)}'
                : null,
          ),
        if (fresh != null)
          StatTile(
            icon: Icons.person_add_alt_outlined,
            label: 'عملاء جدد',
            value: '$fresh',
            note: 'إجمالي العملاء: ${data.total('customers') ?? 0}',
          ),
      ]),
      if (notes.isNotEmpty)
        TeamCard(
          icon: Icons.notification_important_outlined,
          title: 'يحتاج إلى متابعة',
          child: Column(
            children: [
              for (final (:rep, :notes) in notes)
                InkWell(
                  onTap: () => _open(rep, data),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${rep['label']}',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              for (final note in notes)
                                Text(
                                  note,
                                  style: const TextStyle(
                                    color: AppColors.warning,
                                    fontSize: 12.5,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const Icon(
                          Icons.chevron_right_rounded,
                          color: AppColors.midGray,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      if (data.json['days'] is List && data.rows('days').isNotEmpty)
        DaysCard(data.rows('days'), currency: currency),
      if (data.json['debtors'] is List) ...[
        TeamCard(
          icon: Icons.account_balance_outlined,
          title: 'أكبر المديونيات',
          folded: true,
          child: RankList(debtorRows(data, _customer)),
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
      ],
    ];
  }

  void _open(Map<String, dynamic> rep, TeamData data) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => TeamMemberScreen(
            rep: rep,
            month: _month,
            currency: data.currency,
            now: _now(data),
          ),
        ),
      );

  List<Widget> _reps(TeamData data) {
    final field = _order.field;
    final reps =
        data.reps.where((r) => arabicMatches('${r['label']}', _query)).toList()
          ..sort(
            (a, b) => (b[field] as num? ?? 0).compareTo(a[field] as num? ?? 0),
          );
    return [
      TextField(
        onChanged: (v) => setState(() => _query = v),
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.search_rounded),
          hintText: 'ابحث باسم المندوب',
        ),
      ),
      const SizedBox(height: 10),
      SizedBox(
        height: 46,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            const Padding(
              padding: EdgeInsetsDirectional.only(end: 8),
              child: Center(
                child: Text(
                  'الترتيب حسب',
                  style: TextStyle(color: AppColors.midGray, fontSize: 13),
                ),
              ),
            ),
            for (final order in _Order.values)
              if (order != _Order.overdue || data.total('overdue') != null)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: ChoiceChip(
                    label: Text(order.label),
                    selected: order == _order,
                    showCheckmark: false,
                    backgroundColor: AppColors.white,
                    selectedColor: AppColors.accent,
                    shape: const StadiumBorder(),
                    labelStyle: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: order == _order
                          ? AppColors.on(AppColors.accent)
                          : AppColors.black,
                    ),
                    onSelected: (_) => setState(() => _order = order),
                  ),
                ),
          ],
        ),
      ),
      const SizedBox(height: 8),
      for (final rep in reps) _repCard(rep, data),
    ];
  }

  Widget _repCard(Map<String, dynamic> rep, TeamData data) {
    final currency = data.currency;
    final target = rep['target'] as num?;
    final sales = rep['achieved'] as num;
    final last = rep['last_visit'] as Map?;
    final overdue = rep['overdue'] as num?;
    final pending = rep['in_flight_count'] as num? ?? 0;
    final change = changeOf(sales, rep['last_sales'] as num?);
    Widget fact(String label, num value, {bool warn = false}) => Expanded(
      child: Column(
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              formatMoney(value, 0),
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: warn ? AppColors.warning : AppColors.black,
              ),
            ),
          ),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.midGray, fontSize: 12),
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: AppColors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.field),
          side: const BorderSide(color: AppColors.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _open(rep, data),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: AppColors.accent.withValues(alpha: 0.12),
                      foregroundColor: AppColors.accentInk,
                      child: Text(
                        '${rep['label']}'.characters.firstOrNull ?? '',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${rep['label']}',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          if (last != null)
                            Text(
                              'آخر زيارة: ${lastVisit(last, _now(data))}',
                              style: const TextStyle(
                                color: AppColors.midGray,
                                fontSize: 12,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const Icon(
                      Icons.chevron_right_rounded,
                      color: AppColors.midGray,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'المبيعات: ${formatMoney(sales, 0)} $currency',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (change != null) Flexible(child: ChangeLabel(change)),
                  ],
                ),
                if (target != null && target > 0) ...[
                  const SizedBox(height: 6),
                  TargetBar(sales: sales, target: target, currency: currency),
                ],
                const Divider(height: 22, color: AppColors.line),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    fact('التحصيل', rep['collections'] as num),
                    fact(
                      overdue == null ? 'المديونية' : 'المتأخرات',
                      overdue ?? rep['debt'] as num,
                      warn: (overdue ?? 0) > 0,
                    ),
                    fact('الزيارات', rep['visit_count'] as num),
                  ],
                ),
                if (pending > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      'مستندات بانتظار الاعتماد: $pending',
                      style: const TextStyle(
                        color: AppColors.midGray,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// «اليوم 10:30 | محل السلام».
String lastVisit(Map<dynamic, dynamic> visit, DateTime now) {
  final at = DateTime.tryParse('${visit['at']}');
  if (at == null) return '-';
  final days = DateUtils.dateOnly(
    now,
  ).difference(DateUtils.dateOnly(at)).inDays;
  final when = switch (days) {
    0 => 'اليوم ${timeOf(visit['at'])}',
    1 => 'أمس ${timeOf(visit['at'])}',
    _ => '${at.day}/${at.month}/${at.year}',
  };
  final who = customerOf({'customer_name': visit['customer']});
  return who == '-' ? when : '$when | $who';
}
