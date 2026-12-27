import 'package:flutter/material.dart';

import '../services/erp_service.dart';
import '../theme/app_theme.dart';
import '../utils/erp_error_handling.dart';
import '../widgets/activity_report.dart';
import '../widgets/loading_indicator.dart';

class _RepSummary {
  const _RepSummary({
    required this.salesPerson,
    required this.label,
    required this.achieved,
    required this.target,
    required this.inFlightCount,
    required this.collections,
    required this.expenses,
    required this.debt,
    required this.visitCount,
  });

  final String salesPerson;
  final String label;
  final num achieved;
  final num? target;
  final int inFlightCount;
  final num collections;
  final num expenses;
  final num debt;
  final int visitCount;
}

/// معايير الترتيب — معروضة جنب بعض (مش رقم نهائي واحد يجمعهم) بقرار
/// صريح من المستخدم: "معايير منفصلة، أحكم أنا بنفسي مين الأفضل عمومًا".
enum _SortMetric { sales, collections, expenses, debt, visits }

/// Server-authorized team totals; errors are never represented as zero.
class TeamDashboardScreen extends StatefulWidget {
  const TeamDashboardScreen({super.key});

  @override
  State<TeamDashboardScreen> createState() => _TeamDashboardScreenState();
}

class _TeamDashboardScreenState extends State<TeamDashboardScreen> {
  bool _loading = true;
  String? _error;
  List<_RepSummary> _reps = [];
  num _regionAchieved = 0;
  num _regionExpenses = 0;
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  String _query = '';
  String _currency = '';
  _SortMetric _sortMetric = _SortMetric.sales;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await ErpService.callMethod(
        '/api/method/red_app.mobile_team.dashboard',
        params: {
          'month':
              '${_month.year}-${_month.month.toString().padLeft(2, '0')}-01',
        },
      );
      final summaries = (data['reps'] as List)
          .map(
            (r) => _RepSummary(
              salesPerson: r['sales_person'] as String,
              label: r['label'] as String,
              achieved: r['achieved'] as num,
              target: r['target'] as num?,
              expenses: r['expenses'] as num,
              collections: r['collections'] as num,
              debt: r['debt'] as num,
              visitCount: (r['visit_count'] as num).toInt(),
              inFlightCount: (r['in_flight_count'] as num).toInt(),
            ),
          )
          .toList();
      _sortSummaries(summaries);
      if (!mounted) return;
      setState(() {
        _reps = summaries;
        _regionAchieved = data['region_achieved'] as num;
        _regionExpenses = data['region_expenses'] as num;
        _currency = data['currency'] as String;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = handleErpError(context, e) ?? 'تعذر تحميل بيانات الفريق';
      });
    }
  }

  void _sortSummaries(List<_RepSummary> summaries) {
    switch (_sortMetric) {
      case _SortMetric.sales:
        summaries.sort((a, b) => b.achieved.compareTo(a.achieved));
        break;
      case _SortMetric.collections:
        summaries.sort((a, b) => b.collections.compareTo(a.collections));
        break;
      case _SortMetric.expenses:
        // الأقل مصروفات هو الأفضل هنا — ترتيب تصاعدي.
        summaries.sort((a, b) => a.expenses.compareTo(b.expenses));
        break;
      case _SortMetric.debt:
        // الأقل مديونية على عملائه هو الأفضل — ترتيب تصاعدي.
        summaries.sort((a, b) => a.debt.compareTo(b.debt));
        break;
      case _SortMetric.visits:
        summaries.sort((a, b) => b.visitCount.compareTo(a.visitCount));
        break;
    }
  }

  void _changeSortMetric(_SortMetric metric) {
    setState(() {
      _sortMetric = metric;
      _sortSummaries(_reps);
    });
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: AppColors.lightGray,
        appBar: AppBar(
          title: const Text('لوحة فريقي'),
          bottom: TabBar(
            labelColor: AppColors.black,
            indicatorColor: AppColors.accent,
            tabs: const [
              Tab(text: 'أداء الفريق'),
              Tab(text: 'الزيارات وخط السير'),
            ],
          ),
        ),
        body: SafeArea(
          child: TabBarView(
            children: [_buildPerformance(), const ActivityReport(mine: false)],
          ),
        ),
      ),
    );
  }

  Widget _buildPerformance() {
    return _loading
        ? const LoadingIndicator()
        : _error != null
        ? Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                _error!,
                style: const TextStyle(color: AppColors.danger),
                textAlign: TextAlign.center,
              ),
            ),
          )
        : RefreshIndicator(
            color: AppColors.accent,
            onRefresh: _load,
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Row(
                  children: [
                    IconButton(
                      tooltip: 'الشهر السابق',
                      icon: const Icon(Icons.chevron_right),
                      onPressed: () {
                        _month = DateTime(_month.year, _month.month - 1);
                        _load();
                      },
                    ),
                    Expanded(
                      child: Text(
                        'شهر ${_month.month} / ${_month.year}',
                        textAlign: TextAlign.center,
                      ),
                    ),
                    IconButton(
                      tooltip: 'الشهر التالي',
                      icon: const Icon(Icons.chevron_left),
                      onPressed: () {
                        _month = DateTime(_month.year, _month.month + 1);
                        _load();
                      },
                    ),
                  ],
                ),
                const Text(
                  'المبيعات والمصروفات والتحصيل والزيارات للشهر المحدد؛ المديونية الحالية لكل عملاء المندوب.',
                  style: TextStyle(fontSize: 12, color: AppColors.midGray),
                ),
                const SizedBox(height: 12),
                _buildRegionSummaryCard(),
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'المندوبين',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _buildSortSelector(),
                const SizedBox(height: 12),
                TextField(
                  onChanged: (v) =>
                      setState(() => _query = v.trim().toLowerCase()),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'ابحث باسم المندوب',
                  ),
                ),
                const SizedBox(height: 12),
                ..._reps
                    .where((r) => r.label.toLowerCase().contains(_query))
                    .map(_buildRepCard),
              ],
            ),
          );
  }

  Widget _buildSortSelector() {
    const options = [
      (_SortMetric.sales, 'الأعلى مبيعات'),
      (_SortMetric.collections, 'الأعلى تحصيل'),
      (_SortMetric.expenses, 'الأقل مصروفات'),
      (_SortMetric.debt, 'الأقل مديونية'),
      (_SortMetric.visits, 'الأكثر زيارات'),
    ];
    return SizedBox(
      height: 34,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: options.length,
        separatorBuilder: (context, i) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final (metric, label) = options[i];
          final selected = _sortMetric == metric;
          return ChoiceChip(
            label: Text(label, style: const TextStyle(fontSize: 12)),
            selected: selected,
            selectedColor: AppColors.accent,
            labelStyle: TextStyle(
              color: selected ? AppColors.white : AppColors.black,
              fontWeight: FontWeight.w700,
            ),
            onSelected: (_) => _changeSortMetric(metric),
          );
        },
      ),
    );
  }

  Widget _buildRegionSummaryCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'مبيعات المنطقة هذا الشهر',
                  style: TextStyle(color: AppColors.midGray, fontSize: 12),
                ),
                const SizedBox(height: 4),
                Text(
                  '${_regionAchieved.toStringAsFixed(0)} $_currency',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
              ],
            ),
          ),
          Container(width: 1, height: 32, color: AppColors.lightGray),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'مصروفات المنطقة هذا الشهر',
                  style: TextStyle(color: AppColors.midGray, fontSize: 12),
                ),
                const SizedBox(height: 4),
                Text(
                  '${_regionExpenses.toStringAsFixed(0)} $_currency',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                    color: AppColors.accent,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRepCard(_RepSummary rep) {
    final target = rep.target;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  rep.label,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                  ),
                ),
              ),
              if (rep.inFlightCount > 0)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.lightGray,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '${rep.inFlightCount} قيد التنفيذ',
                    style: const TextStyle(
                      fontSize: 10.5,
                      color: AppColors.midGray,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            target != null
                ? '${rep.achieved.toStringAsFixed(0)} / ${target.toStringAsFixed(0)} $_currency'
                : '${rep.achieved.toStringAsFixed(0)} $_currency (لا يوجد هدف محدد)',
            style: const TextStyle(color: AppColors.midGray, fontSize: 12),
          ),
          if (target != null && target > 0) ...[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: (rep.achieved / target).clamp(0, 1),
                minHeight: 6,
                backgroundColor: AppColors.lightGray,
                color: rep.achieved >= target
                    ? AppColors.success
                    : AppColors.accent,
              ),
            ),
          ],
          const SizedBox(height: 12),
          const Divider(height: 1),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _kpiTile(
                  'تحصيل الشهر',
                  '${rep.collections.toStringAsFixed(0)} $_currency',
                  AppColors.success,
                ),
              ),
              Expanded(
                child: _kpiTile(
                  'مصروفات الشهر',
                  '${rep.expenses.toStringAsFixed(0)} $_currency',
                  AppColors.accent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _kpiTile(
                  'مديونية عملائه',
                  '${rep.debt.toStringAsFixed(0)} $_currency',
                  AppColors.black,
                ),
              ),
              Expanded(
                child: _kpiTile(
                  'زيارات الشهر',
                  '${rep.visitCount}',
                  AppColors.black,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _kpiTile(String label, String value, Color valueColor) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(color: AppColors.midGray, fontSize: 10.5),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 13,
            color: valueColor,
          ),
        ),
      ],
    );
  }
}
