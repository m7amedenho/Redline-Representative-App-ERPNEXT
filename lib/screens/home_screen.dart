import 'dart:async';
import '../utils/money.dart';
import '../utils/companies.dart';
import '../services/sync_status_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import '../services/auth_service.dart';
import '../services/erp_service.dart';
import '../services/prefetch_service.dart';
import '../theme/app_theme.dart';
import '../utils/staff_orders.dart';
import '../widgets/battery_card.dart';
import '../widgets/draft_notice.dart';
import '../widgets/home_orders.dart';
import '../widgets/server_status_icon.dart';
import '../widgets/update_banner.dart';
import 'document_detail_screen.dart';
import 'treasury_screen.dart';

class _QuickAction {
  const _QuickAction(this.svg, this.label, {this.route, this.icon});

  /// File name (without extension) under assets/Icons/app/.
  final String? svg;
  final IconData? icon;
  final String label;

  /// Null means "not built yet" — tapping shows the coming-soon SnackBar.
  final String? route;
}

/// Single flat grid, 3 icons per row — the user explicitly rejected the
/// categorized/sectioned layout tried in Round 10.
const _quickActions = [
  _QuickAction('basket', 'طلبية مبيعات', route: '/sales-order'),
  _QuickAction('invoice', 'إصدار فاتورة', route: '/sales-invoice'),
  _QuickAction('money-coin', 'تحصيل من عميل', route: '/payment-entry'),
  _QuickAction('users', 'إدارة العملاء', route: '/customers'),
  _QuickAction('invoice-clip', 'فواتير المستحقات', route: '/due-invoices'),
  _QuickAction('pin', 'تسجيل زيارة', route: '/customer-visits'),
  _QuickAction(
    null,
    'الأوامر',
    route: '/orders',
    icon: Icons.campaign_outlined,
  ),
  _QuickAction('chat', 'المذكرات', route: '/issues'),
  _QuickAction(
    'user-settings',
    'تسجيل عميل جديد',
    route: '/customer-registration',
  ),
  _QuickAction('store', 'طلب مواد', route: '/material-request'),
  // No car in the supplied icon pack; keep a matching outlined glyph.
  _QuickAction(
    null,
    'سياراتي',
    route: '/my-vehicles',
    icon: Icons.directions_car_outlined,
  ),
  _QuickAction('receipt', 'تسجيل مصروف', route: '/expenses'),
  _QuickAction('books', 'مصروفاتي', route: '/my-expenses'),
  _QuickAction('money', 'الخزنة', route: '/treasury'),
  _QuickAction('docs', 'بانتظار موافقتي', route: '/pending-approvals'),
  _QuickAction('chart-2', 'حركة المخزون', route: '/stock-movement'),
  _QuickAction('database', 'رصيد المخزون', route: '/stock-balance'),
];

/// Shown instead of [_quickActions] for a `WF - Region Manager` — full
/// parity with the rep's own list (a region manager does the same actions
/// a rep does — orders, invoices, expenses, customers — plus their own
/// team-oversight entry point on top). Previously this was a curated
/// subset assuming managers only approve/oversee; the business explicitly
/// wants managers able to do everything a rep can do, not just review it.
const _managerQuickActions = [
  _QuickAction('team', 'لوحة فريقي', route: '/team-dashboard'),
  _QuickAction('money', 'خزائن فريقي', route: '/team-treasuries'),
  ..._quickActions,
];

class _Activity {
  const _Activity({
    required this.doctype,
    required this.name,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.amount,
    required this.creation,
  });

  final String doctype;
  final String name;
  final IconData icon;
  final String title;
  final String subtitle;
  final String amount;
  final DateTime? creation;
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _navIndex = 0;
  int _unreadNotifications = 0;

  // Default text stays if `/me` fails or doesn't return a usable name —
  // this is cosmetic, not a blocking failure. Response shape is unconfirmed,
  // see docs/API_INTEGRATION_NOTES.md.
  String _displayName = 'أهلًا،  ...';

  List<_Activity> _activities = [];
  bool _loadingActivities = true;

  static const _homeTreasuryCount = 6;
  List<TreasuryInfo> _treasuries = [];
  Map<String, num> _treasuryBalances = {};
  bool _loadingTreasuries = true;

  bool _isRegionManager = false;
  bool _resolvingRole = true;

  ({num? targetAmount, num achievedAmount})? _performance;
  bool _loadingPerformance = true;

  @override
  void initState() {
    super.initState();
    _loadProfile();
    _loadUnreadNotifications();
    _loadRecentActivities();
    _loadTreasuries();
    _loadRole();
    _loadPerformance();
    // Fire-and-forget — warms the same caches Customers/Sales Orders/
    // Sales Invoices/... read from, so opening one later on a weak
    // connection paints instantly instead of waiting on a live call.
    _online = SyncStatusService().isOnline;
    SyncStatusService().addListener(_onNetworkChange);
    // Created here, or it would only start listening when disposed.
    _lifecycle;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(BatteryRequest.askWhenDue(context));
    });
    unawaited(
      Companies.instance.load().whenComplete(PrefetchService.warmCachesOnce),
    );
    _refresh = Timer.periodic(const Duration(minutes: 10), (_) {
      PrefetchService.warmCachesOnce();
      StaffOrders.changed.value++;
    });
  }

  late final Timer _refresh;
  late bool _online;

  void _onNetworkChange() {
    final online = SyncStatusService().isOnline;
    if (online && !_online) {
      PrefetchService.warmCachesOnce();
      StaffOrders.changed.value++;
    }
    _online = online;
    // Something saved on the phone has been sent: the balances changed.
    final waiting = SyncStatusService().pendingCount;
    if (waiting < _waiting) unawaited(_loadTreasuries());
    _waiting = waiting;
  }

  int _waiting = 0;

  // The ten-minute timer sleeps with the phone.
  late final _lifecycle = AppLifecycleListener(
    onResume: () => unawaited(PrefetchService.warmCachesOnce()),
  );

  @override
  void dispose() {
    _refresh.cancel();
    _lifecycle.dispose();
    SyncStatusService().removeListener(_onNetworkChange);
    super.dispose();
  }

  /// A region manager gets a different home screen entirely (team-focused
  /// quick actions instead of a rep's data-entry ones) — see
  /// [_buildQuickActions]. `WF - Region Manager` is the same real role
  /// already used to gate approval actions generically everywhere else in
  /// this app; nothing new to define here, just read it.
  Future<void> _loadRole() async {
    try {
      final roles = await AuthService.currentUserRoles();
      if (!mounted) return;
      setState(() {
        _isRegionManager = roles.any(
          const {
            'WF - Region Manager',
            'Region Manager',
            'WF - General Manager',
            'System Manager',
          }.contains,
        );
        _resolvingRole = false;
      });
    } catch (_) {
      if (mounted) setState(() => _resolvingRole = false);
    }
  }

  /// This month's target vs. achieved for the current rep — a manager
  /// doesn't get this card (they get a whole team dashboard instead), see
  /// [_buildPerformanceCard].
  Future<void> _loadPerformance() async {
    try {
      final salesPerson = await ErpService.resolveCurrentSalesPerson();
      if (salesPerson == null) {
        if (mounted) setState(() => _loadingPerformance = false);
        return;
      }
      final result = await ErpService.getMonthPerformanceForSalesPerson(
        salesPerson,
      );
      if (!mounted) return;
      setState(() {
        _performance = result;
        _loadingPerformance = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingPerformance = false);
    }
  }

  Future<void> _loadTreasuries() async {
    if (_treasuries.isEmpty) setState(() => _loadingTreasuries = true);
    try {
      final list = await fetchTreasuries();
      if (!mounted) return;
      setState(() => _treasuries = list.take(_homeTreasuryCount).toList());
      final balances = await fetchTreasuryBalances(
        list.map((t) => t.name).toList(),
      );
      if (mounted) {
        setState(() {
          _treasuryBalances = balances;
          // Ordered before cutting, so a funded treasury is never left out
          // because the server listed it late.
          _treasuries = fundedTreasuriesFirst(
            list,
            balances,
          ).take(_homeTreasuryCount).toList();
        });
      }
    } catch (_) {
      // Silent — the section just shows its empty state, see _buildTreasurySection.
    } finally {
      if (mounted) setState(() => _loadingTreasuries = false);
    }
  }

  /// Pulls the rep's most recent documents across the three doctypes this
  /// app actually creates (Sales Invoice/Payment Entry/Sales Order),
  /// merges them by creation time, and shows the newest few — real data
  /// instead of a hardcoded feed. There's no dedicated "activity feed"
  /// endpoint, so this is assembled client-side from doctypes already used
  /// elsewhere in the app; the server's own permission engine still decides
  /// which documents this user can see (same as everywhere else in the app).
  ///
  /// Only the signed-in user's own documents (`owner` = them): the server
  /// lets reps read other reps' documents, and this feed must not show them.
  /// If the user can't be resolved the feed stays empty rather than
  /// falling back to everyone's documents.
  Future<void> _loadRecentActivities() async {
    if (_activities.isEmpty) setState(() => _loadingActivities = true);

    final owner = await AuthService.currentUserId();
    if (owner == null || owner.isEmpty) {
      if (!mounted) return;
      setState(() {
        _activities = [];
        _loadingActivities = false;
      });
      return;
    }

    final results = await Future.wait([
      _fetchActivitySource(
        owner: owner,
        doctype: 'Sales Invoice',
        icon: Icons.receipt_long_rounded,
        title: 'فاتورة جديدة',
        subtitleFields: const ['customer_name', 'customer'],
        amountField: 'grand_total',
      ),
      _fetchActivitySource(
        owner: owner,
        doctype: 'Payment Entry',
        icon: Icons.payments_rounded,
        title: 'تحصيل من عميل',
        subtitleFields: const ['party_name', 'party'],
        amountField: 'paid_amount',
      ),
      _fetchActivitySource(
        owner: owner,
        doctype: 'Sales Order',
        icon: Icons.local_shipping_rounded,
        title: 'طلبية جديدة',
        subtitleFields: const ['customer_name', 'customer'],
        amountField: 'grand_total',
      ),
    ]);

    final combined = results.expand((r) => r).toList()
      ..sort(
        (a, b) =>
            (b.creation ?? DateTime(0)).compareTo(a.creation ?? DateTime(0)),
      );

    if (!mounted) return;
    setState(() {
      // Nothing at all after there was something: the connection was lost.
      if (combined.isNotEmpty) _activities = combined.take(6).toList();
      _loadingActivities = false;
    });
  }

  Future<List<_Activity>> _fetchActivitySource({
    required String owner,
    required String doctype,
    required IconData icon,
    required String title,
    required List<String> subtitleFields,
    required String amountField,
  }) async {
    try {
      final list = await ErpService.getList(
        doctype,
        filters: [
          ['owner', '=', owner],
        ],
        fields: ['name', ...subtitleFields, amountField, 'creation'],
        orderBy: 'creation desc',
        limit: 5,
      );
      return list.map((d) {
        final amount = d[amountField];
        String subtitle = doctype;
        for (final field in subtitleFields) {
          final value = d[field] as String?;
          if (value != null && value.isNotEmpty) {
            subtitle = value;
            break;
          }
        }
        return _Activity(
          doctype: doctype,
          name: d['name'] as String,
          icon: icon,
          title: title,
          subtitle: subtitle,
          amount: amount is num ? '${formatMoney(amount)} ج.م' : '-',
          creation: DateTime.tryParse((d['creation'] as String?) ?? ''),
        );
      }).toList();
    } catch (_) {
      return const [];
    }
  }

  String _relativeTime(DateTime? time) {
    if (time == null) return '';
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 1) return 'الآن';
    if (diff.inMinutes < 60) return 'منذ ${diff.inMinutes} دقيقة';
    if (diff.inHours < 24) return 'منذ ${diff.inHours} ساعة';
    if (diff.inDays < 7) return 'منذ ${diff.inDays} يوم';
    return '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')}';
  }

  Future<void> _loadUnreadNotifications() async {
    try {
      final unread = (await ErpService.inbox()).where(
        (r) => r['read'] == 0 || r['custom_field_pending'] == 1,
      );
      if (!mounted) return;
      setState(() => _unreadNotifications = unread.length);
    } catch (_) {
      // Silent — cosmetic badge only, see _loadProfile above.
    }
  }

  Future<void> _loadProfile() async {
    try {
      final me = await AuthService.me();
      final fullName =
          me['full_name'] ??
          me['user_full_name'] ??
          (me['first_name'] != null
              ? '${me['first_name']} ${me['last_name'] ?? ''}'.trim()
              : null);
      if (!mounted || fullName == null) return;
      final name = fullName.toString().trim();
      if (name.isEmpty) return;
      setState(() => _displayName = 'أهلًا، $name');
    } catch (_) {
      // Silent — cosmetic only, see comment above.
    }
  }

  DateTime _loadedAt = DateTime.now();

  Future<void> _reload() async {
    _loadedAt = DateTime.now();
    StaffOrders.changed.value++;
    await Future.wait([
      _loadUnreadNotifications(),
      _loadTreasuries(),
      _loadRecentActivities(),
      _loadPerformance(),
    ]);
  }

  /// Opens a screen. What was done there shows here on the way back.
  Future<void> _open(String route, {Object? extra}) async {
    await context.push(route, extra: extra);
    if (!mounted || !SyncStatusService().isOnline) return;
    if (DateTime.now().difference(_loadedAt) > const Duration(seconds: 20)) {
      await _reload();
    } else {
      await _loadUnreadNotifications();
    }
  }

  Future<void> _openNotifications() async {
    await _open('/notifications');
  }

  Future<void> _openAccount() async {
    await _open('/account');
  }

  void _showComingSoon() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('هذه الشاشة قيد التطوير حاليًا')),
    );
  }

  void _openActivity(_Activity activity) {
    _open(documentDetailRoute(activity.doctype, activity.name));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.lightGray,
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _reload,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
            children: [
              _buildHeader(),
              const SizedBox(height: 20),
              const UpdateBanner(),
              const DraftCards(),
              const HomeOrders(),
              _buildTreasurySection(),
              const SizedBox(height: 24),
              _buildSectionTitle('إجراءات سريعة'),
              const SizedBox(height: 12),
              _resolvingRole
                  ? const SizedBox(
                      height: 80,
                      child: Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    )
                  : _buildQuickActions(),
              if (!_isRegionManager) ...[
                const SizedBox(height: 24),
                _buildPerformanceCard(),
              ],
              const SizedBox(height: 24),
              _buildSectionTitle('آخر النشاطات'),
              const SizedBox(height: 12),
              _buildRecentActivities(),
            ],
          ),
        ),
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _navIndex,
        onTap: (i) {
          if (i == 0) {
            setState(() => _navIndex = 0);
          } else if (i == 1) {
            _open('/sales-order');
          } else if (i == 2) {
            _open('/treasury');
          } else if (i == 3) {
            _openNotifications();
          } else if (i == 4) {
            _openAccount();
          } else {
            _showComingSoon();
          }
        },
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.home_rounded),
            label: 'الرئيسية',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.receipt_long_rounded),
            label: 'الطلبيات',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.account_balance_wallet_rounded),
            label: 'الخزنة',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.notifications_rounded),
            label: 'الإشعارات',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.person_rounded),
            label: 'الحساب',
          ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Row(
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: const BoxDecoration(
            color: AppColors.black,
            shape: BoxShape.circle,
          ),
          child: const Icon(
            Icons.person_rounded,
            color: AppColors.white,
            size: 26,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _displayName,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppColors.black,
                ),
              ),
            ],
          ),
        ),
        const ServerStatusIcon(),
        const SizedBox(width: 4),
        Semantics(
          label: _unreadNotifications > 0
              ? 'الإشعارات، $_unreadNotifications غير مقروءة'
              : 'الإشعارات',
          button: true,
          child: Material(
            color: AppColors.white,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: _openNotifications,
              child: SizedBox(
                width: 48,
                height: 48,
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    const Icon(
                      Icons.notifications_none_rounded,
                      color: AppColors.black,
                    ),
                    if (_unreadNotifications > 0)
                      PositionedDirectional(
                        top: 4,
                        end: 4,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: AppColors.accent,
                            shape: BoxShape.circle,
                          ),
                          constraints: const BoxConstraints(
                            minWidth: 16,
                            minHeight: 16,
                          ),
                          child: Text(
                            '$_unreadNotifications',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: AppColors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Real replacement for the old "قريبًا" placeholder — a horizontal
  /// carousel of the treasuries this account actually has, via `Treasury`
  /// (see treasury_screen.dart for the confirmed field names). Which
  /// treasuries come back is entirely up to the server's own permission
  /// logic for this DocType; this just displays whatever it returns.
  Widget _buildTreasurySection() {
    if (_loadingTreasuries) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              color: AppColors.accent,
            ),
          ),
        ),
      );
    }

    if (_treasuries.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        child: const Row(
          children: [
            Icon(
              Icons.account_balance_wallet_outlined,
              color: AppColors.midGray,
            ),
            SizedBox(width: 12),
            Expanded(
              child: Text(
                'لا توجد خزائن مرتبطة بحسابك حاليًا',
                style: TextStyle(color: AppColors.midGray, fontSize: 12.5),
              ),
            ),
          ],
        ),
      );
    }

    return SizedBox(
      height: 118,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _treasuries.length,
        separatorBuilder: (context, i) => const SizedBox(width: 12),
        itemBuilder: (context, i) {
          final treasury = _treasuries[i];
          return GestureDetector(
            onTap: () => treasury.account == null
                ? _open('/treasury')
                : _open(
                    '/treasury-statement',
                    extra: {
                      'name': treasury.treasuryName,
                      'account': treasury.account,
                    },
                  ),
            child: Container(
              width: 220,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [AppColors.black, Color(0xFF2A2A2A)],
                  begin: Alignment.topRight,
                  end: Alignment.bottomLeft,
                ),
                borderRadius: BorderRadius.circular(AppRadius.card),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Icon(
                        Icons.account_balance_wallet_rounded,
                        color: AppColors.white,
                        size: 22,
                      ),
                      Builder(
                        builder: (context) {
                          final balance = _treasuryBalances[treasury.name];
                          return Text(
                            balance != null ? formatMoney(balance, 0) : '-',
                            style: const TextStyle(
                              color: AppColors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        treasury.treasuryName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        [
                          if (treasury.treasuryType != null)
                            treasury.treasuryType!,
                          if (treasury.currency != null) treasury.currency!,
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.midGray,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSectionTitle(String title) {
    return Text(
      title,
      style: const TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w800,
        color: AppColors.black,
      ),
    );
  }

  Widget _buildQuickActions() {
    final actions = _isRegionManager ? _managerQuickActions : _quickActions;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: actions.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 16,
        crossAxisSpacing: 12,
        childAspectRatio: 0.85,
      ),
      itemBuilder: (context, i) {
        final action = actions[i];
        return Semantics(
          button: true,
          label: action.label,
          child: ExcludeSemantics(
            child: Column(
              children: [
                Material(
                  color: AppColors.white,
                  borderRadius: BorderRadius.circular(20),
                  elevation: 0,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => action.route == null
                        ? _showComingSoon()
                        : _open(action.route!),
                    child: Ink(
                      width: 62,
                      height: 62,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        color: AppColors.accent.withValues(alpha: 0.07),
                        border: Border.all(
                          color: AppColors.accent.withValues(alpha: 0.10),
                        ),
                      ),
                      child: Center(child: _QuickActionGlyph(action: action)),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  action.label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    height: 1.25,
                    fontWeight: FontWeight.w600,
                    color: AppColors.black,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Real target-vs-achieved for this calendar month — see
  /// [ErpService.getMonthPerformanceForSalesPerson] for exactly how each
  /// number is derived (and why a missing target shows as its own state,
  /// never a misleading 0/0).
  Widget _buildPerformanceCard() {
    if (_loadingPerformance) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: AppColors.accent,
            ),
          ),
        ),
      );
    }

    final performance = _performance;
    if (performance == null) return const SizedBox.shrink();

    final achieved = performance.achievedAmount;
    final target = performance.targetAmount;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'أدائي هذا الشهر',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
          ),
          const SizedBox(height: 10),
          if (target == null) ...[
            Text(
              'لا يوجد هدف محدد لهذا الشهر - المحقق: ${formatMoney(achieved, 0)} ج.م',
              style: const TextStyle(color: AppColors.midGray, fontSize: 12.5),
            ),
          ] else ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${formatMoney(achieved, 0)} ج.م',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
                Text(
                  'الهدف: ${formatMoney(target, 0)} ج.م',
                  style: const TextStyle(
                    color: AppColors.midGray,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: target > 0 ? (achieved / target).clamp(0, 1) : 0,
                minHeight: 8,
                backgroundColor: AppColors.lightGray,
                color: achieved >= target
                    ? AppColors.success
                    : AppColors.accent,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRecentActivities() {
    if (_loadingActivities) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: 20),
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              color: AppColors.accent,
            ),
          ),
        ),
      );
    }

    if (_activities.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        child: const Center(
          child: Text(
            'لا توجد نشاطات حديثة',
            style: TextStyle(color: AppColors.midGray),
          ),
        ),
      );
    }

    return Column(
      children: _activities.map((activity) {
        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: AppColors.white,
            borderRadius: BorderRadius.circular(AppRadius.card),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadius.card),
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.card),
              onTap: () => _openActivity(activity),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: AppColors.lightGray,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        activity.icon,
                        color: AppColors.black,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            activity.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13.5,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            activity.subtitle,
                            maxLines: 1,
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
                          activity.amount,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _relativeTime(activity.creation),
                          style: const TextStyle(
                            color: AppColors.midGray,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}

class _QuickActionGlyph extends StatelessWidget {
  const _QuickActionGlyph({required this.action});

  final _QuickAction action;

  @override
  Widget build(BuildContext context) {
    final svg = action.svg;
    if (svg == null) {
      return Icon(action.icon, color: AppColors.accent, size: 28);
    }
    // The pack is duotone (#1C1F21 strokes + 30% fills); srcIn keeps each
    // layer's alpha while recolouring it to the brand accent.
    return SvgPicture.asset(
      'assets/Icons/app/$svg.svg',
      width: 30,
      height: 30,
      colorFilter: ColorFilter.mode(AppColors.accent, BlendMode.srcIn),
    );
  }
}
