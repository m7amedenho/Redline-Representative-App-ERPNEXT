import 'package:flutter/material.dart';
import '../services/erp_service.dart';

String dayKey(DateTime d) => d.toIso8601String().substring(0, 10);

class LedgerPeriod {
  LedgerPeriod({
    this.customer,
    this.account,
    this.team = false,
    this.newestFirst = true,
  });
  final String? customer, account;

  /// A treasury of one of the manager's reps, not the user's own.
  final bool team;

  /// Newest first for the screen, each row with the server's own `balance`.
  /// Printing reads oldest first, and those rows carry no balance.
  final bool newestFirst;
  DateTime end = DateUtils.dateOnly(DateTime.now());
  late DateTime start = DateTime(end.year, end.month);
  num opening = 0, debit = 0, credit = 0, closing = 0;
  String company = '';
  DateTime? cached;
  final entries = <Map<String, dynamic>>[];
  bool more = false;
  bool busy = false;
  String get label => '${dayKey(start)} — ${dayKey(end)}';

  Future<void> load({bool next = false}) async {
    if (busy) return;
    busy = true;
    try {
      if (!next) {
        entries.clear();
        more = false;
        cached = null;
      }
      final offset = entries.length;
      // Statements are always read live from the server (never from an
      // offline copy) so balances are never shown stale.
      final Map<String, dynamic> page;
      try {
        page = await ErpService.callMethod(
          team
              ? '/api/method/red_app.mobile_team_treasury.ledger'
              : '/api/method/red_app.field_operations.ledger',
          params: {
            'start': dayKey(start),
            'end': dayKey(end),
            'customer': ?customer,
            'account': ?account,
            'offset': offset,
            if (newestFirst) 'newest_first': 1,
          },
        );
      } on ErpException catch (e) {
        if (e.isConnectivityFailure && !e.sessionExpired) {
          throw const ErpException(
            'السيرفر غير متاح حاليًا. كشف الحساب يُعرض من السيرفر مباشرة، حاول مرة أخرى بعد عودة الاتصال.',
          );
        }
        rethrow;
      }
      if (next &&
          (company != page['company'] ||
              debit != page['debit'] ||
              credit != page['credit'] ||
              opening != page['opening'])) {
        throw const ErpException('تغير الكشف أثناء التحميل. حدّث البيانات.');
      }
      company = page['company'] as String;
      opening = page['opening'] as num;
      debit = page['debit'] as num;
      credit = page['credit'] as num;
      closing = page['closing'] as num;
      final chunk = (page['rows'] as List).cast<Map<String, dynamic>>();
      final names = entries.map((r) => r['name']).toSet();
      if (chunk.any((r) => !names.add(r['name'])) ||
          (chunk.isEmpty && page['more'] == true)) {
        throw const ErpException('تغير ترتيب الحركات. حدّث الكشف.');
      }
      entries.addAll(chunk);
      more = page['more'] == true;
    } finally {
      busy = false;
    }
  }
}

class LedgerFilters extends StatelessWidget {
  const LedgerFilters(this.period, this.refresh, {super.key});
  final LedgerPeriod period;
  final Future<void> Function() refresh;
  @override
  Widget build(BuildContext context) {
    final now = DateUtils.dateOnly(DateTime.now());
    Future<void> select(DateTime start, DateTime end) async {
      if (period.busy) return;
      period.start = start;
      period.end = end;
      await refresh();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          icon: const Icon(Icons.date_range),
          label: Text(period.label, textDirection: TextDirection.ltr),
          onPressed: () async {
            final choice = await showDateRangePicker(
              context: context,
              firstDate: DateTime(1900),
              lastDate: now,
              initialDateRange: DateTimeRange(
                start: period.start,
                end: period.end,
              ),
            );
            if (choice != null && context.mounted) {
              await select(choice.start, choice.end);
            }
          },
        ),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            TextButton(
              onPressed: () => select(now, now),
              child: const Text('اليوم'),
            ),
            TextButton(
              onPressed: () => select(DateTime(now.year, now.month), now),
              child: const Text('الشهر الحالي'),
            ),
            TextButton(
              onPressed: () => select(
                DateTime(now.year, now.month - 1),
                DateTime(now.year, now.month, 0),
              ),
              child: const Text('الشهر السابق'),
            ),
          ],
        ),
        Text(
          '${period.company} • أول المدة ${period.opening.toStringAsFixed(2)}',
        ),
        Text(
          'مدين ${period.debit.toStringAsFixed(2)}   •   دائن ${period.credit.toStringAsFixed(2)}',
        ),
        if (period.cached != null)
          Text('نسخة محفوظة ${period.cached!.toLocal()}'),
        const SizedBox(height: 12),
      ],
    );
  }
}
