import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'screens/my_expenses_screen.dart';
import 'screens/access_restricted_screen.dart';
import 'screens/account_screen.dart';
import 'screens/auth_screen.dart';
import 'screens/customer_registration_screen.dart';
import 'screens/customer_statement_screen.dart';
import 'screens/customer_visits_screen.dart';
import 'screens/customers_screen.dart';
import 'screens/document_detail_screen.dart';
import 'screens/due_invoices_screen.dart';
import 'screens/expenses_screen.dart';
import 'screens/vehicles_screen.dart';
import 'screens/home_screen.dart';
import 'screens/late_orders_screen.dart';
import 'screens/issues_screen.dart';
import 'screens/material_request_screen.dart';
import 'screens/notifications_screen.dart';
import 'screens/onboarding_screen.dart';
import 'screens/payment_entry_screen.dart';
import 'screens/pending_approvals_screen.dart';
import 'screens/privacy_policy_screen.dart';
import 'screens/sales_invoice_screen.dart';
import 'screens/sales_order_screen.dart';
import 'screens/splash_screen.dart';
import 'screens/staff_order_edit_screen.dart';
import 'screens/staff_order_screen.dart';
import 'screens/staff_orders_screen.dart';
import 'screens/stock_movement_screen.dart';
import 'screens/stock_balance_screen.dart';
import 'screens/sync_queue_screen.dart';
import 'screens/team_dashboard_screen.dart';
import 'screens/team_treasuries_screen.dart';
import 'screens/treasury_screen.dart';
import 'screens/treasury_statement_screen.dart';
import 'screens/welcome_screen.dart';
import 'local_db/app_database.dart';
import 'services/auth_service.dart';
import 'services/background_uploads.dart';
import 'services/calendar_service.dart';
import 'services/photo_uploads.dart';
import 'services/site_settings.dart';
import 'services/sync_engine.dart';
import 'services/notification_route_resolver.dart';
import 'theme/app_theme.dart';
import 'utils/attachment_draft.dart';
import 'utils/companies.dart';
import 'utils/form_draft.dart';
import 'widgets/outage_notice.dart';
import 'widgets/update_gate.dart';
import 'widgets/search_picker.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The stored company identity, so the very first frame already has it.
  try {
    await SiteSettings.instance.loadStored().timeout(
      const Duration(seconds: 3),
    );
  } catch (_) {}
  await Companies.instance.load().timeout(
    const Duration(seconds: 3),
    onTimeout: () {},
  );
  // Touches the singleton so it starts listening for connectivity and
  // attempts to drain any jobs left over from a previous session — before
  // `runApp`, not from inside a widget, so `flutter_test`'s `pumpWidget`
  // (which never calls this `main`) never touches it.
  await BackgroundUploads.start();
  SyncEngine();
  SyncEngine.onQueued = () => unawaited(OutageNotice.show());
  AuthService.beforeClear = CalendarService.forget;
  unawaited(_sweep());
  runApp(const RedErpApp());
}

/// Copies of pictures nobody waits for any more.
Future<void> _sweep() async {
  try {
    await PhotoUploads.sweep(
      AppDatabase.instance,
      await AttachmentDraft.folder(),
      keep: await FormDraft.files(),
    );
  } catch (e) {
    debugPrint('Old attachments not removed: $e');
  }
}

/// Deep-links a tapped push notification straight to its document — same
/// destination the in-app bell (`notifications_screen.dart`) already uses.
/// `_router` is a plain top-level singleton, so this works from anywhere
/// (a background FCM callback included) without needing a `BuildContext`.
Future<void> openDocumentFromNotification(String doctype, String name) async {
  if (!await AuthService.hasStoredSession()) {
    _router.go('/auth');
    return;
  }
  final route = resolveNotificationRoute(doctype, name);
  // Already in front of the user.
  if (_router.routerDelegate.currentConfiguration.isNotEmpty &&
      _router.state.uri == Uri.parse(route)) {
    return;
  }
  _router.push(route);
}

/// From the notice of the background upload, see `BackgroundUploads`.
void openSyncQueue() {
  if (_router.routerDelegate.currentConfiguration.isNotEmpty &&
      _router.state.uri.path == '/sync-queue') {
    return;
  }
  _router.push('/sync-queue');
}

final _router = GoRouter(
  initialLocation: '/',
  routes: [
    GoRoute(path: '/', builder: (context, state) => const SplashScreen()),
    GoRoute(
      path: '/onboarding',
      builder: (context, state) => const OnboardingScreen(),
    ),
    GoRoute(path: '/auth', builder: (context, state) => const AuthScreen()),
    GoRoute(
      path: '/access-restricted',
      builder: (context, state) =>
          AccessRestrictedScreen(message: state.extra as String?),
    ),
    GoRoute(
      path: '/welcome',
      builder: (context, state) => const WelcomeScreen(),
    ),
    GoRoute(path: '/home', builder: (context, state) => const HomeScreen()),
    GoRoute(
      path: '/notifications',
      builder: (context, state) => const NotificationsScreen(),
    ),
    GoRoute(
      path: '/account',
      builder: (context, state) => const AccountScreen(),
    ),
    GoRoute(
      path: '/privacy-policy',
      builder: (context, state) => const PrivacyPolicyScreen(),
    ),
    GoRoute(
      path: '/sales-order',
      builder: (context, state) =>
          SalesOrderScreen(editDoc: state.extra as Map<String, dynamic>?),
    ),
    GoRoute(
      path: '/sales-invoice',
      builder: (context, state) => SalesInvoiceScreen(
        editDoc: state.extra as Map<String, dynamic>?,
        order: state.uri.queryParameters['order'],
      ),
    ),
    GoRoute(
      path: '/payment-entry',
      builder: (context, state) =>
          PaymentEntryScreen(presetCustomer: state.extra as PickedRecord?),
    ),
    GoRoute(path: '/late-orders', builder: (_, _) => const LateOrdersScreen()),
    GoRoute(
      path: '/due-invoices',
      builder: (context, state) => const DueInvoicesScreen(),
    ),
    GoRoute(
      path: '/material-request',
      builder: (context, state) => MaterialRequestScreen(
        initialTab: state.uri.queryParameters['tab'] == '1' ? 1 : 0,
      ),
    ),
    GoRoute(
      path: '/customers',
      builder: (context, state) => const CustomersScreen(),
    ),
    GoRoute(path: '/my-vehicles', builder: (_, _) => const VehiclesScreen()),
    GoRoute(path: '/my-expenses', builder: (_, _) => const MyExpensesScreen()),
    GoRoute(
      path: '/expenses',
      builder: (context, state) => const ExpensesScreen(),
    ),
    GoRoute(path: '/issues', builder: (context, state) => const IssuesScreen()),
    GoRoute(
      path: '/customer-visits',
      builder: (context, state) => const CustomerVisitsScreen(),
    ),
    GoRoute(
      path: '/treasury',
      builder: (context, state) => const TreasuryScreen(),
    ),
    GoRoute(
      path: '/treasury-statement',
      builder: (context, state) {
        final extra = state.extra as Map<String, dynamic>;
        return TreasuryStatementScreen(
          treasuryName: extra['name'] as String,
          account: extra['account'] as String,
          team: extra['team'] == true,
        );
      },
    ),
    GoRoute(
      path: '/customer-registration',
      builder: (context, state) => CustomerRegistrationScreen(
        editDoc: state.extra as Map<String, dynamic>?,
      ),
    ),
    GoRoute(
      path: '/pending-approvals',
      builder: (context, state) => const PendingApprovalsScreen(),
    ),
    GoRoute(
      path: '/stock-movement',
      builder: (context, state) => const StockMovementScreen(),
    ),
    GoRoute(
      path: '/stock-balance',
      builder: (context, state) => const StockBalanceScreen(),
    ),
    GoRoute(path: '/orders', builder: (_, _) => const StaffOrdersScreen()),
    GoRoute(
      path: '/orders/edit',
      builder: (context, state) =>
          StaffOrderEditScreen(order: state.extra as Map<String, dynamic>?),
    ),
    GoRoute(
      path: '/orders/:name',
      builder: (context, state) =>
          StaffOrderScreen(name: state.pathParameters['name']!),
    ),
    GoRoute(
      path: '/team-dashboard',
      builder: (context, state) => const TeamDashboardScreen(),
    ),
    GoRoute(
      path: '/team-treasuries',
      builder: (context, state) => const TeamTreasuriesScreen(),
    ),
    GoRoute(
      path: '/customer-statement/:customer',
      builder: (context, state) => CustomerStatementScreen(
        customer: state.pathParameters['customer']!,
        customerLabel:
            state.uri.queryParameters['label'] ??
            state.pathParameters['customer']!,
      ),
    ),
    GoRoute(
      path: '/document/:doctype/:name',
      builder: (context, state) => DocumentDetailScreen(
        doctype: state.pathParameters['doctype']!,
        name: state.pathParameters['name']!,
      ),
    ),
    GoRoute(
      path: '/sync-queue',
      builder: (context, state) => const SyncQueueScreen(),
    ),
  ],
);

/// Whether what is being written would be lost by leaving the screen now.
bool _fillingForm() =>
    _router.routerDelegate.currentConfiguration.isNotEmpty &&
    const {
      '/sales-order',
      '/sales-invoice',
      '/payment-entry',
      '/material-request',
      '/expenses',
      '/issues',
      '/customers',
      '/customer-visits',
      '/customer-registration',
      '/orders/edit',
    }.contains(_router.state.uri.path);

class RedErpApp extends StatefulWidget {
  const RedErpApp({super.key});

  @override
  State<RedErpApp> createState() => _RedErpAppState();
}

class _RedErpAppState extends State<RedErpApp> {
  late final AppLinks _appLinks;
  StreamSubscription<Uri>? _linkSubscription;

  /// The background task may have changed the queue meanwhile.
  late final _lifecycle = AppLifecycleListener(
    onResume: () {
      AppDatabase.instance.lookAgain();
      unawaited(SyncEngine().drainQueue(now: true));
    },
  );

  @override
  void initState() {
    super.initState();
    _initDeepLinks();
    _lifecycle;
    SiteSettings.instance.addListener(_onSiteChanged);
  }

  /// Company colours are read directly by the screens, not through the theme,
  /// so every mounted one is asked to repaint; nothing loses its state.
  void _onSiteChanged() {
    if (!mounted) return;
    void repaint(Element element) {
      element.markNeedsBuild();
      element.visitChildren(repaint);
    }

    setState(() {});
    (context as Element).visitChildren(repaint);
  }

  void _initDeepLinks() {
    _appLinks = AppLinks();

    // Listen to incoming deep links
    _linkSubscription = _appLinks.uriLinkStream.listen((uri) {
      _handleDeepLink(uri);
    });
  }

  void _handleDeepLink(Uri uri) {
    if (uri.scheme == 'redapp') {
      if (uri.host == 'home') {
        _router.go('/');
        return;
      }
      final doctype = uri.queryParameters['doctype'];
      final name = uri.queryParameters['name'];
      if (doctype != null && name != null) {
        openDocumentFromNotification(doctype, name);
      }
    }
  }

  @override
  void dispose() {
    _linkSubscription?.cancel();
    _lifecycle.dispose();
    SiteSettings.instance.removeListener(_onSiteChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      onGenerateTitle: (_) {
        final company = SiteSettings.instance.identity.companyName;
        return company.isEmpty ? 'REDLINE' : company;
      },
      debugShowCheckedModeBanner: false,
      theme: AppTheme.theme,
      routerConfig: _router,
      builder: (context, child) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: UpdateGate(
            routes: _router.routerDelegate,
            filling: _fillingForm,
            child: OutageNotice(
              onQueue: () => _router.push('/sync-queue'),
              child: child ?? const SizedBox.shrink(),
            ),
          ),
        );
      },
    );
  }
}
