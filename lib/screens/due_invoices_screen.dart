import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../utils/arabic_search.dart';
import '../utils/companies.dart';
import '../services/erp_service.dart';
import '../services/cache_service.dart';
import '../services/auth_service.dart';
import '../utils/erp_error_handling.dart';
import '../widgets/search_picker.dart';
import '../widgets/cached_at_banner.dart';
import 'payment_entry_screen.dart';
import 'document_detail_screen.dart';

String dueBucket(String? date, DateTime now) {
  final d = DateTime.tryParse(date ?? '');
  if (d == null) return 'بدون تاريخ';
  final days =
      DateUtils.dateOnly(d).difference(DateUtils.dateOnly(now)).inHours / 24;
  if (days < 0) return 'متأخر';
  if (days == 0) return 'اليوم';
  return days.round() <= 7 ? 'خلال أسبوع' : 'لاحقًا';
}

class DueInvoicesScreen extends StatefulWidget {
  const DueInvoicesScreen({super.key});
  @override
  State<DueInvoicesScreen> createState() => _DueInvoicesScreenState();
}

class _DueInvoicesScreenState extends State<DueInvoicesScreen> {
  List<Map<String, dynamic>> rows = [];
  bool loading = true;
  String search = '', bucket = 'الكل', area = '';
  DateTime? cached;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final res = await CacheService.getListCached(
        cacheDoctype: 'DueInvoices',
        cacheKey: Companies.key(
          'v2|${await AuthService.currentDomain()}|${await AuthService.currentUserId()}',
        ),
        fetch: () async => (await ErpService.callMethodList(
          '${ErpService.operations}due',
        )).map((x) => Map<String, dynamic>.from(x as Map)).toList(),
      );
      if (!mounted) return;
      rows = res.rows.toList()
        ..sort(
          (a, b) => (a['dueDate'] ?? '9999').toString().compareTo(
            (b['dueDate'] ?? '9999').toString(),
          ),
        );
      cached = res.fromCache ? res.cachedAt : null;
      if (!rows.any((r) => r['territory'] == area)) area = '';
    } catch (e) {
      if (mounted) error = handleErpError(context, e) ?? 'تعذر تحميل الفواتير';
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> collect(Map<String, dynamic> inv) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PaymentEntryScreen(
          presetCustomer: PickedRecord(
            name: inv['customer'],
            label: inv['customerLabel'],
          ),
          presetInvoice: inv['name'],
          presetTerm: inv['term'],
        ),
      ),
    );
    if (mounted) await load();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final filtered = rows
        .where(
          (r) =>
              (area.isEmpty || area == r['territory']) &&
              (bucket == 'الكل' || dueBucket(r['dueDate'], now) == bucket) &&
              arabicMatches(
                "${r['customerLabel']} ${r['name']} ${r['territory']}",
                search,
              ),
        )
        .toList();
    final totals = <String, num>{};
    for (final r in filtered) {
      final currency = r['currency'] as String;
      totals[currency] =
          (totals[currency] ?? 0) + (r['outstandingAmount'] as num);
    }
    final areas = rows
        .map((r) => r['territory'])
        .whereType<String>()
        .where((s) => s.isNotEmpty)
        .toSet();
    return Scaffold(
      appBar: AppBar(
        title: const Text('فواتير المستحقات'),
        actions: [
          IconButton(
            onPressed: loading ? null : load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                onChanged: (v) => setState(() => search = v),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'اسم العميل، الفاتورة أو المنطقة',
                ),
              ),
            ),
            if (areas.length > 1)
              DropdownButton<String>(
                value: area,
                items: [
                  const DropdownMenuItem(value: '', child: Text('كل المناطق')),
                  for (final a in areas)
                    DropdownMenuItem(value: a, child: Text(a)),
                ],
                onChanged: (v) => setState(() => area = v ?? ''),
              ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final b in [
                    'الكل',
                    'متأخر',
                    'اليوم',
                    'خلال أسبوع',
                    'لاحقًا',
                    'بدون تاريخ',
                  ])
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: ChoiceChip(
                        label: Text(b),
                        selected: bucket == b,
                        onSelected: (_) => setState(() => bucket = b),
                      ),
                    ),
                ],
              ),
            ),
            if (cached != null) CachedAtBanner(cachedAt: cached!),
            if (!loading && error == null)
              for (final item in totals.entries)
                ListTile(
                  title: const Text('إجمالي المعروض'),
                  trailing: Text(
                    '${item.value.toStringAsFixed(2)} ${item.key}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
            Expanded(
              child: loading
                  ? const Center(child: CircularProgressIndicator())
                  : error != null
                  ? Center(child: Text(error!))
                  : filtered.isEmpty
                  ? const Center(child: Text('لا توجد مستحقات مطابقة'))
                  : RefreshIndicator(
                      onRefresh: load,
                      child: ListView.builder(
                        physics: const AlwaysScrollableScrollPhysics(),
                        itemCount: filtered.length,
                        itemBuilder: (context, i) {
                          final r = filtered[i];
                          final date = DateTime.tryParse(r['dueDate'] ?? '');
                          final lateDays = date == null
                              ? 0
                              : (DateUtils.dateOnly(
                                          now,
                                        ).difference(date).inHours /
                                        24)
                                    .round();
                          return Card(
                            margin: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 5,
                            ),
                            child: ListTile(
                              onTap: r['summaryOnly'] == true
                                  ? null
                                  : () async {
                                      await context.push(
                                        documentDetailRoute(
                                          'Sales Invoice',
                                          r['name'],
                                        ),
                                      );
                                      if (mounted) await load();
                                    },
                              title: Text(r['customerLabel']),
                              isThreeLine: true,
                              subtitle: Text(
                                "${r['name']} • ${r['dueDate'] ?? 'بدون تاريخ'} ${r['term'] ?? ''}\n${(r['outstandingAmount'] as num).toStringAsFixed(2)} ${r['currency']}${lateDays > 0 ? ' • متأخرة $lateDays يوم' : ''}",
                              ),
                              trailing: TextButton(
                                onPressed: () => collect(r),
                                child: const Text('تحصيل'),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
