# Mobile and ERPNext project map

Static audit of Flutter HEAD 999090e and red_app---ERPNEXT/red_app (B below, nested repository HEAD 3b46db7). The mobile HEAD gitlink red_app---ERPNEXT points to 274e0cb and is staged for removal. The nested checkout appeared during review. Compared against ../REDLabs/red_app at 9d6ffd5, the mobile expense, visit, team, permission, customer visibility, sales team and API modules and visit schema match ignoring line endings. hooks.py differs. SSH timed out. Deployed code, site overrides, installed fixtures, mobile_control implementation, core ERPNext/Frappe/HRMS versions, effective permissions and build in screenshots are unknown. Reconcile against the deployed revision before changes. No production records queried.

## Entry and transport

lib/main.dart wires navigation. lib/screens owns screens, lib/widgets shared pickers and log_visit_prompt, lib/services auth, HTTP, cache, prefetch, sync, notifications and PDF generation. lib/local_db holds Drift definitions. B/hooks.py registers document events and permission hooks. B/red_app/doctype holds custom schemas. B/fixtures contains exports. Root OpenAPI files are snapshots.

In lib/services/erp_service.dart getList and getDoc read /api/resource/{DocType} and its named record. createDoc posts, updateDoc puts, submitDoc submits (202-276,522). RPC names below follow /api/method/. Custom methods start with red_app. Auth uses mobile_control.api.api_auth (auth_service.dart 126,200,269,370). Push registration uses red_app.fcm.register_device and unregister_device. Cache reads and stale-while-revalidate may show local data first.

## Screen index

Each row represents lib/screens/{name}_screen.dart. Columns list service calls, literal RPCs and principal documents including indirect operations. Local means no direct ERP request found. Approval set = Customer, Sales Order, Sales Invoice, Payment Entry, Material Request, Stock Entry, Expense Claim and Vehicle Log.

|Screen|Calls|Documents or downstream operation|
|---|---|---|
|access_restricted|clearSession|local session reset|
|account|isBiometricEnabled, logout, setBiometricEnabled|me, logout → session|
|all_sales_invoices|getList, getListStaleWhileRevalidate, getWorkflowDefinition|Sales Invoice|
|all_sales_orders|getList, getListStaleWhileRevalidate, getWorkflowDefinition|Sales Order|
|auth|currentDomain, expireTokens, hasStoredSession, isBiometricEnabled, login, refreshSession, sessionEpoch|login, refresh_token → session|
|customer_registration|createDoc, currentUserId, currentUserRoles, getExpandedUserTerritories, invalidate, resolveCurrentSalesPerson, resolveDefaultCompany, updateDoc|Customer, Sales Person, Territory, Company|
|customer_statement|getDoc, getList, getListCached|GL Entry, dynamic voucher type|
|customer_visits|callMethodList, createDoc, customerPickerSubtitle, getExpandedUserTerritories, getList, isCustomerSelectable, red_app.mobile_visits.list_visits, resolveCurrentSalesPerson|Customer, Customer Visit, Territory, Sales Person → Customer Visit|
|customers|getCustomerCreditStatus, getDoc, getExpandedUserTerritories, getList, getListStaleWhileRevalidate, read|Customer, Territory, credit status|
|document_detail|callMethod, callMethodList, callMethodListPost, callMethodPost, createDoc, currentUserRoles, frappe.model.workflow.apply_workflow, frappe.model.workflow.get_transitions, getAttachments, getCustomerCreditStatus, getDoc, getLastWorkflowTransition, getList, getPaymentEntryForDoc, getWorkflowDefinition, red_app.api.get_document_activity, red_app.api.get_item_tracking, resolveDiscountTier, submitDoc, tryAutoProgress, updateDoc, uploadFile|Comment, Item, Payment Entry, User, dynamic route document, Workflow, File, Sales Invoice, Sales Order|
|due_invoices|getList, getListStaleWhileRevalidate, getUserTerritories|Customer, Sales Invoice, Territory|
|expenses|getDoc, getList, getSearchListCached, resolveCurrentEmployee|Vehicle, Vehicle Log, Vehicle Service Item, Treasury, Employee, Expense Claim Type → mobile_expenses.record_expense → Expense Claim, optional Vehicle Log, Payment Entry|
|home|currentUserRoles, getList, getMonthPerformanceForSalesPerson, me, resolveCurrentSalesPerson|Notification Log, Payment Entry, Sales Invoice, Sales Order, Sales Person, Sales Team|
|issues|createDoc, customerPickerSubtitle, getList, isCustomerSelectable|Customer, Issue, Issue Priority, Issue Type|
|material_request|callMethodList, confirmMaterialReceipt, createDoc, getList, getListStaleWhileRevalidate, red_app.api.get_completed_transfers, red_app.api.get_pending_transfers, resolveCurrentSalesPerson|Item, Material Request, Stock Entry|
|notifications|getList, markNotificationRead|Notification Log|
|onboarding|local|local|
|payment_entry|createDoc, customerPickerSubtitle, getDoc, getExpandedUserTerritories, getList, getOutstandingReferenceDocuments, getSearchListCached, makePaymentEntryFromCustomer, submitDoc|Customer, Payment Entry, Sales Invoice, Treasury, Territory, Payment Entry Reference|
|pending_approvals|callMethodListPost, callMethodPost, frappe.model.workflow.apply_workflow, frappe.model.workflow.get_transitions, getDoc, getList, getListStaleWhileRevalidate, getWorkflowDefinition|approval set, Workflow|
|privacy_policy|local|local|
|sales_invoice|createDoc, customerPickerSubtitle, getAvailableBatches, getAvailableSerialNumbers, getCurrentRepSellingWarehouses, getDoc, getExpandedUserTerritories, getList, getSearchListCached, getSellingSettingsPriceList, isCustomerSelectable, makeSalesInvoiceFromOrder, makeSalesReturn, resolveCurrentSalesPerson, resolveDefaultCompany, savedPriceList, updateDoc|Customer, Item, Item Price, Payment Terms Template, Price List, Sales Invoice, Terms and Conditions, Warehouse, Sales Order, Sales Person, Batch, Serial No|
|sales_order|createDoc, customerPickerSubtitle, getDoc, getExpandedUserTerritories, getList, getSearchListCached, getSellingSettingsPriceList, isCustomerSelectable, resolveCurrentSalesPerson, resolveDefaultCompany, savedPriceList, updateDoc|Customer, Item, Item Price, Payment Terms Template, Price List, Sales Invoice, Sales Order, Terms and Conditions, Warehouse, Sales Person, Territory|
|splash|hasStoredSession|local|
|stock_balance|callMethodList, getAvailableBatches, getAvailableSerialNumbers, red_app.mobile_team.stock_balance|Bin, Warehouse, Item, Batch, Serial No|
|stock_movement|callMethod, currentUserId, currentUserRoles, getDoc, getExpandedUserTerritories, getList, red_app.mobile_team.stock_totals, resolveCurrentSalesPerson|Item, Sales Person, Serial and Batch Entry, Stock Ledger Entry, Territory, Warehouse|
|sync_queue|local|local SyncJobs → replay below|
|team_dashboard|callMethod, red_app.mobile_team.dashboard|Employee, Sales Person, Territory, Customer, Sales Team, Sales Invoice, Expense Claim, Payment Entry, GL Entry|
|treasury|callMethod, fetchTreasuryList, getSearchListCached, red_app.red_app.doctype.treasury.treasury.get_treasury_balances|Treasury, Account|
|treasury_statement|getList|GL Entry, Account|
|welcome|me|me → session|

### Indirect calls

- erp_service.dart 419-434 gets transitions and applies workflow. 1087-1256 covers get_batch_qty, get_party_details, make_sales_invoice, make_sales_return, customer.make_payment_entry, get_outstanding_reference_documents and get_payment_entry. 1304-1410 covers upload_file, stock conversions, red_app.api.confirm_material_receipt and get_customer_credit_status with legacy fallback.
- payment_entry_screen.dart allows a collection with no selected invoice, or more than the selected invoices: the remainder is an unallocated advance on the customer's receivable account. red_app field_operations.collect accepts that since 2026-12-21 and checks allocated + unallocated equals the paid amount. Customer management opens it with the customer preset.
- sales_invoice_screen.dart shows the customer advance (red_app field_operations.customer_advance, same total as Sales Invoice.get_advance_entries, cached as CustomerAdvance) right after the customer is picked, and asks before saving whether to deduct it. Yes sends allocate_advances_automatically=1, so ERPNext fills the advances rows on the draft. Two drafts can point at the same advance; only the first submitted keeps it.
- Visit types are not hard-coded: customer_visits_screen.dart reads them from red_app field_operations.visit_types (the Customer Visit.visit_type options, which live on a Custom Field that duplicates the doctype field), cached as VisitTypes. Server validation reads the same options. The home activity feed shows only the signed-in user's own documents (owner filter).
- Due reminders: red_app due_reminders.send_due_reminders runs daily (Scheduled Job Type, cron 0 9 * * *; the site time zone is Africa/Cairo since 2026-12-22). It calls field_operations.due() as each rep and sends one Notification Log per customer due in two days (custom_delivery_key dedupes, pushed by red_app.fcm). In the app, Account > "مواعيد الاستحقاق في التقويم" syncs the due list into the phone calendar (CalendarService, map cached as CalendarDueEvents), reminding two days before; PrefetchService keeps it current.
- Company identity and print designs belong to the site, never to the app. site_settings.dart keeps them per site address under app support (identity.json, print_bundle.json, features.json) and replaces a copy only by a valid newer answer: red_app.mobile_settings.get_app_settings and red_app.mobile_print.get_print_bundle, both with the stored version, after login and in PrefetchService (home open, reconnect, every 10 min). AppColors.accent comes from there; AppColors.danger is for errors.
- Until a site sends its identity the interface is REDLINE's own (red accent, assets/Icons/web/icon-512.png, name REDLINE); each part gives way to the company's when known. AppLogo draws either without a frame, so it belongs on white; the splash turns white for a company logo. Prints never carry REDLINE's identity.
- print_service.dart is the only way to a PDF. Online it downloads the server's file through the method named in print_methods; a 403 is shown and never worked around. Offline it fills the downloaded Jinja template (print_template_engine.dart) and converts it with the phone's WebView, stamped with the last known state or "مسودة". A site with no designs gets the neutral pdf_builder_service.dart layout. mobile_print.py is in erpnext/red_app_patch; until it is installed on a site, offline prints there use the neutral layout. WebView conversion on a real phone: unknown (not tested).
- Pending approvals takes its bulk actions from get_transitions per selected document; the app holds no action names.
- Custody notices (erpnext/red_app_patch/custody_notices.py; installed on a site when its "Custody notice - ..." Server Scripts exist): when the office submits or cancels a Journal Entry or Payment Entry taking money from a rep's treasury, or a Stock Entry taking goods from custom_car_warehouse, the rep and their region manager each get one Notification Log, pushed by red_app.fcm. Nothing is sent for what the rep made, such as expenses. No app change needed.
- Rep activity notices (erpnext/red_app_patch/rep_activity.py; installed when the "Rep activity - ..." Server Scripts exist): when a rep submits an Expense Claim or Stock Entry, or sends a Sales Order, Sales Invoice, Material Request or Customer out of draft, the region manager, WF - Accounts Manager and WF - General Manager users get an informational Notification Log (custom_field_pending 0), except anyone whose approval turn it already is. Collections and Customer Visits are announced by alex_app.notices, not here. No app change needed.
- Push channels: the app picks the Android channel from the title; " • " means redline_info, which is silent. red_app.fcm.push_title therefore replaces it with " - " in the push (not in the Notification Log) for everything but approval updates, so those use redline_updates_v2 and appear on screen.
- log_visit_prompt.dart 89 creates a separate visit after invoice or collection. A successful payment does not imply a successful visit. expenses_screen.dart enqueues durably, then waits up to 30 s for that job; it reports success or rejection inline and only says "queued" when the server is unreachable. Its header describes an older HRMS flow.

## Offline and recovery

sync_engine.dart 27-152 listens for connectivity changes, starts a drain at initialization and after enqueue. sync_status_service.dart checks ping. One drain selects pending jobs by ascending id, sets inProgress, decodes JSON and dispatches (169-205). Success stores resultDoctype/resultName. Exceptions store failed, lastError and increment retryCount. Interrupted inProgress becomes needsReview on recovery. sync_queue_screen.dart 47-69 allows manual retries. auth_service.dart 152,398 calls clearAllUserData (app_database.dart 37-43 deletes jobs). Preserve unsent work when planning account changes.

- Replay 211-294 handles Sales Order, Sales Invoice, Payment Entry (save draft name then submit), Customer Visit (resolve current salesperson again) and Material Request. 295-406 handles photo uploads, generic calls and customer registration.
- Expense jobs share one POST carrying JSON payload and a persistent 48-hex requestId. B/mobile_expenses.py 12-153 compares owner and payload hash, creates claim, optionally locks Vehicle and submits log, submits claim and pays, then checks the linked payment on replay. Old jobs without a key are rejected locally. Installed unique field and actual transaction behavior are unknown.

- Offline re-entry (1.0.9): lib/services/local_credentials.dart keeps salted PBKDF2 verifiers for the last online password and an optional 4-digit PIN (5 wrong tries remove it). AuthService.login falls back to them only on connectivity/5xx failures for the same domain and user; server rejections are never bypassed. Statements (lib/widgets/ledger_period.dart) are live-only. Customer credit, treasury balances, own vehicles, employee and sales person lookups are cached; prefetch refreshes them every 10 minutes (balances every 3 hours, first 400 customers).

## Permission boundaries

- B/mobile_visits.py 12-48 filters get_all by enabled Sales Person.custom_user plus manager team and excludes cancelled visits. REST creation uses Customer Visit schema permissions (B/red_app/doctype/customer_visit/customer_visit.json 101-173). Read scope does not establish create rights.
- B/mobile_team.py 7-34 requires active Employee. Regional managers get sales descendants plus managed territory descendants, filtered to enabled leaves with active same-company employees. General and system managers start with all enabled leaves. Stock methods 109-158 derive warehouse access separately.
- B/mobile_team_treasury.py lists active leaf treasuries of the manager's own reps (matched by linked employee or allowed user) with balances and a statement, read-only and scoped by team_scope on the server. It grants no Treasury permission, so they stay out of the manager's own list and pickers. App screen: team_treasuries.
- B/mobile_activity.py (copy and offline tests in erpnext/red_app_patch) is read-only: report() gives visits with their point, receipts and sales of a period, due_visits() the customers never visited or overdue under the rep responsible, customer_card() one customer. A rep gets their own work only, a region manager theirs plus the reps below them in the Sales Person tree, a general manager everybody; a rep or customer outside that is refused. Its install() adds a Server Script refusing a field user's visit without a point; run it once per site. App: widgets/activity_report (tab in customer_visits and team_dashboard), due_visits_list, customer_card_sheet, visit_map (OpenStreetMap or, by a button kept on the phone, Esri satellite tiles; pins and route show without them).
- B/mobile_visit.py details() returns one visit's receipts, linked sale, customer contacts and place in the rep's day, with the scope of mobile_activity. A receipt counts as the visit's only when linked or carrying the same paper number; others of that day are listed apart. App: widgets/visit_details, shown by document_detail for Customer Visit, which is what a visit notice opens.
- B/mobile_ledger.py describe() gives the party name and details behind each voucher of a treasury statement, for a treasury the user may open (own, or a rep's with team) and only for vouchers that moved it. App: widgets/ledger_tile in treasury_statement; the statement still shows if it fails.
- B/order_follow_up.py (copy, its two DocTypes and offline tests in erpnext/red_app_patch) runs every ten minutes from alex_app's hooks, controlled from the Single DocType Order Follow Up Settings: it warns about Sales Orders not fully delivered some days after their delivery date, and passes documents waiting for an unavailable region manager on to accounts without recording an approval in the manager's name. It never returns or cancels an order.
- B/staff_orders.py (copy, its three DocTypes and offline tests in erpnext/red_app_patch) backs الأوامر, DocType Staff Order: a manager writes an order, saving it notifies everybody on it, run() repeats it at its times every five minutes from red_app's hooks. The server alone decides who may be chosen: a region manager the enabled reps below them, a general or accounts manager every enabled user. Opening an order marks it seen (kept on the phone and told later when offline); only the sender, general managers and System Managers see who opened it. App: utils/staff_orders, screens staff_orders, staff_order, staff_order_edit, widgets/home_orders on the home screen; notices open /orders/:name.
- B/hooks.py 95-105 invokes sales_team.ensure_sales_team. Lines 150-160 register expense and customer query/document hooks. B/customer_visibility.py 7-40 restricts specific office accounts by territory. Mobile territory filters and workflow buttons are UX controls. Effective linked-record User Permissions are unknown.
- B/mobile_expenses.py 16-121 checks role, active employee, enabled salesperson, workflow, company defaults, treasury read and assignment, account currency, type, vehicle read and assignment, mileage. Internal writes use elevated permissions. Verify these checks with isolated role fixtures.

## Feature inventory and follow-up

The 30 screen files include routed screens and embedded views. See lib/main.dart:65–182. Follow-up backend observations use ../REDLabs/red_app/red_app because the nested checkout was no longer present.

|Area|Existing flow|Requested extension or check|
|---|---|---|
|Access|Splash, onboarding, login, restricted, welcome, profile, privacy|Site-specific Desk restriction and mobile landing|
|Operations|Home, notifications, pending approvals, document detail, sync queue|Actionable versus informational alerts, scoped mail for all workflows|
|Customers|Directory, registration, visits, issues, statement|Current assignment after transfer, date ranges|
|Sales|Order and invoice editors and lists, payments, due invoices|Installments, manager attribution, reconciliation|
|Stock|Material request, pending transfers, receipt, movement and balance|Transfer ownership and receipt messaging|
|Cash and fleet|Treasury, treasury statement, expenses with vehicle picker|Dedicated vehicle screens absent, proposed scope in ISSUES.md|
|Management|Team dashboard and manager home actions|Align role aliases, team and territory visibility|

AndroidManifest.xml:39–44 registers the redapp scheme. lib/main.dart:214–221 currently dispatches a document when both doctype and name are present. A generic Desk-to-home handoff and verified installation fallback are unknown. Existing access-restricted screen runs in Flutter and cannot enforce a browser policy.
