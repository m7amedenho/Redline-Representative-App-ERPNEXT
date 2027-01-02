import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../utils/money.dart';
import '../utils/companies.dart';
import '../services/cache_service.dart';
import '../services/erp_service.dart';
import '../theme/app_theme.dart';
import '../utils/erp_error_handling.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/rep_face.dart';

/// Totals per currency, so amounts in different currencies are never added.
Map<String, num> treasuryTotals(Iterable<Map<String, dynamic>> treasuries) {
  final totals = <String, num>{};
  for (final t in treasuries) {
    final currency = (t['currency'] as String?) ?? '';
    totals[currency] = (totals[currency] ?? 0) + (t['balance'] as num);
  }
  return totals;
}

String _money(Map<String, num> totals) => totals.isEmpty
    ? '0.00'
    : totals.entries
          .map((e) => '${formatMoney(e.value)} ${e.key}'.trim())
          .join(' + ');

List<Map<String, dynamic>> _treasuriesOf(Map<String, dynamic> rep) =>
    (rep['treasuries'] as List).cast<Map<String, dynamic>>();

/// The treasuries held by the manager's reps, for viewing only. The server
/// decides who is in the team; see erpnext/red_app_patch/mobile_team_treasury.py.
class TeamTreasuriesScreen extends StatefulWidget {
  const TeamTreasuriesScreen({super.key});

  @override
  State<TeamTreasuriesScreen> createState() => _TeamTreasuriesScreenState();
}

class _TeamTreasuriesScreenState extends State<TeamTreasuriesScreen> {
  CachedListResult? _result;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final result = await CacheService.getListCached(
        cacheDoctype: 'TeamTreasuries',
        cacheKey: Companies.key('team'),
        fetch: () async => (await ErpService.callMethodList(
          '/api/method/red_app.mobile_team_treasury.treasuries',
        )).cast<Map<String, dynamic>>(),
      );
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
    final result = _result;
    return Scaffold(
      backgroundColor: AppColors.lightGray,
      appBar: AppBar(title: const Text('خزائن فريقي')),
      body: SafeArea(
        child: _error != null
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
                      TextButton(
                        onPressed: () {
                          setState(() => _error = null);
                          _load();
                        },
                        child: const Text('حاول مرة أخرى'),
                      ),
                    ],
                  ),
                ),
              )
            : result == null
            ? const LoadingIndicator()
            : RefreshIndicator(
                color: AppColors.accent,
                onRefresh: _load,
                child: TeamTreasuriesList(
                  reps: result.rows,
                  savedAt: result.fromCache ? result.cachedAt : null,
                ),
              ),
      ),
    );
  }
}

class TeamTreasuriesList extends StatelessWidget {
  const TeamTreasuriesList({super.key, required this.reps, this.savedAt});

  final List<Map<String, dynamic>> reps;

  /// Set when the server was unreachable and these are saved balances.
  final DateTime? savedAt;

  @override
  Widget build(BuildContext context) {
    num held(Map<String, dynamic> rep) => _treasuriesOf(
      rep,
    ).fold<num>(0, (sum, t) => sum + (t['balance'] as num));
    final ordered = [...reps]..sort((a, b) => held(b).compareTo(held(a)));
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(20),
      children: [
        if (savedAt != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              'دون اتصال | آخر تحديث محفوظ: ${savedAt!.toString().substring(0, 16)}',
              style: const TextStyle(color: AppColors.midGray, fontSize: 12),
            ),
          ),
        if (reps.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'لا يوجد مناديب في فريقك حاليًا',
              style: TextStyle(color: AppColors.midGray),
              textAlign: TextAlign.center,
            ),
          )
        else ...[
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: AppColors.deep,
              borderRadius: BorderRadius.circular(AppRadius.card),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'إجمالي ما لدى المندوبين',
                  style: TextStyle(color: AppColors.white, fontSize: 12.5),
                ),
                const SizedBox(height: 6),
                Text(
                  _money(treasuryTotals(reps.expand(_treasuriesOf))),
                  style: const TextStyle(
                    color: AppColors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          for (final rep in ordered) _RepCard(rep: rep),
        ],
      ],
    );
  }
}

class _RepCard extends StatelessWidget {
  const _RepCard({required this.rep});

  final Map<String, dynamic> rep;

  @override
  Widget build(BuildContext context) {
    // Largest balance first, as on the home screen.
    final treasuries = [..._treasuriesOf(rep)]
      ..sort((a, b) => (b['balance'] as num).compareTo(a['balance'] as num));
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  RepFace(rep),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      rep['label'] as String,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14.5,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      _money(treasuryTotals(treasuries)),
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14.5,
                        color: AppColors.accent,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            if (treasuries.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'لا توجد خزائن مربوطة بهذا المندوب',
                  style: TextStyle(color: AppColors.midGray, fontSize: 12.5),
                ),
              ),
            for (final t in treasuries)
              ListTile(
                dense: true,
                title: Text(
                  t['label'] as String,
                  style: const TextStyle(fontSize: 13),
                ),
                trailing: Text(
                  '${formatMoney(t['balance'] as num)} ${t['currency'] ?? ''}'
                      .trim(),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: (t['balance'] as num) < 0
                        ? AppColors.danger
                        : AppColors.black,
                  ),
                ),
                onTap: () => context.push(
                  '/treasury-statement',
                  extra: {
                    'name': t['label'],
                    'account': t['account'],
                    'team': true,
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
