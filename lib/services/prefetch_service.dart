import 'auth_service.dart';
import 'cache_service.dart';
import 'calendar_service.dart';
import 'erp_service.dart';
import 'site_settings.dart';
import 'sync_status_service.dart';
import '../utils/late_orders.dart';
import '../screens/treasury_screen.dart'
    show fetchTreasuries, fetchTreasuryBalances;
import '../utils/activity_report.dart';
import '../utils/companies.dart';
import '../utils/staff_orders.dart';
import '../widgets/item_picker.dart' show carStock;

class PrefetchService {
  static bool _running = false;

  /// Everything the app needs without a connection, read from the server as
  /// soon as it answers. One part failing leaves the others to go on.
  static Future<void> warmCachesOnce() async {
    if (_running || !SyncStatusService().isOnline) return;
    _running = true;
    try {
      // First: the lists below are read and saved for this company.
      await _try(Companies.instance.refresh);
      await Future.wait([
        // Company identity and print designs, for printing offline.
        _try(SiteSettings.instance.refresh),
        // ERPNext's visit types for offline visit logging.
        _try(ErpService.visitTypes),
        _try(warmTreasuryBalances),
        _warmCustomers(),
        _warmSalesOrders(),
        _warmSalesInvoices(),
        _warmPendingTransfers(),
        _warmMasterCaches(),
        _warmDueInvoices(),
        _warmVehicles(),
        // What an invoice needs from the car when there is no connection.
        _try(ErpService.keepCarBatches),
        _try(carStock),
        _try(ErpService.inbox),
        _try(LateOrders.load),
      ]);
      // Needs the lists warmed above.
      await _try(_warmDocuments);
      await _try(_warmReports);
      // Needs the customer list warmed above.
      await _warmCustomerBalances();
    } finally {
      _running = false;
    }
  }

  static Future<void> _try(Future<void> Function() part) async {
    try {
      await part();
    } catch (_) {
      // It is read again on the next round.
    }
  }

  /// What each treasury holds, so an expense beyond it is refused even with
  /// no connection.
  static Future<void> warmTreasuryBalances() async => fetchTreasuryBalances([
    for (final t in await fetchTreasuries(limit: 500)) t.name,
  ]);

  /// The latest orders and invoices in full, so that they open with no
  /// connection. Only what changed since it was saved is read again.
  static Future<void> _warmDocuments() async {
    final epoch = AuthService.sessionEpoch;
    final wanted = <(String, String)>[];
    for (final doctype in ['Sales Invoice', 'Sales Order']) {
      await ErpService.getWorkflowDefinition(doctype);
      final recent = await CacheService.read(
        '${doctype}_list',
        Companies.key('recent'),
      );
      for (final row in [
        ...(recent?.rows ?? const []).take(40),
        // Those wait the longest, so they are seldom among the latest.
        if (doctype == 'Sales Order') ...(await LateOrders.saved()).take(40),
      ]) {
        final name = row['name'] as String;
        final saved = await CacheService.read(
          ErpService.savedDocs,
          '$doctype|$name',
        );
        if (saved?.rows.firstOrNull?['modified'] != row['modified'] ||
            saved == null) {
          wanted.add((doctype, name));
        }
      }
    }
    final terms = await CacheService.read(
      'Payment Terms Template_master',
      'master',
    );
    for (final row in terms?.rows ?? const <Map<String, dynamic>>[]) {
      const doctype = 'Payment Terms Template';
      final name = row['name'] as String;
      if (await CacheService.read(ErpService.savedDocs, '$doctype|$name') ==
          null) {
        wanted.add((doctype, name));
      }
    }
    const batch = 4;
    for (var i = 0; i < wanted.length; i += batch) {
      if (epoch != AuthService.sessionEpoch || !SyncStatusService().isOnline) {
        return;
      }
      await Future.wait([
        for (final (doctype, name) in wanted.skip(i).take(batch))
          _try(() => ErpService.getDocSaved(doctype, name)),
      ]);
    }
  }

  static DateTime? _reportsWarmedAt;
  static int? _reportsOfSession;

  /// The visit reports of the usual periods: the user's own, and the team's
  /// for a manager.
  static Future<void> _warmReports() async {
    final epoch = AuthService.sessionEpoch;
    final last = _reportsWarmedAt;
    if (_reportsOfSession == epoch &&
        last != null &&
        DateTime.now().difference(last) < const Duration(minutes: 30)) {
      return;
    }
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final roles = await AuthService.currentUserRoles();
    final manager = roles.any(
      const {
        'WF - Region Manager',
        'Region Manager',
        'WF - General Manager',
        'System Manager',
      }.contains,
    );
    for (final mine in [true, if (manager) false]) {
      for (final from in {
        today,
        DateTime(today.year, today.month, today.day - 6),
        DateTime(today.year, today.month),
      }) {
        if (epoch != AuthService.sessionEpoch) return;
        await ActivityApi.saved(from: from, to: today, mine: mine);
      }
    }
    await ActivityApi.savedDueVisits();
    _reportsWarmedAt = DateTime.now();
    _reportsOfSession = epoch;
  }

  static DateTime? _balancesWarmedAt;
  static const _balancesInterval = Duration(hours: 3);
  static const _maxBalanceCustomers = 400;

  /// Latest debt per customer, saved for offline display. Throttled so the
  /// server is not asked for every balance on each 10-minute refresh.
  static Future<void> _warmCustomerBalances() async {
    final last = _balancesWarmedAt;
    if (last != null && DateTime.now().difference(last) < _balancesInterval) {
      return;
    }
    try {
      final epoch = AuthService.sessionEpoch;
      final master = await CacheService.read('Customer_master', 'master');
      if (master == null) return;
      final customers = master.rows
          .where((r) => r['disabled'] != 1 && r['disabled'] != true)
          .map((r) => r['name'] as String?)
          .whereType<String>()
          .take(_maxBalanceCustomers)
          .toList();
      const batch = 4;
      for (var i = 0; i < customers.length; i += batch) {
        if (epoch != AuthService.sessionEpoch ||
            !SyncStatusService().isOnline) {
          return;
        }
        await Future.wait(
          customers.skip(i).take(batch).map(ErpService.getCustomerCreditStatus),
        );
      }
      _balancesWarmedAt = DateTime.now();
    } catch (_) {}
  }

  static Future<void> _warmDueInvoices() async {
    try {
      final domain = await AuthService.currentDomain();
      final user = await AuthService.currentUserId();
      final due = await CacheService.getListCached(
        cacheDoctype: 'DueInvoices',
        cacheKey: Companies.key('v2|$domain|$user'),
        fetch: () async => (await ErpService.callMethodList(
          '${ErpService.operations}due',
        )).map((x) => Map<String, dynamic>.from(x as Map)).toList(),
      );
      // Keeps the phone calendar in step when the rep turned sync on.
      if (!due.fromCache) await CalendarService.syncDueIfEnabled(due.rows);
    } catch (_) {}
  }

  static Future<void> _warmVehicles() async {
    try {
      await ErpService.resolveCurrentSalesPerson();
      await ErpService.myVehicles();
    } catch (_) {}
  }

  /// Reacts to a push notification's `data.doctype` (see
  /// `PushNotificationService`) — a workflow step just happened server-side
  /// on a document of this type, so whatever this app has cached about it
  /// (the Pending Approvals list for every state of this doctype, plus the
  /// matching "all X" list screen) is stale as of right now. Invalidates
  /// those entries outright rather than guessing which cache key changed,
  /// then re-warms the ones with a single well-known key so the very next
  /// open — even offline a second later — already has the fresh copy
  /// instead of falling back to the now-stale one.
  static Future<void> handlePushRefresh(String doctype) async {
    if (!SyncStatusService().isOnline) return;
    try {
      await CacheService.invalidate('${doctype}_pending_list');
      switch (doctype) {
        case 'Sales Order':
          await CacheService.invalidate('Sales Order_list');
          await _warmSalesOrders();
          await LateOrders.load();
        case 'Sales Invoice':
          await CacheService.invalidate('Sales Invoice_list');
          await CacheService.invalidate('DueInvoices');
          await _warmSalesInvoices();
          await LateOrders.load();
        case 'Customer':
          for (final key in [
            'Customer_list',
            'Customer_master',
            '_ExpandedUserTerritories',
            'DueInvoices',
          ]) {
            await CacheService.invalidate(key);
          }
          await _warmCustomers();
        case 'Payment Entry':
          await CacheService.invalidate('DueInvoices');
          await CacheService.invalidate('LedgerV2');
        case StaffOrders.doctype:
          StaffOrders.changed.value++;
        case 'Material Request' || 'Stock Entry':
          await CacheService.invalidate('Stock Entry_pending_transfers');
          await _warmPendingTransfers();
      }
    } catch (_) {
      // Best-effort — worst case the relevant screen just shows what it had
      // cached until its own next live load or pull-to-refresh.
    }
  }

  static Future<void> _warmCustomers() async {
    try {
      final epoch = AuthService.sessionEpoch;
      final territories = await ErpService.getExpandedUserTerritories(
        refresh: true,
      );
      if (epoch != AuthService.sessionEpoch) return;
      await CacheService.getListCached(
        cacheDoctype: 'Customer_master',
        cacheKey: 'master',
        fetch: () => ErpService.getList(
          'Customer',
          filters: [
            if (territories.isNotEmpty) ['territory', 'in', territories],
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
    } catch (_) {}
  }

  static Future<void> _warmSalesOrders() async {
    try {
      await CacheService.getListCached(
        cacheDoctype: 'Sales Order_list',
        cacheKey: Companies.key('recent'),
        fetch: () => ErpService.getList(
          'Sales Order',
          filters: Companies.filter,
          fields: const [
            'name',
            'customer_name',
            'customer',
            'grand_total',
            'workflow_state',
            'status',
            'docstatus',
            'modified',
            'delivery_date',
            'per_delivered',
            'skip_delivery_note',
          ],
          orderBy: 'modified desc',
          limit: 100,
        ),
      );
    } catch (_) {}
  }

  static Future<void> _warmSalesInvoices() async {
    try {
      await CacheService.getListCached(
        cacheDoctype: 'Sales Invoice_list',
        cacheKey: Companies.key('recent'),
        fetch: () => ErpService.getList(
          'Sales Invoice',
          filters: Companies.filter,
          fields: const [
            'name',
            'customer_name',
            'customer',
            'grand_total',
            'outstanding_amount',
            'workflow_state',
            'status',
            'docstatus',
            'modified',
          ],
          orderBy: 'modified desc',
          limit: 100,
        ),
      );
    } catch (_) {}
  }

  static Future<void> _warmPendingTransfers() async {
    try {
      final salesPerson = await ErpService.resolveCurrentSalesPerson();
      if (salesPerson == null) return;
      await CacheService.getListCached(
        cacheDoctype: 'Stock Entry_pending_transfers',
        cacheKey: salesPerson,
        fetch: () async {
          final list = await ErpService.callMethodList(
            '/api/method/red_app.api.get_pending_transfers',
            params: {'sales_person': salesPerson},
          );
          return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        },
      );
    } catch (_) {}
  }

  static Future<void> _warmMasterCaches() async {
    try {
      await Future.wait([
        CacheService.getListCached(
          cacheDoctype: 'Selling_defaults',
          cacheKey: 'master',
          fetch: () async {
            final doc = await ErpService.getDoc(
              'Selling Settings',
              'Selling Settings',
            );
            return [
              {'price_list': doc['selling_price_list']},
            ];
          },
        ),
        CacheService.getListCached(
          cacheDoctype: 'Customer_pricing',
          cacheKey: 'master',
          fetch: () => ErpService.getList(
            'Customer',
            fields: const ['name', 'default_price_list'],
            limit: 0,
          ),
        ),
        CacheService.getListCached(
          cacheDoctype: 'Item Price_master',
          cacheKey: 'master',
          fetch: () => ErpService.getList(
            'Item Price',
            fields: const ['item_code', 'price_list', 'price_list_rate'],
            filters: const [
              ['selling', '=', 1],
            ],
            orderBy: 'modified desc',
            limit: 0,
          ),
        ),
        CacheService.getListCached(
          cacheDoctype: 'Vehicle Service Item_master',
          cacheKey: 'master',
          fetch: () => ErpService.getList(
            'Vehicle Service Item',
            fields: const ['name'],
            limit: 0,
          ),
        ),
        CacheService.getListCached(
          cacheDoctype: 'Treasury_master',
          cacheKey: 'master',
          fetch: ErpService.fetchTreasuryList,
        ),
        // Items
        CacheService.getListCached(
          cacheDoctype: 'Item_master',
          cacheKey: 'master',
          fetch: () => ErpService.getList(
            'Item',
            fields: const [
              'name',
              'item_name',
              'item_group',
              'stock_uom',
              'has_batch_no',
              'has_serial_no',
            ],
            limit: 0,
          ),
        ),
        // Warehouses
        CacheService.getListCached(
          cacheDoctype: 'Warehouse_master',
          cacheKey: 'master',
          fetch: () => ErpService.getList(
            'Warehouse',
            filters: const [
              ['disabled', '=', 0],
              ['is_group', '=', 0],
            ],
            fields: const ['name', 'warehouse_name'],
            limit: 1000,
          ),
        ),
        // Price Lists
        CacheService.getListCached(
          cacheDoctype: 'Price List_master',
          cacheKey: 'master',
          fetch: () => ErpService.getList(
            'Price List',
            filters: const [
              ['selling', '=', 1],
            ],
            fields: const ['name'],
            limit: 100,
          ),
        ),
        // Payment Terms Templates
        CacheService.getListCached(
          cacheDoctype: 'Payment Terms Template_master',
          cacheKey: 'master',
          fetch: () => ErpService.getList(
            'Payment Terms Template',
            fields: const ['name', 'template_name'],
            limit: 100,
          ),
        ),
        // Terms and Conditions
        CacheService.getListCached(
          cacheDoctype: 'Terms and Conditions_master',
          cacheKey: 'master',
          fetch: () => ErpService.getList(
            'Terms and Conditions',
            filters: const [
              ['selling', '=', 1],
            ],
            fields: const ['name', 'title'],
            limit: 100,
          ),
        ),
        // Territories
        CacheService.getListCached(
          cacheDoctype: 'Territory_master',
          cacheKey: 'master',
          fetch: () => ErpService.getList(
            'Territory',
            fields: const ['name', 'territory_manager'],
            limit: 500,
          ),
        ),
        // Routes
        CacheService.getListCached(
          cacheDoctype: 'Route_master',
          cacheKey: 'master',
          fetch: () =>
              ErpService.getList('Route', fields: const ['name'], limit: 500),
        ),
        // Customer Groups
        CacheService.getListCached(
          cacheDoctype: 'Customer Group_master',
          cacheKey: 'master',
          fetch: () => ErpService.getList(
            'Customer Group',
            fields: const ['name'],
            limit: 100,
          ),
        ),
        // Customer Types
        CacheService.getListCached(
          cacheDoctype: 'Customer Type_master',
          cacheKey: 'master',
          fetch: () => ErpService.getList(
            'Customer Type',
            fields: const ['name'],
            limit: 100,
          ),
        ),
      ]);
    } catch (_) {}
  }
}
