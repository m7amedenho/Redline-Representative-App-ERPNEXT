import 'dart:async';
import 'dart:typed_data';
import '../utils/late_orders.dart';
import '../widgets/late_order.dart';
import '../utils/money.dart';
import '../utils/companies.dart';
import '../services/sync_status_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:go_router/go_router.dart';

import '../services/auth_service.dart';
import '../services/cache_service.dart';
import '../services/erp_service.dart';
import '../services/prefetch_service.dart';
import '../services/push_notification_service.dart';
import '../theme/app_theme.dart';
import '../utils/home_trend.dart';
import '../utils/staff_orders.dart';
import '../utils/user_photo.dart';
import '../widgets/battery_card.dart';
import '../widgets/draft_notice.dart';
import '../widgets/home_header.dart';
import '../widgets/home_icon.dart';
import '../widgets/home_navigation.dart';
import '../widgets/home_orders.dart';
import '../widgets/rating_card.dart';
import 'document_detail_screen.dart';
import 'due_invoices_screen.dart' show dueBucket;
import 'pending_approvals_screen.dart' show countWaitingForMe;
import 'treasury_screen.dart';

class _Section {
  const _Section(this.icon, this.label, this.hint, this.route);

  /// A drawing of [homeIconParts].
  final String icon;
  final String label;
  final String hint;
  final String route;
}

/// Single flat grid, 3 in a row: the user explicitly rejected the
/// categorized layout tried in Round 10.
const _sections = [
  _Section('order', 'طلبية مبيعات', 'طلب جديد لعميل', '/sales-order'),
  _Section('invoice', 'إصدار فاتورة', 'فاتورة بيع جديدة', '/sales-invoice'),
  _Section('collect', 'تحصيل من عميل', 'تسجيل المبالغ', '/payment-entry'),
  _Section('customers', 'إدارة العملاء', 'البيانات والكشوف', '/customers'),
  _Section('dues', 'فواتير المستحقات', 'فواتير لم تُسدد', '/due-invoices'),
  _Section('visit', 'تسجيل زيارة', 'زيارات العملاء', '/customer-visits'),
  _Section('orders', 'الأوامر', 'تعليمات الإدارة', '/orders'),
  _Section('notes', 'المذكرات', 'ملاحظات ومتابعات', '/issues'),
  _Section(
    'new-customer',
    'تسجيل عميل جديد',
    'إضافة عميل',
    '/customer-registration',
  ),
  _Section('material', 'طلب مواد', 'من المخزن', '/material-request'),
  _Section('vehicles', 'سياراتي', 'بيانات السيارات', '/my-vehicles'),
  _Section('expense', 'تسجيل مصروف', 'مصروف جديد', '/expenses'),
  _Section('my-expenses', 'مصروفاتي', 'السجل والتصدير', '/my-expenses'),
  _Section('treasury', 'الخزنة', 'الرصيد والحركة', '/treasury'),
  _Section(
    'approvals',
    'بانتظار موافقتي',
    'مستندات للمراجعة',
    '/pending-approvals',
  ),
  _Section('movement', 'حركة المخزون', 'الوارد والمنصرف', '/stock-movement'),
  _Section('balance', 'رصيد المخزون', 'الكميات المتاحة', '/stock-balance'),
];

/// Shown instead of [_sections] for a `WF - Region Manager` — full
/// parity with the rep's own list (a region manager does the same actions
/// a rep does — orders, invoices, expenses, customers — plus their own
/// team-oversight entry point on top). Previously this was a curated
/// subset assuming managers only approve/oversee; the business explicitly
/// wants managers able to do everything a rep can do, not just review it.
const _managerSections = [
  _Section('team', 'فريق العمل', 'أداء المندوبين', '/team-dashboard'),
  _Section(
    'team-treasuries',
    'خزائن فريقي',
    'أرصدة المندوبين',
    '/team-treasuries',
  ),
  ..._sections,
];

/// What is done many times a day, one tap away.
const _quickActions = [
  ('order', 'طلبية\nمبيعات', 'طلبية مبيعات', '/sales-order'),
  ('collect', 'تحصيل', 'تحصيل من عميل', '/payment-entry'),
  ('new-customer', 'عميل\nجديد', 'تسجيل عميل جديد', '/customer-registration'),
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
  int _unreadNotifications = 0;

  // Default text stays if `/me` fails or doesn't return a usable name —
  // this is cosmetic, not a blocking failure. Response shape is unconfirmed,
  // see docs/API_INTEGRATION_NOTES.md.
  String _displayName = '';
  Uint8List? _photo;

  List<_Activity> _activities = [];
  bool _loadingActivities = true;

  List<TreasuryInfo> _treasuries = [];
  Map<String, num> _treasuryBalances = {};
  bool _loadingTreasuries = true;

  /// Invoices late or due today, of those saved on the phone.
  int _due = 0;

  /// Documents that wait for the user's approval; null for who approves none.
  int? _approvals;

  /// Orders past their delivery date, of those saved on the phone.
  List<Map<String, dynamic>> _late = const [];

  /// Shipments on their way, as last known.
  int _incoming = 0;

  HomeTrend? _trend;
  bool _loadingTrend = true;
  HomeLook? _look;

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
    _loadLook();
    _loadPhoto();
    unawaited(_loadApprovals());
    unawaited(_readSwiped());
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
      Companies.instance.load().whenComplete(() {
        // Kept for each company apart, so the company comes first.
        if (mounted) unawaited(_loadTrend());
        unawaited(_loadDue());
        unawaited(_loadIncoming());
        return _warm();
      }),
    );
    _refresh = Timer.periodic(const Duration(minutes: 10), (_) {
      unawaited(_warm());
      StaffOrders.changed.value++;
    });
  }

  late final Timer _refresh;
  final _scroll = ScrollController();
  late bool _online;

  void _onNetworkChange() {
    final online = SyncStatusService().isOnline;
    if (online && !_online) {
      unawaited(_warm());
      StaffOrders.changed.value++;
    }
    _online = online;
    // Something saved on the phone has been sent: the balances changed.
    final waiting = SyncStatusService().pendingCount;
    if (waiting < _waiting) {
      unawaited(_loadTreasuries());
      unawaited(_loadTrend());
    }
    _waiting = waiting;
  }

  int _waiting = 0;

  // The ten-minute timer sleeps with the phone.
  late final _lifecycle = AppLifecycleListener(
    onResume: () {
      unawaited(_warm());
      unawaited(_readSwiped());
      // Yesterday's date or balance is not left on the screen.
      if (DateTime.now().difference(_loadedAt) > const Duration(minutes: 10)) {
        unawaited(_reload());
      }
    },
  );

  @override
  void dispose() {
    _refresh.cancel();
    _scroll.dispose();
    _lifecycle.dispose();
    SyncStatusService().removeListener(_onNetworkChange);
    super.dispose();
  }

  /// A region manager gets a different home screen entirely (team-focused
  /// quick actions instead of a rep's data-entry ones) — see
  /// [_buildSections]. `WF - Region Manager` is the same real role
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

  Future<void> _warm() async {
    // As last known, until the new one is here.
    unawaited(_loadIncoming());
    await PrefetchService.warmCachesOnce();
    await _loadDue();
    await _loadIncoming();
  }

  Future<void> _loadIncoming() async {
    try {
      final person = await ErpService.resolveCurrentSalesPerson();
      if (person == null) return;
      final saved = await CacheService.read(
        'Stock Entry_pending_transfers',
        person,
      );
      if (mounted) setState(() => _incoming = saved?.rows.length ?? 0);
    } catch (_) {
      // Only the count on the truck.
    }
  }

  Future<void> _loadApprovals() async {
    try {
      final count = await countWaitingForMe();
      // Not known this time: what was known stays.
      if (mounted && count != null) setState(() => _approvals = count);
    } catch (_) {
      // Only the count on the bar; the section is always there.
    }
  }

  Future<void> _loadLate() async {
    try {
      final late = LateOrders.open(await LateOrders.saved());
      if (mounted) setState(() => _late = late);
    } catch (_) {
      // Without the card, then.
    }
  }

  Future<void> _loadDue() async {
    unawaited(_loadLate());
    try {
      final domain = await AuthService.currentDomain();
      final user = await AuthService.currentUserId();
      final saved = await CacheService.read(
        'DueInvoices',
        Companies.key('v2|$domain|$user'),
      );
      final now = DateTime.now();
      final due = (saved?.rows ?? const []).where(
        (row) => const {
          'متأخر',
          'اليوم',
        }.contains(dueBucket(row['dueDate'] as String?, now)),
      );
      if (mounted) setState(() => _due = due.length);
    } catch (_) {
      // Only the count on the bar.
    }
  }

  Future<void> _loadPhoto() async {
    try {
      final photo = await UserPhoto.load(
        onSaved: (saved) {
          if (mounted && _photo == null) setState(() => _photo = saved);
        },
      );
      if (mounted) setState(() => _photo = photo);
    } catch (_) {
      // The first letter of the name stays.
    }
  }

  Future<void> _readSwiped() async {
    await PushNotificationService.readSwiped();
    if (mounted) await _loadUnreadNotifications();
  }

  Future<void> _loadLook() async {
    final look = await HomeLook.load();
    if (mounted) setState(() => _look ??= look);
  }

  void _setLook(HomeLook look) {
    setState(() => _look = look);
    unawaited(look.save());
  }

  Future<void> _loadTrend() async {
    try {
      final trend = await HomeTrend.load(
        onSaved: (saved) {
          if (mounted) setState(() => _trend ??= saved);
        },
      );
      if (mounted) setState(() => _trend = trend);
    } catch (_) {
      // An account with no sales work, or nothing saved yet: no line.
    } finally {
      if (mounted) setState(() => _loadingTrend = false);
    }
  }

  Future<void> _loadTreasuries() async {
    if (_treasuries.isEmpty) setState(() => _loadingTreasuries = true);
    try {
      // Every one in use, however many: a manager looks after them all.
      final list = [
        for (final t in await fetchTreasuries(limit: 500))
          if (t.isActive ?? true) t,
      ];
      if (!mounted) return;
      setState(() => _treasuries = list);
      final balances = await fetchTreasuryBalances(
        list.map((t) => t.name).toList(),
      );
      if (mounted) {
        setState(() {
          _treasuryBalances = balances;
          _treasuries = fundedTreasuriesFirst(list, balances);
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
      setState(() => _displayName = name);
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
      _loadTrend(),
      _loadPhoto(),
      _loadApprovals(),
    ]);
  }

  /// Opens a screen. What was done there shows here on the way back.
  Future<void> _open(String route, {Object? extra}) async {
    await context.push(route, extra: extra);
    unawaited(_loadDue());
    unawaited(_loadIncoming());
    if (!mounted || !SyncStatusService().isOnline) return;
    if (DateTime.now().difference(_loadedAt) > const Duration(seconds: 20)) {
      await _reload();
    } else {
      if (_approvals != null) unawaited(_loadApprovals());
      await _loadUnreadNotifications();
    }
  }

  Future<void> _openNotifications() async {
    await _open('/notifications');
  }

  Future<void> _openAccount() async {
    await _open('/account');
  }

  void _openTreasury(TreasuryInfo treasury) => treasury.account == null
      ? _open('/treasury')
      : _open(
          '/treasury-statement',
          extra: {'name': treasury.treasuryName, 'account': treasury.account},
        );

  void _openActivity(_Activity activity) {
    _open(documentDetailRoute(activity.doctype, activity.name));
  }

  @override
  Widget build(BuildContext context) {
    final header = HeaderColors.of(AppColors.accent);
    final statusBar = MediaQuery.paddingOf(context).top;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: header.isDark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: AppColors.white,
        // The button of the bar stands out over the page.
        extendBody: true,
        body: Stack(
          children: [
            RefreshIndicator(
              onRefresh: _reload,
              edgeOffset: statusBar,
              child: ListView(
                controller: _scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.only(bottom: 110),
                children: [
                  HomeHeader(
                    name: _displayName,
                    photo: _photo,
                    now: DateTime.now(),
                    unread: _unreadNotifications,
                    incoming: _incoming,
                    onIncoming: () => _open('/material-request?tab=1'),
                    treasuries: _treasuries,
                    balances: _treasuryBalances,
                    loadingTreasuries: _loadingTreasuries,
                    trend: _trend,
                    loadingTrend: _loadingTrend,
                    look: _look,
                    onLook: _setLook,
                    onAccount: _openAccount,
                    onNotifications: _openNotifications,
                    onTreasury: _openTreasury,
                    onInvoice: () => _open('/sales-invoice'),
                    onExpense: () => _open('/expenses'),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const DraftCards(),
                        LateOrdersCard(
                          orders: _late,
                          onTap: () => _open('/late-orders'),
                        ),
                        _buildSectionTitle('إجراءات سريعة'),
                        const SizedBox(height: 12),
                        _buildQuickActions(),
                        const SizedBox(height: 24),
                        _buildSectionTitle(
                          'الأقسام',
                          icon: Icons.grid_view_rounded,
                        ),
                        const SizedBox(height: 12),
                        _resolvingRole
                            ? const SizedBox(
                                height: 80,
                                child: Center(
                                  child: SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                ),
                              )
                            : _buildSections(),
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
                ],
              ),
            ),
            // The phone's own clock stays readable over what scrolls under it.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: statusBar,
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _scroll,
                  builder: (_, _) => ColoredBox(
                    color: header.base.withValues(
                      alpha: _scroll.hasClients
                          ? (_scroll.offset / 24).clamp(0.0, 1.0)
                          : 0,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 16,
              right: 16,
              bottom: MediaQuery.paddingOf(context).bottom + 104,
              child: const RatingCard(),
            ),
            Positioned.fill(
              child: HomeOrders(
                onOpen: (name) => _open('/orders/${Uri.encodeComponent(name)}'),
              ),
            ),
          ],
        ),
        bottomNavigationBar: _buildNavigation(),
      ),
    );
  }

  Widget _buildNavigation() => HomeNavigation(
    onAdd: () async {
      final route = await pickNewWork(context);
      if (route != null && mounted) await _open(route);
    },
    tabs: [
      (
        icon: Icons.home_outlined,
        label: 'الرئيسية',
        // Already here: back to the top.
        onTap: () => _scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeOutCubic,
        ),
        count: 0,
        counted: '',
      ),
      // Who approves has that here; the customers are among the sections.
      if (_approvals case final waiting?)
        (
          icon: Icons.fact_check_outlined,
          label: 'الموافقات',
          onTap: () => _open('/pending-approvals'),
          count: waiting,
          counted: 'مستند بانتظار موافقتك',
        )
      else
        (
          icon: Icons.people_outline_rounded,
          label: 'العملاء',
          onTap: () => _open('/customers'),
          count: 0,
          counted: '',
        ),
      _isRegionManager
          ? (
              icon: Icons.insights_rounded,
              label: 'فريقي',
              onTap: () => _open('/team-dashboard'),
              count: 0,
              counted: '',
            )
          : (
              icon: Icons.event_note_outlined,
              label: 'المستحقات',
              onTap: () => _open('/due-invoices'),
              count: _due,
              counted: 'فاتورة متأخرة أو تستحق اليوم',
            ),
      (
        icon: Icons.person_outline_rounded,
        label: 'الحساب',
        onTap: _openAccount,
        count: 0,
        counted: '',
      ),
    ],
  );

  Widget _buildSectionTitle(String title, {IconData? icon}) => Row(
    children: [
      if (icon != null) ...[
        Icon(icon, size: 20, color: AppColors.accentInk),
        const SizedBox(width: 8),
      ],
      Expanded(
        child: Semantics(
          header: true,
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: AppColors.black,
            ),
          ),
        ),
      ),
    ],
  );

  Widget _buildQuickActions() => Row(
    children: [
      for (final (i, (icon, label, full, route)) in _quickActions.indexed) ...[
        if (i > 0) const SizedBox(width: 8),
        Expanded(
          child: Semantics(
            button: true,
            label: full,
            excludeSemantics: true,
            onTap: () => _open(route),
            child: Material(
              color: AppColors.lightGray,
              shape: const StadiumBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _open(route),
                child: SizedBox(
                  height: 60,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        children: [
                          HomeIcon(
                            icon,
                            size: 32,
                            behind: AppColors.lightGray,
                            turn: i,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            label,
                            style: const TextStyle(
                              fontSize: 13,
                              height: 1.3,
                              fontWeight: FontWeight.w700,
                              color: AppColors.black,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    ],
  );

  Widget _buildSections() {
    final sections = _isRegionManager ? _managerSections : _sections;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    // Large letters need wider cards.
    final wide = scale > 1.2;
    final tile = Color.lerp(AppColors.white, AppColors.accentInk, 0.09)!;
    return GridView.builder(
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: sections.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: wide ? 2 : 3,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        mainAxisExtent: 92 + 42 * scale,
      ),
      itemBuilder: (context, i) {
        final section = sections[i];
        return Semantics(
          button: true,
          label: '${section.label}، ${section.hint}',
          excludeSemantics: true,
          onTap: () => _open(section.route),
          child: Material(
            color: AppColors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.card),
              side: const BorderSide(color: Color(0xFFEAEAEA)),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => _open(section.route),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 58,
                      height: 58,
                      alignment: Alignment.center,
                      // The van leaves it and comes back.
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: tile,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: HomeIcon(
                        section.icon,
                        size: 46,
                        behind: tile,
                        turn: i + 3,
                      ),
                    ),
                    const SizedBox(height: 8),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        section.label,
                        style: const TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          fontWeight: FontWeight.w800,
                          color: AppColors.black,
                        ),
                      ),
                    ),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        section.hint,
                        style: const TextStyle(
                          fontSize: 11,
                          height: 1.5,
                          color: AppColors.midGray,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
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
        border: Border.all(color: const Color(0xFFEAEAEA)),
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
          border: Border.all(color: const Color(0xFFEAEAEA)),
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
            border: Border.all(color: const Color(0xFFEAEAEA)),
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
