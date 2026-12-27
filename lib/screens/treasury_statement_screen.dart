import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../services/erp_service.dart';
import '../widgets/ledger_period.dart';
import '../widgets/ledger_tile.dart';
import '../theme/app_theme.dart';
import '../widgets/loading_indicator.dart';
import 'document_detail_screen.dart';

/// Full statement (كشف حساب) for one Treasury — every real GL Entry
/// posted against its linked `account`, oldest first, with a running
/// balance computed the standard way for an asset/cash account (balance
/// increases with debit, decreases with credit — the same convention
/// `erpnext.accounts.utils.get_balance_on` uses server-side, just derived
/// here from the same real entries instead of a single opaque number, so
/// the rep can see exactly what made up the balance).
class TreasuryStatementScreen extends StatefulWidget {
  const TreasuryStatementScreen({
    super.key,
    required this.treasuryName,
    required this.account,
    this.team = false,
  });

  final String treasuryName;
  final String account;

  /// Statement of a rep's treasury opened by their manager. Its documents
  /// belong to the rep, so the rows do not open them.
  final bool team;

  @override
  State<TreasuryStatementScreen> createState() =>
      _TreasuryStatementScreenState();
}

class _TreasuryStatementScreenState extends State<TreasuryStatementScreen> {
  /// Newest first, each with the balance after it.
  List<(Map<String, dynamic>, num)> _rows = [];

  /// Who and what is behind each voucher, by its number.
  final Map<String, Map<String, dynamic>> _info = {};
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  late final period = LedgerPeriod(account: widget.account, team: widget.team);
  Future<void> _load({bool next = false, bool all = false}) async {
    if (period.busy || !mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await period.load(next: next);
      while (all && period.more) {
        await period.load(next: true);
      }
      num running = period.opening;
      final rows = <(Map<String, dynamic>, num)>[];
      for (final entry in period.entries) {
        running +=
            ((entry['debit'] as num?) ?? 0) - ((entry['credit'] as num?) ?? 0);
        rows.add((entry, running));
      }

      if (!mounted) return;
      // Newest first for display — computed the running balance oldest-
      // first above (so each row's balance is correct), then flip once.
      setState(() => _rows = rows.reversed.toList());
      unawaited(_describe());
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'تعذر جلب كشف الحساب: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// The names behind the codes. The statement stands without them, so a
  /// failure is left for the next refresh.
  Future<void> _describe() async {
    final missing = {
      for (final (entry, _) in _rows) '${entry['voucher_no']}',
    }.where((v) => !_info.containsKey(v)).toList();
    try {
      // In parts, to keep each request's address short.
      for (var i = 0; i < missing.length; i += 40) {
        final found = await ErpService.callMethod(
          '/api/method/red_app.mobile_ledger.describe',
          params: {
            'account': widget.account,
            'vouchers': jsonEncode(missing.skip(i).take(40).toList()),
            'team': widget.team ? 1 : 0,
          },
        );
        if (!mounted) return;
        setState(() => _info.addAll(found.cast()));
      }
    } catch (_) {
      // See above.
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentBalance = period.closing;
    return Scaffold(
      backgroundColor: AppColors.lightGray,
      appBar: AppBar(title: Text('كشف حساب — ${widget.treasuryName}')),
      body: SafeArea(
        child: _loading
            ? const LoadingIndicator()
            : _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _error!,
                        style: const TextStyle(color: AppColors.danger),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      TextButton(
                        onPressed: _load,
                        child: const Text('حاول مرة أخرى'),
                      ),
                    ],
                  ),
                ),
              )
            : RefreshIndicator(
                color: AppColors.accent,
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    LedgerFilters(period, _load),
                    if (period.more)
                      TextButton(
                        onPressed: () => _load(next: true),
                        child: const Text("تحميل المزيد من الحركات الأحدث"),
                      ),
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: AppColors.black,
                        borderRadius: BorderRadius.circular(AppRadius.card),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'رصيد آخر المدة',
                            style: TextStyle(
                              color: AppColors.white,
                              fontSize: 12.5,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            currentBalance.toStringAsFixed(2),
                            style: const TextStyle(
                              color: AppColors.white,
                              fontSize: 24,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    if (_rows.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: AppColors.white,
                          borderRadius: BorderRadius.circular(AppRadius.card),
                        ),
                        child: const Center(
                          child: Text(
                            'لا توجد حركات مسجّلة على هذه الخزنة حتى الآن',
                            style: TextStyle(color: AppColors.midGray),
                          ),
                        ),
                      )
                    else
                      for (final (entry, balance) in _rows)
                        LedgerTile(
                          key: ValueKey(entry['name']),
                          entry: entry,
                          balance: balance,
                          info: _info['${entry['voucher_no']}'],
                          onOpen: widget.team || entry['voucher_no'] == null
                              ? null
                              : () => context.push(
                                  documentDetailRoute(
                                    '${entry['voucher_type']}',
                                    '${entry['voucher_no']}',
                                  ),
                                ),
                        ),
                  ],
                ),
              ),
      ),
    );
  }
}
