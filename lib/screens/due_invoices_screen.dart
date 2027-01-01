import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../utils/money.dart';
import '../utils/arabic_search.dart';
import '../utils/companies.dart';
import '../utils/phone.dart';
import '../services/calendar_service.dart';
import '../services/erp_service.dart';
import '../services/cache_service.dart';
import '../services/auth_service.dart';
import '../utils/erp_error_handling.dart';
import '../widgets/search_picker.dart';
import '../widgets/cached_at_banner.dart';
import '../widgets/contact_buttons.dart';
import '../widgets/reminder_sheet.dart';
import '../theme/app_theme.dart';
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

String _days(int days) => switch (days) {
  1 => 'يوم واحد',
  2 => 'يومين',
  <= 10 => '$days أيام',
  _ => '$days يومًا',
};

/// How far the due date is, and how urgent that looks.
({String label, Color color}) dueStatus(String? date, DateTime now) {
  final due = DateTime.tryParse(date ?? '');
  if (due == null) return (label: 'بدون تاريخ', color: AppColors.midGray);
  // Over a change to summer time a day is not 24 hours.
  final days =
      (DateUtils.dateOnly(due).difference(DateUtils.dateOnly(now)).inHours / 24)
          .round();
  if (days < 0) {
    return (label: 'متأخرة ${_days(-days)}', color: AppColors.danger);
  }
  if (days == 0) return (label: 'تستحق اليوم', color: AppColors.warning);
  if (days == 1) return (label: 'تستحق غدًا', color: AppColors.warning);
  return (
    label: 'بعد ${_days(days)}',
    color: days <= 7 ? AppColors.warning : AppColors.midGray,
  );
}

class DueInvoicesScreen extends StatefulWidget {
  const DueInvoicesScreen({super.key});
  @override
  State<DueInvoicesScreen> createState() => _DueInvoicesScreenState();
}

class _DueInvoicesScreenState extends State<DueInvoicesScreen> {
  List<Map<String, dynamic>> rows = [];
  Map<String, List<String>> phones = {};
  bool loading = true;

  /// Null until it is known whether the dates go into the calendar.
  bool? inCalendar;
  String search = '', bucket = 'الكل', area = '';
  DateTime? cached;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
    _readCalendar();
  }

  Future<void> _readCalendar() async {
    final saved = await CalendarService.reminders();
    if (mounted) setState(() => inCalendar = saved.auto);
  }

  Future<void> _chooseReminders() async {
    await showReminderSheet(context);
    await _readCalendar();
  }

  /// The dates reach the calendar only once the user asks for it.
  Widget _offerCalendar() => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Material(
      color: AppColors.accent.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(AppRadius.field),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: _chooseReminders,
        leading: Icon(Icons.edit_calendar_rounded, color: AppColors.accentInk),
        title: const Text(
          'إضافة المواعيد إلى تقويم الهاتف',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
        ),
        subtitle: const Text(
          'تُضاف مواعيد الاستحقاق تلقائيًا مع تنبيه قبلها.',
          style: TextStyle(fontSize: 12.5, color: AppColors.midGray),
        ),
        trailing: const Icon(
          Icons.chevron_right_rounded,
          color: AppColors.midGray,
        ),
      ),
    ),
  );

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
      unawaited(loadPhones());
    } catch (e) {
      if (mounted) error = handleErpError(context, e) ?? 'تعذر تحميل الفواتير';
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  /// The buttons appear when the numbers are known; the list does not wait.
  Future<void> loadPhones() async {
    final areas = {
      for (final r in rows)
        if (r['territory'] case final String area when area.isNotEmpty) area,
    }.toList()..sort();
    if (areas.isEmpty) return;
    try {
      final res = await CacheService.getListCached(
        cacheDoctype: 'DuePhones',
        cacheKey: '${await AuthService.currentUserId()}',
        fetch: () => ErpService.getList(
          'Customer',
          filters: [
            ['territory', 'in', areas],
          ],
          fields: const [
            'name',
            'mobile_no',
            'custom_رقم_الهاتف',
            'custom_رقم_الهاتف_اخر',
          ],
          limit: 0,
        ),
      );
      if (!mounted) return;
      setState(
        () => phones = {
          for (final c in res.rows)
            c['name'] as String: dialable([
              c['custom_رقم_الهاتف'],
              c['custom_رقم_الهاتف_اخر'],
              c['mobile_no'],
            ]),
        },
      );
    } catch (_) {
      // Without the buttons, then.
    }
  }

  static String reminderText(Map<String, dynamic> r) =>
      'السلام عليكم، نود تذكيركم بالمبلغ المستحق على الفاتورة ${r['name']}'
      '${r['dueDate'] == null ? '' : ' بتاريخ ${r['dueDate']}'}، وقدره '
      '${formatMoney(r['outstandingAmount'] as num)} ${_currency(r['currency'])}.'
      ' شكرًا لتعاونكم.';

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
      backgroundColor: AppColors.lightGray,
      appBar: AppBar(
        title: const Text('فواتير المستحقات'),
        actions: [
          IconButton(
            tooltip: 'تنبيهات الاستحقاق',
            onPressed: _chooseReminders,
            icon: const Icon(Icons.notification_add_outlined),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      onChanged: (v) => setState(() => search = v),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search_rounded, size: 20),
                        hintText: 'العميل أو رقم الفاتورة',
                        fillColor: AppColors.white,
                      ),
                    ),
                  ),
                  if (areas.length > 1) ...[
                    const SizedBox(width: 8),
                    PopupMenuButton<String>(
                      tooltip: 'المنطقة',
                      initialValue: area,
                      onSelected: (v) => setState(() => area = v),
                      itemBuilder: (_) => [
                        const PopupMenuItem(
                          value: '',
                          child: Text('كل المناطق'),
                        ),
                        for (final a in areas)
                          PopupMenuItem(value: a, child: Text(a)),
                      ],
                      child: Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          color: area.isEmpty
                              ? AppColors.white
                              : AppColors.black,
                          borderRadius: BorderRadius.circular(AppRadius.field),
                        ),
                        child: Icon(
                          Icons.filter_list_rounded,
                          color: area.isEmpty
                              ? AppColors.black
                              : AppColors.white,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            SizedBox(
              height: 48,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  for (final b in const [
                    'الكل',
                    'متأخر',
                    'اليوم',
                    'خلال أسبوع',
                    'لاحقًا',
                    'بدون تاريخ',
                  ])
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 8),
                      child: ChoiceChip(
                        label: Text(b),
                        selected: bucket == b,
                        showCheckmark: false,
                        side: BorderSide.none,
                        backgroundColor: AppColors.white,
                        selectedColor: AppColors.accent,
                        labelStyle: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: bucket == b
                              ? AppColors.on(AppColors.accent)
                              : AppColors.black,
                        ),
                        onSelected: (_) => setState(() => bucket = b),
                      ),
                    ),
                ],
              ),
            ),
            if (area.isNotEmpty)
              Text(
                'المنطقة: $area',
                style: const TextStyle(color: AppColors.midGray, fontSize: 12),
              ),
            Expanded(
              child: loading && rows.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : RefreshIndicator(
                      onRefresh: load,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                        children: [
                          if (cached != null) CachedAtBanner(cachedAt: cached!),
                          if (error != null) ...[
                            const SizedBox(height: 60),
                            Text(error!, textAlign: TextAlign.center),
                            TextButton(
                              onPressed: load,
                              child: const Text('إعادة المحاولة'),
                            ),
                          ] else if (filtered.isEmpty)
                            const Padding(
                              padding: EdgeInsets.only(top: 80),
                              child: Text(
                                'لا توجد فواتير مستحقة هنا',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: AppColors.midGray),
                              ),
                            )
                          else ...[
                            if (inCalendar == false) _offerCalendar(),
                            _total(totals, filtered.length),
                            for (final r in filtered) _invoice(r, now),
                          ],
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _total(Map<String, num> totals, int count) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: AppColors.deep,
      borderRadius: BorderRadius.circular(AppRadius.card),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'المستحق من $count ${count > 2 && count < 11 ? 'فواتير' : 'فاتورة'}',
          style: const TextStyle(color: Colors.white70, fontSize: 13),
        ),
        const SizedBox(height: 4),
        for (final item in totals.entries)
          Text(
            '${formatMoney(item.value)} ${_currency(item.key)}',
            style: const TextStyle(
              color: AppColors.white,
              fontSize: 22,
              fontWeight: FontWeight.w800,
            ),
          ),
      ],
    ),
  );

  static String _currency(Object? code) => code == 'EGP' ? 'ج.م' : '$code';

  Widget _invoice(Map<String, dynamic> r, DateTime now) {
    final status = dueStatus(r['dueDate'] as String?, now);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: r['summaryOnly'] == true
              ? null
              : () async {
                  await context.push(
                    documentDetailRoute('Sales Invoice', r['name'] as String),
                  );
                  if (mounted) await load();
                },
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        '${r['customerLabel']}',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: status.color.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        status.label,
                        style: TextStyle(
                          color: status.color,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  [
                    r['name'],
                    if (r['dueDate'] != null) r['dueDate'],
                    if (r['term'] != null && r['term'] != '') r['term'],
                  ].join('  •  '),
                  style: const TextStyle(
                    color: AppColors.midGray,
                    fontSize: 12.5,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${formatMoney(r['outstandingAmount'] as num)} ${_currency(r['currency'])}',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    OutlinedButton(
                      onPressed: () => collect(r),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(88, 48),
                      ),
                      child: const Text('تحصيل'),
                    ),
                  ],
                ),
                ContactButtons(
                  phones: phones[r['customer']] ?? const [],
                  message: reminderText(r),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
