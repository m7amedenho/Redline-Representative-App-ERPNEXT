import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../utils/money.dart';
import '../widgets/document_attachments.dart';
import '../local_db/app_database.dart';
import '../local_db/sync_job_type.dart';
import '../services/auth_service.dart';
import '../services/cache_service.dart';
import '../services/erp_service.dart';
import '../services/print_service.dart';
import '../theme/app_theme.dart';
import '../utils/erp_error_handling.dart';
import '../utils/expense_export.dart';
import '../widgets/cached_at_banner.dart';

enum _Kind { personal, vehicle, all }

/// "مصروفاتي": the current employee's expense claims for a date range,
/// plus expenses still waiting on the phone to upload. Read scope comes
/// from the server's own Expense Claim permissions; the employee filter
/// only narrows the list to the rep's own claims.
class MyExpensesScreen extends StatefulWidget {
  const MyExpensesScreen({super.key});

  @override
  State<MyExpensesScreen> createState() => _MyExpensesScreenState();
}

class _MyExpensesScreenState extends State<MyExpensesScreen> {
  late DateTimeRange _range = _thisMonth();
  _Kind _kind = _Kind.personal;
  List<ExpenseRow> _server = const [];
  List<ExpenseRow> _queued = const [];
  DateTime? _cachedAt;
  bool _loading = true;
  bool _exporting = false;
  String? _error;

  static DateTimeRange _thisMonth() {
    final now = DateUtils.dateOnly(DateTime.now());
    return DateTimeRange(start: DateTime(now.year, now.month), end: now);
  }

  static String _day(DateTime d) => d.toIso8601String().substring(0, 10);

  String get _periodLabel => '${_day(_range.start)} - ${_day(_range.end)}';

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
    final queued = await _loadQueued();
    try {
      final employee = await ErpService.resolveCurrentEmployee();
      if (employee == null) {
        throw const ErpException(
          'لا يوجد موظف نشط مرتبط بحسابك، لا يمكن عرض المصروفات.',
          serverRejected: true,
        );
      }
      final domain = await AuthService.currentDomain();
      final result = await CacheService.getListCached(
        cacheDoctype: 'MyExpenses',
        cacheKey: '$domain|$employee|$_periodLabel',
        fetch: () => ErpService.getList(
          'Expense Claim',
          filters: [
            ['employee', '=', employee],
            ['docstatus', '!=', 2],
            [
              'posting_date',
              'between',
              [_day(_range.start), _day(_range.end)],
            ],
          ],
          fields: const [
            'name',
            'posting_date',
            'total_claimed_amount',
            'grand_total',
            'vehicle_log',
            'remark',
            'docstatus',
            'status',
            'expenses.expense_type as expense_type',
          ],
          orderBy: 'posting_date desc, creation desc',
          limit: 0,
        ),
      );
      if (!mounted) return;
      // A claim with several detail rows comes back once per row; keep
      // the first so totals are not double counted.
      final seen = <String>{};
      final rows = <ExpenseRow>[];
      for (final row in result.rows) {
        final name = row['name'] as String?;
        if (name != null && !seen.add(name)) continue;
        rows.add(ExpenseRow.fromClaim(row));
      }
      setState(() {
        _server = rows;
        _queued = queued;
        _cachedAt = result.fromCache ? result.cachedAt : null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      final message = handleErpError(context, e);
      setState(() {
        _queued = queued;
        _error = message;
        _loading = false;
      });
    }
  }

  Future<List<ExpenseRow>> _loadQueued() async {
    try {
      final db = AppDatabase.instance;
      final jobs =
          await (db.jobsOf(await AuthService.owners())
                ..where(
                  (t) => t.jobType.isIn([
                    SyncJobType.expenseClaimPersonalCreate.name,
                    SyncJobType.expenseClaimVehicleLogChain.name,
                  ]),
                )
                ..where((t) => t.status.isNotIn([SyncJobStatus.success.name]))
                ..orderBy([(t) => OrderingTerm.desc(t.id)]))
              .get();
      final start = _day(_range.start), end = _day(_range.end);
      return jobs
          .map((job) {
            final payload = jsonDecode(job.payload) as Map<String, dynamic>;
            final status = switch (job.status) {
              'failed' => 'مرفوض',
              'needsReview' => 'يحتاج مراجعة',
              _ => 'بانتظار الرفع',
            };
            return ExpenseRow.fromQueued(payload, status);
          })
          .where(
            (r) => r.date.compareTo(start) >= 0 && r.date.compareTo(end) <= 0,
          )
          .toList();
    } catch (_) {
      return const [];
    }
  }

  List<ExpenseRow> get _visible {
    bool keep(ExpenseRow r) => switch (_kind) {
      _Kind.personal => !r.isVehicle,
      _Kind.vehicle => r.isVehicle,
      _Kind.all => true,
    };
    return [..._queued.where(keep), ..._server.where(keep)];
  }

  String get _kindTitle => switch (_kind) {
    _Kind.personal => 'مصروفاتي الشخصية',
    _Kind.vehicle => 'مصروفات السيارة',
    _Kind.all => 'كل مصروفاتي',
  };

  Future<void> _pickRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateUtils.dateOnly(DateTime.now()),
      initialDateRange: _range,
      helpText: 'اختر الفترة',
      saveText: 'تم',
    );
    if (picked == null) return;
    setState(() => _range = picked);
    await _load();
  }

  Future<void> _export(String format) async {
    final rows = _visible;
    if (rows.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('لا توجد مصروفات في هذه الفترة للتصدير.')),
      );
      return;
    }
    setState(() => _exporting = true);
    final fileBase = 'مصروفاتي ${_day(_range.start)} - ${_day(_range.end)}';
    try {
      if (format == 'pdf') {
        final bytes = await PrintService.expenses(
          title: _kindTitle,
          start: _day(_range.start),
          end: _day(_range.end),
          rows: rows,
        );
        await Printing.sharePdf(bytes: bytes, filename: '$fileBase.pdf');
      } else {
        final dir = await getTemporaryDirectory();
        final file = File('${dir.path}/$fileBase.csv');
        await file.writeAsString(expensesToCsv(rows), flush: true);
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(file.path, mimeType: 'text/csv')],
            subject: '$_kindTitle ($_periodLabel)',
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تعذر تصدير الملف، حاول مرة أخرى.')),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _visible;
    final total = rows.fold<num>(0, (s, r) => s + r.amount);
    return Scaffold(
      backgroundColor: AppColors.lightGray,
      appBar: AppBar(
        title: const Text('مصروفاتي'),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'تصدير',
            enabled: !_exporting && !_loading,
            icon: _exporting
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.ios_share_rounded),
            onSelected: _export,
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'pdf',
                child: ListTile(
                  leading: Icon(Icons.picture_as_pdf_outlined),
                  title: Text('تصدير PDF'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem(
                value: 'csv',
                child: ListTile(
                  leading: Icon(Icons.table_chart_outlined),
                  title: Text('تصدير Excel (CSV)'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          await context.push('/expenses');
          if (mounted) await _load();
        },
        backgroundColor: AppColors.accent,
        foregroundColor: AppColors.on(AppColors.accent),
        icon: const Icon(Icons.add_rounded),
        label: const Text('مصروف جديد'),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
          children: [
            _summaryCard(total, rows.length),
            const SizedBox(height: 12),
            _filters(),
            if (_cachedAt != null) ...[
              const SizedBox(height: 8),
              CachedAtBanner(cachedAt: _cachedAt!),
            ],
            const SizedBox(height: 8),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(40),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              if (_error != null) _errorBox(_error!),
              if (rows.isEmpty && _error == null)
                const Padding(
                  padding: EdgeInsets.all(40),
                  child: Center(
                    child: Text(
                      'لا توجد مصروفات في هذه الفترة',
                      style: TextStyle(color: AppColors.midGray),
                    ),
                  ),
                ),
              for (final r in rows)
                GestureDetector(
                  onTap: r.reference == null
                      ? null
                      : () => _showAttachments(r.reference!),
                  child: _ExpenseTile(row: r),
                ),
            ],
          ],
        ),
      ),
    );
  }

  void _showAttachments(String claim) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.lightGray,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'مرفقات المصروف $claim',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            DocumentAttachments(doctype: 'Expense Claim', name: claim),
          ],
        ),
      ),
    ),
  );

  Widget _summaryCard(num total, int count) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.deep,
      borderRadius: BorderRadius.circular(AppRadius.card),
    ),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _kindTitle,
                style: TextStyle(
                  color: AppColors.white.withValues(alpha: 0.75),
                  fontSize: 12.5,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${formatMoney(total)} ج.م',
                style: const TextStyle(
                  color: AppColors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '$count مصروف · $_periodLabel',
                style: TextStyle(
                  color: AppColors.white.withValues(alpha: 0.6),
                  fontSize: 11.5,
                ),
              ),
            ],
          ),
        ),
        Material(
          color: AppColors.accent,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: _pickRange,
            child: const Padding(
              padding: EdgeInsets.all(12),
              child: Icon(Icons.date_range_rounded, color: AppColors.white),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _filters() => Wrap(
    spacing: 8,
    children: [
      for (final k in _Kind.values)
        ChoiceChip(
          label: Text(switch (k) {
            _Kind.personal => 'شخصية',
            _Kind.vehicle => 'السيارة',
            _Kind.all => 'الكل',
          }),
          selected: _kind == k,
          selectedColor: AppColors.accent.withValues(alpha: 0.12),
          onSelected: (_) => setState(() => _kind = k),
        ),
    ],
  );

  Widget _errorBox(String message) => Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: AppColors.danger.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Row(
      children: [
        const Icon(Icons.cloud_off_rounded, color: AppColors.danger, size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(message, style: const TextStyle(fontSize: 13))),
      ],
    ),
  );
}

class _ExpenseTile extends StatelessWidget {
  const _ExpenseTile({required this.row});

  final ExpenseRow row;

  @override
  Widget build(BuildContext context) {
    final statusColor = row.pending
        ? (row.status == 'مرفوض' ? AppColors.danger : const Color(0xFFB7791F))
        : AppColors.success;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: AppColors.accent.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Icon(
              row.isVehicle
                  ? Icons.directions_car_outlined
                  : Icons.receipt_long_outlined,
              color: AppColors.accent,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  row.type,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    row.date,
                    if (row.vehicle != null) row.vehicle!,
                    if (row.note != null && row.note!.isNotEmpty) row.note!,
                  ].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.midGray,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${formatMoney(row.amount)} ج.م',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  row.status,
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
