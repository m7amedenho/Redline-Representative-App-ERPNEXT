import 'package:flutter/material.dart';

import '../services/cache_service.dart';
import '../theme/app_theme.dart';
import '../utils/activity_report.dart';
import '../utils/erp_error_handling.dart';
import 'cached_at_banner.dart';
import 'customer_card_sheet.dart';
import 'team_parts.dart';

/// Customers never visited or overdue, each under the rep responsible. The
/// server sends a rep their own customers and a manager those of the team.
class DueVisitsTab extends StatefulWidget {
  const DueVisitsTab({super.key, required this.onLogVisit});

  final void Function(String customer, String label) onLogVisit;

  @override
  State<DueVisitsTab> createState() => DueVisitsTabState();
}

class DueVisitsTabState extends State<DueVisitsTab>
    with AutomaticKeepAliveClientMixin {
  CachedListResult? _result;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    try {
      final result = await ActivityApi.savedDueVisits();
      if (!mounted) return;
      setState(() {
        _result = result;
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
    super.build(context);
    final result = _result;
    if (_error == null && result == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return RefreshIndicator(
      color: AppColors.accent,
      onRefresh: reload,
      child: _error != null
          ? ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Text(
                  _error!,
                  style: const TextStyle(color: AppColors.danger),
                  textAlign: TextAlign.center,
                ),
              ],
            )
          : DueVisitsList(
              groups: result!.rows,
              savedAt: result.fromCache ? result.cachedAt : null,
              onLogVisit: widget.onLogVisit,
            ),
    );
  }
}

class DueVisitsList extends StatefulWidget {
  const DueVisitsList({
    super.key,
    required this.groups,
    required this.onLogVisit,
    this.savedAt,
  });

  final List<Map<String, dynamic>> groups;
  final DateTime? savedAt;
  final void Function(String customer, String label) onLogVisit;

  @override
  State<DueVisitsList> createState() => _DueVisitsListState();
}

class _DueVisitsListState extends State<DueVisitsList> {
  String? _rep;

  /// null: all, true: never visited, false: visited but overdue.
  bool? _never;

  @override
  Widget build(BuildContext context) {
    final groups = widget.groups;
    final rep = groups.any((g) => g['name'] == _rep) ? _rep : null;
    // Headers and customers in one flat list, built as they scroll in.
    final rows = <Object>[];
    for (final group in groups) {
      if (rep != null && group['name'] != rep) continue;
      final customers = (group['customers'] as List)
          .cast<Map<String, dynamic>>()
          .where((c) => _never == null || (c['days'] == null) == _never)
          .toList();
      if (customers.isEmpty) continue;
      if (groups.length > 1) {
        rows.add('${group['label']} (${customers.length} عميل)');
      }
      rows.addAll(customers);
    }
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      itemCount: rows.length + 1,
      itemBuilder: (context, i) {
        if (i == 0) return _filters(groups, rep, rows.isEmpty);
        final row = rows[i - 1];
        return row is String
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  row,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              )
            : _customer(row as Map<String, dynamic>);
      },
    );
  }

  Widget _filters(List<Map<String, dynamic>> groups, String? rep, bool empty) {
    int count(bool? never) => [
      for (final g in groups)
        if (rep == null || g['name'] == rep)
          for (final c in g['customers'] as List)
            if (never == null || ((c as Map)['days'] == null) == never) c,
    ].length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.savedAt != null) CachedAtBanner(cachedAt: widget.savedAt!),
        if (groups.length > 1)
          DropdownButtonFormField<String?>(
            initialValue: rep,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'المندوب'),
            items: [
              const DropdownMenuItem(child: Text('جميع المندوبين')),
              for (final g in groups)
                DropdownMenuItem(
                  value: g['name'] as String,
                  child: Text(
                    '${g['label']} (${(g['customers'] as List).length})',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (value) => setState(() => _rep = value),
          ),
        const SizedBox(height: 10),
        PillBar<bool?>(
          options: [
            (null, 'الكل (${count(null)})'),
            (true, 'لم تتم زيارتهم (${count(true)})'),
            (false, 'متأخرون (${count(false)})'),
          ],
          selected: _never,
          onSelected: (value) => setState(() => _never = value),
        ),
        const SizedBox(height: 6),
        if (empty)
          const Padding(
            padding: EdgeInsets.all(28),
            child: Text(
              'لا يوجد عملاء هنا',
              style: TextStyle(color: AppColors.midGray),
              textAlign: TextAlign.center,
            ),
          ),
      ],
    );
  }

  Widget _customer(Map<String, dynamic> c) {
    final name = c['name'] as String, label = c['label'] as String;
    final days = c['days'];
    final place = '${c['territory'] ?? ''}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppColors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.field),
          side: const BorderSide(color: AppColors.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          contentPadding: const EdgeInsetsDirectional.fromSTEB(14, 6, 8, 6),
          title: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (place.isNotEmpty)
                Text(
                  place,
                  style: const TextStyle(
                    color: AppColors.midGray,
                    fontSize: 12.5,
                  ),
                ),
              const SizedBox(height: 3),
              Text(
                days == null
                    ? 'لم تُسجَّل له زيارة من قبل'
                    : 'آخر زيارة منذ $days يوم',
                style: TextStyle(
                  color: days == null ? AppColors.midGray : AppColors.warning,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          trailing: IconButton.outlined(
            tooltip: 'تسجيل زيارة',
            color: AppColors.accentInk,
            icon: const Icon(Icons.add_location_alt_outlined),
            onPressed: () => widget.onLogVisit(name, label),
          ),
          onTap: () => showCustomerCard(
            context,
            customer: name,
            label: label,
            onLogVisit: () => widget.onLogVisit(name, label),
          ),
        ),
      ),
    );
  }
}
