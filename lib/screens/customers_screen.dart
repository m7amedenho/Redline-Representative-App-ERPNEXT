import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../utils/money.dart';
import '../utils/arabic_search.dart';
import '../services/cache_service.dart';
import '../services/erp_service.dart';
import '../theme/app_theme.dart';
import '../utils/erp_error_handling.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/row_sync_icon.dart';
import '../widgets/search_picker.dart';
import 'document_detail_screen.dart';

class _CustomerRow {
  const _CustomerRow({
    required this.name,
    required this.label,
    this.territory,
    this.disabled = false,
  });

  final String name;
  final String label;
  final String? territory;
  final bool disabled;
}

/// Customer list/search — `GET /api/resource/Customer` (standard REST,
/// confirmed usage pattern from the sales screens). Credit limit is NOT
/// shown in this list — it lives in the `credit_limits` child table (not a
/// flat `credit_limit` field, see docs/API_INTEGRATION_NOTES.md "جولة
/// ثامنة"), which would need a per-row fetch this list doesn't do. Full
/// account statement is available per-customer via the bottom sheet below.
///
/// Territory filter (gear icon): the server-side Permission Query Script
/// is NOT the load-bearing restriction here (confirmed unreliable live on
/// this site — see the other Customer pickers' doc comments), so this
/// screen applies the same default client-side filter they do: every
/// territory from [ErpService.getUserTerritories] unless the user narrows
/// it further via the gear icon. An empty manual selection means "back to
/// all my territories", never "no filter at all" — see [_effectiveTerritories].
/// The gear icon itself stays hidden for anyone with zero or one territory,
/// since there's nothing meaningful to narrow.
class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key});

  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  final _controller = TextEditingController();
  Timer? _debounce;
  List<_CustomerRow> _results = [];
  bool _loading = true;
  String? _error;

  List<String> _availableTerritories = const [];
  Set<String> _selectedTerritories = {};
  bool _fromCache = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      _availableTerritories = await ErpService.getExpandedUserTerritories();
    } catch (e) {
      // Genuinely unresolved (no cache yet AND no connection right now) —
      // must NOT fall through to `_search('')` with an empty territory
      // list, since an empty list there reads as "no filter" and would
      // show every customer in the system, not just this rep's own
      // territory (a confirmed real bug on a weak connection before this
      // was fixed at the `ErpService` layer).
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'تعذر تحديد مناطقك - تحقق من الاتصال بالإنترنت وحاول مرة أخرى';
      });
      return;
    }
    if (mounted) {
      setState(() {});
      _search('');
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String query) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 150), () => _search(query));
  }

  /// المناطق المستخدمة فعليًا في الاستعلام: اختيار المستخدم اليدوي لو موجود،
  /// وإلا كل مناطقه — مفيش حالة "بلا فلتر خالص" أبدًا طالما عنده منطقة واحدة
  /// على الأقل (نفس فلسفة بيكرات العميل التانية في التطبيق).
  List<String> get _effectiveTerritories => _selectedTerritories.isNotEmpty
      ? _selectedTerritories.toList()
      : _availableTerritories;

  void _applyRows(List<Map<String, dynamic>> rows, bool fromCache) {
    if (!mounted) return;
    setState(() {
      _results = rows
          .map(
            (c) => _CustomerRow(
              name: c['name'] as String,
              label: (c['customer_name'] as String?) ?? c['name'] as String,
              territory: c['territory'] as String?,
              disabled:
                  ((c['disabled'] as num?) ?? 0) == 1 ||
                  ((c['is_frozen'] as num?) ?? 0) == 1,
            ),
          )
          .toList();
      _fromCache = fromCache;
      _loading = false;
      _error = null;
    });
  }

  int _searchVersion = 0;

  Future<void> _search(String query) async {
    final version = ++_searchVersion;
    setState(() {
      _loading = _results.isEmpty;
      _error = null;
    });
    try {
      final effectiveTerritories = _effectiveTerritories;
      final everyone = query.trim().isEmpty && _selectedTerritories.isEmpty;
      final master = await CacheService.read('Customer_master', 'master');
      if (!mounted || version != _searchVersion) return;
      if (master != null) {
        final rows = arabicSearch(
          master.rows.where(
            (row) =>
                effectiveTerritories.isEmpty ||
                effectiveTerritories.contains(row['territory']),
          ),
          query,
          (row) => '${row['customer_name'] ?? ''} ${row['name']}',
        );
        if (rows.isNotEmpty) {
          _applyRows(rows, true);
          // The whole list is refreshed once on opening; a search is then
          // answered from it. The server is asked only for an unknown name.
          if (!everyone) return;
        } else {
          setState(() {
            _results = [];
            _loading = true;
          });
        }
      }
      final result = await CacheService.getListStaleWhileRevalidate(
        cacheDoctype: everyone ? 'Customer_master' : 'Customer_list',
        cacheKey: everyone
            ? 'master'
            : '${effectiveTerritories.join(',')}|$query',
        // Paints instantly from the last cached copy — a weak connection
        // used to mean staring at a spinner for however long the live
        // call took to time out before anything showed up at all.
        onCacheHit: (cached) {
          if (master == null && version == _searchVersion) {
            _applyRows(cached.rows, true);
          }
        },
        fetch: () => ErpService.getList(
          'Customer',
          filters: [
            if (effectiveTerritories.isNotEmpty)
              ['territory', 'in', effectiveTerritories],
            if (query.trim().isNotEmpty)
              ['customer_name', 'like', arabicLike(query)],
          ],
          fields: const [
            'name',
            'customer_name',
            'territory',
            'disabled',
            'is_frozen',
          ],
          limit: 0,
        ),
      );
      if (version == _searchVersion && (!result.fromCache || master == null)) {
        _applyRows(
          arabicSearch(
            result.rows,
            query,
            (row) => '${row['customer_name'] ?? ''} ${row['name']}',
          ),
          result.fromCache,
        );
      }
    } catch (e) {
      if (!mounted || version != _searchVersion) return;
      // A cache hit already painted the screen above — a failed live
      // refresh on top of that just means "still showing the cached
      // copy", not a blocking error.
      if (_results.isNotEmpty) {
        setState(() => _loading = false);
        return;
      }
      final message = handleErpError(context, e);
      if (message == null) return;
      setState(() {
        _error = message;
        _loading = false;
      });
    }
  }

  Future<void> _openTerritoryFilter() async {
    if (_availableTerritories.length <= 1) return;
    final result = await showModalBottomSheet<Set<String>>(
      context: context,
      backgroundColor: AppColors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.card),
        ),
      ),
      builder: (context) {
        var localSelection = Set<String>.from(_selectedTerritories);
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'تصفية حسب المنطقة',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 12),
                    ..._availableTerritories.map(
                      (t) => CheckboxListTile(
                        value: localSelection.contains(t),
                        onChanged: (checked) {
                          setSheetState(() {
                            if (checked == true) {
                              localSelection.add(t);
                            } else {
                              localSelection.remove(t);
                            }
                          });
                        },
                        contentPadding: EdgeInsets.zero,
                        activeColor: AppColors.accent,
                        title: Text(t),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () =>
                                setSheetState(() => localSelection.clear()),
                            child: const Text('إلغاء التصفية'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton(
                            onPressed: () =>
                                Navigator.of(context).pop(localSelection),
                            child: const Text('تطبيق'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (result != null) {
      setState(() => _selectedTerritories = result);
      _search(_controller.text);
    }
  }

  /// نفس حساب "المديونية الحالية" الموجود في [CustomerStatementScreen] —
  /// مجموع GL Entry (مدين - دائن) — بس بدون تفاصيل الحركات، رقم سريع بس
  /// يظهر في شيت العميل هنا.
  Future<Map<String, dynamic>?> _fetchCustomerCredit(String customer) {
    return ErpService.getCustomerCreditStatus(customer);
  }

  void _openCustomerActions(_CustomerRow customer) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.card),
        ),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  customer.label,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (customer.disabled) ...[
                  const SizedBox(height: 6),
                  FutureBuilder<Map<String, dynamic>>(
                    future: ErpService.getDoc('Customer', customer.name),
                    builder: (context, snapshot) {
                      if (!snapshot.hasData) {
                        return const Text('العميل معطل أو مجمد');
                      }
                      final doc = snapshot.data!;
                      final reasons = <String>[
                        if (doc['disabled'] == 1) 'معطل',
                        if (doc['is_frozen'] == 1) 'مجمد',
                        if (doc['workflow_state']?.toString().isNotEmpty ==
                            true)
                          'حالة الموافقة: ${doc['workflow_state']}',
                        if (doc['custom_disabled_reason']
                                ?.toString()
                                .isNotEmpty ==
                            true)
                          'السبب: ${doc['custom_disabled_reason']}',
                        if (doc['custom_mobile_disabled_reason']
                                ?.toString()
                                .isNotEmpty ==
                            true)
                          'السبب: ${doc['custom_mobile_disabled_reason']}',
                      ];
                      final hasReason =
                          doc['custom_disabled_reason']
                                  ?.toString()
                                  .isNotEmpty ==
                              true ||
                          doc['custom_mobile_disabled_reason']
                                  ?.toString()
                                  .isNotEmpty ==
                              true;
                      return Text(
                        [
                          ...reasons,
                          if (!hasReason) 'سبب التعطيل غير مسجل',
                        ].join(' • '),
                      );
                    },
                  ),
                ],
                const SizedBox(height: 8),
                FutureBuilder<Map<String, dynamic>?>(
                  future: _fetchCustomerCredit(customer.name),
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: 4),
                        child: SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      );
                    }
                    final credit = snapshot.data;
                    if (credit == null) return const SizedBox.shrink();
                    final limit = (credit['credit_limit'] as num?) ?? 0;
                    final outstanding = (credit['outstanding'] as num?) ?? 0;
                    final available =
                        (credit['available'] as num?) ?? (limit - outstanding);
                    return Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.lightGray,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (credit['_cachedAt'] != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text(
                                'آخر تحديث محفوظ: ${credit['_cachedAt'].toString().substring(0, 16).replaceFirst('T', ' ')}',
                                style: const TextStyle(
                                  color: AppColors.midGray,
                                  fontSize: 11.5,
                                ),
                              ),
                            ),
                          Text('سقف الدين: ${formatMoney(limit)} ج.م'),
                          Text('المديونية: ${formatMoney(outstanding)} ج.م'),
                          Text(
                            available >= 0
                                ? 'المتاح: ${formatMoney(available)} ج.م'
                                : 'تجاوز السقف: ${formatMoney(-available)} ج.م',
                            style: TextStyle(
                              color: available >= 0
                                  ? AppColors.success
                                  : AppColors.accent,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                FutureBuilder<Map<String, dynamic>?>(
                  future: ErpService.getCustomerAdvance(customer.name),
                  builder: (context, snapshot) {
                    final amount = (snapshot.data?['amount'] as num?) ?? 0;
                    if (amount <= 0.005) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.savings_outlined,
                            color: AppColors.success,
                            size: 18,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'دفعة مقدمة للعميل: ${formatMoney(amount)} ج.م',
                              style: const TextStyle(
                                color: AppColors.success,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(height: 16),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.storefront_rounded,
                    color: AppColors.accent,
                  ),
                  title: const Text('زيارة عميل'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    context.push('/customer-visits');
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.payments_outlined,
                    color: AppColors.accent,
                  ),
                  title: const Text('استلام دفعة'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    context.push(
                      '/payment-entry',
                      extra: PickedRecord(
                        name: customer.name,
                        label: customer.label,
                        subtitle: customer.territory,
                      ),
                    );
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.receipt_long_outlined,
                    color: AppColors.accent,
                  ),
                  title: const Text('كشف حساب'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    context.push(
                      '/customer-statement/${Uri.encodeComponent(customer.name)}'
                      '?label=${Uri.encodeComponent(customer.label)}',
                    );
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.badge_outlined, color: AppColors.accent),
                  title: const Text('تفاصيل / تعديل العميل'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    context.push(
                      documentDetailRoute('Customer', customer.name),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.lightGray,
      appBar: AppBar(
        title: const Text('إدارة العملاء'),
        actions: [
          if (_availableTerritories.length > 1)
            IconButton(
              tooltip: 'تحديد المناطق',
              icon: Badge(
                isLabelVisible: _selectedTerritories.isNotEmpty,
                label: Text('${_selectedTerritories.length}'),
                child: const Icon(Icons.tune_rounded),
              ),
              onPressed: _openTerritoryFilter,
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: TextField(
                controller: _controller,
                onChanged: _onChanged,
                decoration: const InputDecoration(
                  hintText: 'ابحث باسم العميل',
                  prefixIcon: Icon(Icons.search_rounded),
                ),
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                color: AppColors.accent,
                onRefresh: () => _search(_controller.text),
                child: _buildBody(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // A `RefreshIndicator`'s pull gesture needs a scrollable descendant to
  // attach to — every branch below is wrapped in one (with
  // `AlwaysScrollableScrollPhysics`, since a short/empty list otherwise
  // isn't scrollable at all) so pull-to-refresh works no matter what's on
  // screen: loading, an error, an empty result, or the real list.
  Widget _buildBody() {
    if (_loading) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: const [
          Padding(padding: EdgeInsets.only(top: 80), child: LoadingIndicator()),
        ],
      );
    }

    if (_error != null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          Padding(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: Text(
                _error!,
                style: const TextStyle(color: AppColors.danger),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ],
      );
    }

    if (_results.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: const [
          Padding(
            padding: EdgeInsets.only(top: 80),
            child: Center(
              child: Text(
                'لا يوجد عملاء',
                style: TextStyle(color: AppColors.midGray),
              ),
            ),
          ),
        ],
      );
    }

    return ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      itemCount: _results.length,
      separatorBuilder: (context, i) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final customer = _results[i];
        final isDisabled = customer.disabled;

        return Material(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(AppRadius.card),
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadius.card),
            onTap: () => _openCustomerActions(customer),
            child: Opacity(
              opacity: isDisabled ? 0.5 : 1.0,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: AppColors.lightGray,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        isDisabled
                            ? Icons.block_rounded
                            : Icons.storefront_rounded,
                        color: isDisabled ? AppColors.midGray : AppColors.black,
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            customer.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13.5,
                              color: isDisabled
                                  ? AppColors.midGray
                                  : AppColors.black,
                            ),
                          ),
                          if (isDisabled) ...[
                            const SizedBox(height: 2),
                            Text(
                              'العميل معطل / مجمد',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: AppColors.accent,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ] else if (customer.territory != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              customer.territory!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppColors.midGray,
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (!isDisabled) ...[
                      RowSyncIcon(fromCache: _fromCache),
                      const SizedBox(width: 6),
                      const Icon(
                        Icons.chevron_right_rounded,
                        color: AppColors.midGray,
                        size: 20,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
