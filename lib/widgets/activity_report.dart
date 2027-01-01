import 'dart:io';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../utils/money.dart';
import '../local_db/app_database.dart';
import '../local_db/sync_job_type.dart';
import '../services/auth_service.dart';
import '../services/print_service.dart';
import '../theme/app_theme.dart';
import '../utils/activity_report.dart';
import '../utils/erp_error_handling.dart';
import 'cached_at_banner.dart';
import 'customer_card_sheet.dart';
import 'visit_map.dart';

enum _Period {
  today('اليوم'),
  yesterday('أمس'),
  week('آخر 7 أيام'),
  month('الشهر الحالي'),
  custom('فترة');

  const _Period(this.label);
  final String label;
}

/// Visits, route, receipts and sales for a period, loaded from the server.
/// With [mine] it is the user's own work only; without it, whatever the
/// server says the user manages, all together or one rep at a time.
class ActivityReport extends StatefulWidget {
  const ActivityReport({super.key, required this.mine, this.rep});

  final bool mine;

  /// The one to start with.
  final String? rep;

  @override
  State<ActivityReport> createState() => ActivityReportState();
}

class ActivityReportState extends State<ActivityReport>
    with AutomaticKeepAliveClientMixin {
  _Period _period = _Period.today;
  DateTimeRange? _customRange;
  late String? _rep = widget.rep;
  ActivityData? _data;
  DateTime? _cachedAt;
  int _waiting = 0;
  bool _exporting = false;
  String? _error;
  int _request = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    reload();
  }

  DateTimeRange get _range {
    final today = DateUtils.dateOnly(DateTime.now());
    DateTimeRange back(int from, int to) => DateTimeRange(
      start: DateUtils.addDaysToDate(today, -from),
      end: DateUtils.addDaysToDate(today, -to),
    );
    return switch (_period) {
      _Period.today => back(0, 0),
      _Period.yesterday => back(1, 1),
      _Period.week => back(6, 0),
      _Period.month => DateTimeRange(
        start: DateTime(today.year, today.month),
        end: today,
      ),
      _Period.custom => _customRange!,
    };
  }

  Future<void> reload() async {
    final request = ++_request;
    final range = _range;
    final rep = _rep;
    final waiting = widget.mine ? await _waitingVisits() : 0;
    try {
      final result = await ActivityApi.saved(
        from: range.start,
        to: range.end,
        mine: widget.mine,
        rep: rep,
      );
      if (!mounted || request != _request) return;
      setState(() {
        _data = ActivityData(result.rows.first);
        _cachedAt = result.fromCache ? result.cachedAt : null;
        _waiting = waiting;
        _error = null;
      });
    } catch (e) {
      if (!mounted || request != _request) return;
      final message = handleErpError(context, e);
      if (message == null) return;
      setState(() {
        _waiting = waiting;
        _error = message;
      });
    }
  }

  /// Visits saved on the phone that the server does not know about yet.
  static Future<int> _waitingVisits() async {
    try {
      final db = AppDatabase.instance;
      final jobs =
          await (db.jobsOf(await AuthService.owners())
                ..where(
                  (t) => t.jobType.equals(SyncJobType.customerVisitCreate.name),
                )
                ..where((t) => t.status.isNotIn([SyncJobStatus.success.name])))
              .get();
      return jobs.length;
    } catch (_) {
      return 0;
    }
  }

  void _change(VoidCallback change) {
    setState(() {
      change();
      _data = null;
      _error = null;
    });
    reload();
  }

  Future<void> _selectPeriod(_Period period) async {
    if (period != _Period.custom) return _change(() => _period = period);
    final now = DateUtils.dateOnly(DateTime.now());
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: now,
      initialDateRange: _range,
      helpText: 'اختر اليوم أو الفترة',
      saveText: 'تم',
    );
    if (picked == null || !mounted) return;
    _change(() {
      _customRange = picked;
      _period = period;
    });
  }

  Future<void> _export(ActivityData data, ReportFile format) async {
    setState(() => _exporting = true);
    final from = data.json['from_date'], to = data.json['to_date'];
    final who = data.reps.length == 1
        ? data.reps.single['label']
        : 'جميع المندوبين';
    final title = '${format.title} - $who';
    final file = '$title $from - $to';
    try {
      if (format.pdf) {
        final bytes = await PrintService.activity(
          title: title,
          start: '$from',
          end: '$to',
          data: data,
          visitsOnly: format.visitsOnly,
        );
        await Printing.sharePdf(bytes: bytes, filename: '$file.pdf');
      } else {
        final dir = await getTemporaryDirectory();
        final csv = File('${dir.path}/$file.csv');
        await csv.writeAsString(
          format.visitsOnly ? visitCsv(data) : activityCsv(data),
          flush: true,
        );
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(csv.path, mimeType: 'text/csv')],
            subject: file,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تعذر تصدير التقرير، حاول مرة أخرى.')),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final data = _data;
    return RefreshIndicator(
      color: AppColors.accent,
      onRefresh: reload,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          Wrap(
            spacing: 6,
            children: [
              for (final p in _Period.values)
                ChoiceChip(
                  label: Text(p.label),
                  selected: p == _period,
                  selectedColor: AppColors.accent.withValues(alpha: 0.14),
                  onSelected: (_) => _selectPeriod(p),
                ),
            ],
          ),
          if (_waiting > 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                '$_waiting زيارة محفوظة على الهاتف ولم تُرفع بعد، وهي غير محسوبة هنا.',
                style: const TextStyle(color: AppColors.danger, fontSize: 12.5),
              ),
            ),
          if (_cachedAt != null) CachedAtBanner(cachedAt: _cachedAt!),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Text(
                    _error!,
                    style: const TextStyle(color: AppColors.danger),
                    textAlign: TextAlign.center,
                  ),
                  TextButton(
                    onPressed: () => _change(() {}),
                    child: const Text('حاول مرة أخرى'),
                  ),
                ],
              ),
            )
          else if (data == null)
            const Padding(
              padding: EdgeInsets.all(48),
              child: Center(child: CircularProgressIndicator()),
            )
          else
            ActivityView(
              key: ValueKey(data),
              data: data,
              rep: _rep,
              onRep: widget.mine || data.choices.length < 2
                  ? null
                  : (rep) => _change(() => _rep = rep),
              onExport: _exporting ? null : (format) => _export(data, format),
            ),
        ],
      ),
    );
  }
}

/// What can be taken out of the report, and in which form.
enum ReportFile {
  visitsPdf('تفاصيل الزيارات (PDF)', pdf: true, visitsOnly: true),
  visitsCsv('تفاصيل الزيارات (Excel)', pdf: false, visitsOnly: true),
  allPdf('الحركة الكاملة (PDF)', pdf: true, visitsOnly: false),
  allCsv('الحركة الكاملة (Excel)', pdf: false, visitsOnly: false);

  const ReportFile(this.label, {required this.pdf, required this.visitsOnly});
  final String label;
  final bool pdf, visitsOnly;

  String get title =>
      visitsOnly ? 'تقرير الزيارات التفصيلي' : 'تقرير الزيارات والمبيعات';
}

enum _Section { visits, collections, sales, reps }

/// The loaded report itself.
class ActivityView extends StatefulWidget {
  const ActivityView({
    super.key,
    required this.data,
    this.rep,
    this.onRep,
    this.onExport,
    this.showTiles = true,
  });

  final ActivityData data;
  final String? rep;
  final void Function(String? rep)? onRep;
  final void Function(ReportFile format)? onExport;
  final bool showTiles;

  @override
  State<ActivityView> createState() => _ActivityViewState();
}

class _ActivityViewState extends State<ActivityView> {
  _Section _section = _Section.visits;
  String? _type;

  ActivityData get data => widget.data;

  void _openVisit(BuildContext context, Map<String, dynamic> visit) {
    if (isNewCustomer(visit)) {
      context.push(
        '/document/${Uri.encodeComponent('Customer Visit')}'
        '/${Uri.encodeComponent(visit['name'] as String)}',
      );
      return;
    }
    showCustomerCard(
      context,
      customer: visit['customer'] as String,
      label: customerOf(visit),
      visit: visit,
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasPoints = data.visits.any((v) => pointOf(v) != null);
    final sections = {
      _Section.visits: 'الزيارات (${data.visits.length})',
      _Section.collections: 'التحصيلات (${data.collections.length})',
      _Section.sales: 'المبيعات (${data.sales.length})',
      if (data.reps.length > 1) _Section.reps: 'المندوبون',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: widget.onRep == null
                  ? const SizedBox.shrink()
                  : DropdownButtonFormField<String?>(
                      initialValue: widget.rep,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'المندوب'),
                      items: [
                        const DropdownMenuItem(child: Text('جميع المندوبين')),
                        for (final r in data.choices)
                          DropdownMenuItem(
                            value: r['name'] as String,
                            child: Text(
                              r['label'] as String,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: widget.onRep,
                    ),
            ),
            PopupMenuButton<ReportFile>(
              tooltip: 'إخراج التقرير',
              enabled: widget.onExport != null,
              icon: const Icon(Icons.ios_share_rounded),
              onSelected: widget.onExport,
              itemBuilder: (_) => [
                for (final f in ReportFile.values)
                  PopupMenuItem(value: f, child: Text(f.label)),
              ],
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (data.truncated)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
              'الفترة كبيرة، والمعروض جزء منها فقط. اختر فترة أقصر أو مندوب واحد.',
              style: TextStyle(color: AppColors.danger, fontSize: 12.5),
            ),
          ),
        LayoutBuilder(
          builder: (context, box) {
            final width = (box.maxWidth - 16) / 3;
            Widget tile(String label, String value) => Container(
              width: width,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.white,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      color: AppColors.midGray,
                      fontSize: 11,
                    ),
                  ),
                  FittedBox(
                    child: Text(
                      value,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            );
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                tile('إجمالي الزيارات', '${data.visits.length}'),
                tile('عملاء تمت زيارتهم', '${data.customers}'),
                tile('التحصيلات', formatMoney(data.total('collections'), 0)),
                tile('المبيعات', formatMoney(data.total('sales'), 0)),
                for (final t in data.visitTypes)
                  tile('زيارات $t', '${data.ofType(t)}'),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        if (hasPoints)
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.card),
            child: SizedBox(
              height: 230,
              child: Stack(
                children: [
                  VisitMap(
                    data: data,
                    interactive: false,
                    showTiles: widget.showTiles,
                    styleButton: false,
                  ),
                  // The small map would fight the page over scrolling, so a
                  // tap anywhere on it opens the full one.
                  Positioned.fill(
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => VisitMapScreen(
                              data: data,
                              title: 'خط السير على الخريطة',
                              onVisit: _openVisit,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const PositionedDirectional(
                    top: 8,
                    end: 8,
                    child: IgnorePointer(
                      child: Chip(
                        visualDensity: VisualDensity.compact,
                        avatar: Icon(Icons.open_in_full_rounded, size: 14),
                        label: Text('افتح الخريطة'),
                      ),
                    ),
                  ),
                  const Positioned(bottom: 8, left: 8, child: MapStyleButton()),
                ],
              ),
            ),
          ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          children: [
            for (final s in sections.entries)
              ChoiceChip(
                label: Text(s.value),
                selected: _section == s.key,
                selectedColor: AppColors.accent.withValues(alpha: 0.14),
                onSelected: (_) => setState(() => _section = s.key),
              ),
          ],
        ),
        const SizedBox(height: 6),
        ...switch (_section) {
          _Section.visits => _visits(),
          _Section.collections => _documents(data.collections),
          _Section.sales => _documents(data.sales),
          _Section.reps => [for (final r in data.reps) _repCard(r)],
        },
      ],
    );
  }

  Widget _empty(String text) => Padding(
    padding: const EdgeInsets.all(28),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: const TextStyle(color: AppColors.midGray),
    ),
  );

  Widget _card({
    required Widget leading,
    required String title,
    required List<String> lines,
    String? trailing,
    VoidCallback? onTap,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Material(
      color: AppColors.white,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: leading,
        title: Text(
          title,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
        ),
        subtitle: Text(
          lines.where((l) => l.trim().isNotEmpty).join('\n'),
          style: const TextStyle(color: AppColors.midGray, fontSize: 12),
        ),
        trailing: trailing == null
            ? null
            : Text(
                trailing,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 13.5,
                ),
              ),
        onTap: onTap,
      ),
    ),
  );

  List<Widget> _visits() {
    if (data.visits.isEmpty) return [_empty('لا توجد زيارات في هذه الفترة')];
    final types = data.visitTypes.where((t) => data.ofType(t) > 0).toList();
    final widgets = <Widget>[
      if (types.length > 1)
        Wrap(
          spacing: 6,
          children: [
            for (final t in [null, ...types])
              FilterChip(
                label: Text(t ?? 'كل الأنواع'),
                selected: _type == t,
                onSelected: (_) => setState(() => _type = t),
              ),
          ],
        ),
    ];
    final many = data.reps.length > 1;
    for (final rep in data.reps) {
      final own = data.visits
          .where((v) => v['sales_person'] == rep['name'])
          .toList();
      if (own.isEmpty) continue;
      if (many) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 5,
                  backgroundColor: repColor(data, rep['name']),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${rep['label']} (${own.length})',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
        );
      }
      final cards = <Widget>[];
      for (final v in own) {
        if (_type != null && !visitTypesOf(v['visit_type']).contains(_type)) {
          continue;
        }
        cards.add(
          _card(
            leading: CircleAvatar(
              radius: 15,
              backgroundColor: repColor(data, rep['name']),
              foregroundColor: AppColors.white,
              child: Text(
                '${data.order[v['name']]}',
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
            title: customerOf(v),
            lines: [
              '${data.oneDay ? '' : '${dayOf(v['visit_datetime'])}  '}'
                  '${timeOf(v['visit_datetime'])} · ${v['visit_type']}',
              joinDetails([v['territory'], v['phone']]),
              if (data.before[v['name']] case final last?) _from(last, v),
              for (final r in data.receiptsOf(v)) 'تحصيل: ${receiptLabel(r)}',
              '${v['notes'] ?? ''}',
            ],
            onTap: () => _openVisit(context, v),
          ),
        );
      }
      // A day reads as a journey, first stop first; a longer period reads
      // newest first.
      widgets.addAll(data.oneDay ? cards : cards.reversed);
    }
    return widgets;
  }

  /// Where the rep came from: the stop before, on the same day.
  String _from(Map<String, dynamic> before, Map<String, dynamic> visit) {
    final from = 'قادم من: ${customerOf(before)}';
    final km = data.kmFromLast(visit);
    if (km == null) return from;
    return '$from (حوالي ${km.toStringAsFixed(1)} كم خط مستقيم)';
  }

  List<Widget> _documents(List<Map<String, dynamic>> rows) {
    if (rows.isEmpty) return [_empty('لا يوجد شيء مسجل في هذه الفترة')];
    return [
      for (final row in rows.reversed)
        _card(
          leading: Icon(
            identical(rows, data.sales)
                ? Icons.receipt_long_outlined
                : Icons.payments_outlined,
            color: repColor(data, row['sales_person']),
          ),
          title: customerOf(row),
          lines: [
            [
              dayOf(row['posting_date']),
              if (data.reps.length > 1) data.repLabel(row['sales_person']),
              if (row['is_return'] == 1) 'مرتجع',
            ].join(' · '),
            [
              ?row['mode_of_payment'],
              if ('${row['receipt_number'] ?? ''}'.isNotEmpty)
                'إيصال ${row['receipt_number']}',
              row['name'],
            ].join(' · '),
            if (row['pending'] == true)
              'لم تُعتمد بعد، ولا تدخل في الإجمالي${row['state'] == null ? '' : ' (${row['state']})'}',
          ],
          trailing: money(row['amount'] as num),
          onTap: () => showCustomerCard(
            context,
            customer: row['customer'] as String,
            label: customerOf(row),
          ),
        ),
    ];
  }

  Widget _repCard(Map<String, dynamic> rep) {
    final types = rep['types'] as Map;
    return _card(
      leading: CircleAvatar(
        radius: 8,
        backgroundColor: repColor(data, rep['name']),
      ),
      title: rep['label'] as String,
      lines: [
        '${rep['visits']} زيارة · ${rep['customers']} عميل',
        [for (final t in data.visitTypes) '$t ${types[t] ?? 0}'].join(' · '),
        'تحصيلات ${money(rep['collections'] as num)} · مبيعات ${money(rep['sales'] as num)}',
      ],
      onTap: widget.onRep == null
          ? null
          : () => widget.onRep!(rep['name'] as String),
    );
  }
}
