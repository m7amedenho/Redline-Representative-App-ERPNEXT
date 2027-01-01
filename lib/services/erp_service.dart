import 'dart:math';
import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../utils/companies.dart';
import '../utils/arabic_search.dart';
import 'auth_service.dart';
import 'cache_service.dart';
import 'site_settings.dart';

/// Same rationale as `AuthService._hardNetworkTimeout` â€” a Dart-level
/// backstop in case the underlying socket hangs longer than Dio's own
/// connect/receive timeouts actually enforce on some Android networks.
const _hardNetworkTimeout = Duration(seconds: 25);

/// Friendly, Arabic-only error meant to be shown directly to the user.
class ErpException implements Exception {
  const ErpException(
    this.message, {
    this.serverRejected = false,
    this.sessionExpired = false,
    this.statusCode,
  });

  /// HTTP status of a server rejection, when there was one.
  final int? statusCode;

  final String message;
  final bool serverRejected;

  /// True when the access token was rejected AND the silent refresh also
  /// failed â€” the caller should redirect to `/auth` instead of just
  /// showing an error banner.
  final bool sessionExpired;

  @override
  String toString() => message;

  /// True for a network/timeout failure (no response ever came back) â€”
  /// the case an offline-capable screen should queue instead of showing a
  /// raw error. False for a genuine server rejection (`serverRejected`):
  /// the server DID respond, so retrying identically offline-and-later
  /// would just fail the same way â€” that has to surface to the rep now.
  bool get isConnectivityFailure => !serverRejected;
}

/// Generic REST (`/api/resource/<DocType>`) + RPC (`/api/method/...`) client
/// for the ERPNext/Frappe backend, plus typed wrappers for the specific
/// confirmed endpoints used by the sales-rep screens.
///
/// `/api/resource/<DocType>` itself is standard, stable Frappe framework
/// behavior (not guessed) â€” but individual DocTypes' field names are NOT in
/// either OpenAPI spec (those specs only cover `/api/method/...`), so the
/// field names used when building request bodies for Sales Order/Sales
/// Invoice/Material Request/Expense Claim/Vehicle Log are the standard
/// ERPNext field names, not verified against this specific site. See
/// docs/API_INTEGRATION_NOTES.md.
class ErpService {
  ErpService._();

  static Dio? _dio;

  /// Customer rows used by transaction pickers must carry both status
  /// fields. Missing fields means an old/stale cache entry and is treated
  /// as unavailable until it is refreshed, never as implicitly active.
  static bool isCustomerSelectable(Map<String, dynamic> row) {
    if (!row.containsKey('disabled') || !row.containsKey('is_frozen')) {
      return false;
    }
    bool enabledFlag(dynamic value) =>
        value == true || value == 1 || value?.toString() == '1';
    return !enabledFlag(row['disabled']) && !enabledFlag(row['is_frozen']);
  }

  static String customerAvailabilityLabel(Map<String, dynamic> row) {
    bool enabledFlag(dynamic value) =>
        value == true || value == 1 || value?.toString() == '1';
    final disabled = enabledFlag(row['disabled']);
    final frozen = enabledFlag(row['is_frozen']);
    if (disabled && frozen) return 'معطل ومجمد';
    if (disabled) return 'معطل';
    if (frozen) return 'مجمد';
    if (!row.containsKey('disabled') || !row.containsKey('is_frozen')) {
      return 'الحالة غير محدثة';
    }
    return '';
  }

  static String? customerPickerSubtitle(
    Map<String, dynamic> row, {
    String? prefix,
  }) {
    final status = customerAvailabilityLabel(row);
    final parts = <String>[
      if (prefix != null && prefix.trim().isNotEmpty) prefix.trim(),
      if (status.isNotEmpty) status,
    ];
    return parts.isEmpty ? null : parts.join(' • ');
  }

  @visibleForTesting
  static void debugOverrideDio(Dio dio) => _dio = dio;

  static String? get _companyHeader {
    final company = Companies.instance.current;
    return company == null ? null : Uri.encodeComponent(company);
  }

  static Future<Response> _send(
    String method,
    String path, {
    Map<String, dynamic>? query,
    dynamic data,
    Map<String, dynamic>? formParams,
    bool isRetry = false,
    ResponseType? responseType,
    Duration timeout = _hardNetworkTimeout,
  }) async {
    final domain = await AuthService.currentDomain();
    final token = await AuthService.currentAccessToken();

    if (domain == null || token == null) {
      throw const ErpException(
        'لا توجد جلسة محفوظة.',
        serverRejected: true,
        sessionExpired: true,
      );
    }

    final dio = _dio ??= Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 20),
        headers: const {'Accept': 'application/json'},
        validateStatus: (status) => status != null && status < 500,
      ),
    );
    dio.options.baseUrl = domain;

    // Handle both possible shapes Dio can hand back a 4xx in: a normal
    // Response (when `validateStatus` allows it through, as configured
    // above) or a DioException that still carries `.response` (Dio's
    // default behavior). Either way we want the same retry-then-map logic,
    // so this isn't sensitive to exactly how the Dio instance was built.
    Response response;
    try {
      response = await dio
          .request(
            path,
            queryParameters: query,
            data: formParams ?? data,
            options: Options(
              method: method,
              headers: {
                'Authorization': 'Bearer $token',
                // Encoded, for a header carries no Arabic.
                Companies.header: ?_companyHeader,
              },
              contentType: formParams != null
                  ? Headers.formUrlEncodedContentType
                  : null,
              responseType: responseType,
              receiveTimeout: timeout,
            ),
          )
          .timeout(timeout);
    } on DioException catch (e) {
      if (e.response == null) {
        throw _mapDioException(e);
      }
      response = e.response!;
    } on TimeoutException {
      throw const ErpException(
        'انتهت مهلة الاتصال بالخادم، تأكد من الشبكة وحاول مرة أخرى.',
      );
    }

    if (response.statusCode == 401 && !isRetry) {
      try {
        await AuthService.refreshSession();
      } on AuthException catch (error) {
        if (!error.serverRejected) throw ErpException(error.message);
        throw const ErpException(
          'انتهت صلاحية الجلسة، برجاء تسجيل الدخول مرة أخرى.',
          serverRejected: true,
          sessionExpired: true,
        );
      }
      return _send(
        method,
        path,
        query: query,
        data: data,
        formParams: formParams,
        isRetry: true,
        responseType: responseType,
        timeout: timeout,
      );
    }

    if (method == 'GET' && (response.statusCode ?? 0) >= 500) {
      throw ErpException('HTTP ${response.statusCode}');
    }
    if (response.statusCode != null && response.statusCode! >= 400) {
      throw _mapErrorResponse(response);
    }

    return response;
  }

  // ---- Generic REST -------------------------------------------------

  static Future<void> markNotificationRead(String name) async {
    await callMethodPost(
      '/api/method/frappe.desk.doctype.notification_log.notification_log.mark_as_read',
      params: {'docname': name},
    );
  }

  static Future<List<Map<String, dynamic>>> inbox() async =>
      (await CacheService.getListCached(
        cacheDoctype: 'Inbox',
        cacheKey: 'mine',
        fetch: _inbox,
      )).rows;

  static Future<List<Map<String, dynamic>>> _inbox() async {
    if (await isFieldSite) {
      return (await callMethodList(
        '/api/method/red_app.field_delivery.inbox',
      )).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    return getList(
      'Notification Log',
      fields: const [
        'name',
        'subject',
        'read',
        'type',
        'creation',
        'document_type',
        'document_name',
      ],
      orderBy: 'creation desc',
      limit: 100,
    );
  }

  static String newRequestKey() {
    final random = Random.secure();
    return List.generate(
      24,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  /// Whether this site has red_app's field operations — the site says so,
  /// the app knows no address. Throws when it was never asked and cannot be
  /// reached now: guessing could send a document without its request key.
  static Future<bool> get isFieldSite =>
      SiteSettings.instance.hasFieldOperations();

  /// For saving work offline before the site was ever asked: keeps the
  /// request key, which [createDoc] drops again where it is not needed.
  static Future<bool> get mayBeFieldSite async {
    try {
      return await isFieldSite;
    } catch (_) {
      return true;
    }
  }

  static const operations = '/api/method/red_app.field_operations.';
  static Future<Map<String, dynamic>> collect(Map<String, dynamic> data) async {
    final result = await callMethodPost(
      '${operations}collect',
      params: {'payload': jsonEncode(data)},
    );
    try {
      await CacheService.invalidate('DueInvoices');
      await CacheService.invalidate('LedgerV2');
    } catch (_) {}
    return result;
  }

  static Future<Map<String, dynamic>> createDoc(
    String doctype,
    Map<String, dynamic> data,
  ) async {
    if (const {
          'Sales Order',
          'Sales Invoice',
          'Customer Visit',
          'Material Request',
          'Customer',
        }.contains(doctype) &&
        await isFieldSite) {
      final key = data.putIfAbsent('_mobileKey', newRequestKey);
      final clean = Map<String, dynamic>.from(data)
        ..remove('_mobileKey')
        ..remove(localPrintKey);
      final receipt = clean.remove(receiptKey);
      if (receipt != null) {
        final result = await callMethodPost(
          '/api/method/red_app.invoice_receipt.save',
          params: {
            'key': key,
            'payload': jsonEncode(clean),
            'receipt': jsonEncode(receipt),
          },
        );
        try {
          await CacheService.invalidate('DueInvoices');
          await CacheService.invalidate('LedgerV2');
        } catch (_) {}
        return result;
      }
      return callMethodPost(
        '${operations}create',
        params: {'doctype': doctype, 'key': key, 'payload': jsonEncode(clean)},
      );
    }
    if (data[receiptKey] != null) {
      // Never an invoice that silently forgets the money.
      throw const ErpException(
        'هذا الخادم لا يدعم التحصيل مع الفاتورة. سجّل التحصيل من شاشته.',
        serverRejected: true,
      );
    }
    final response = await _send(
      'POST',
      '/api/resource/$doctype',
      data: Map<String, dynamic>.from(data)
        ..remove('_mobileKey')
        ..remove(localPrintKey),
    );
    return _unwrapDoc(response.data);
  }

  /// Part of a queued document meant for printing its draft on the phone
  /// (item names, prices shown to the rep). Never sent to the server.
  static const localPrintKey = '_print';

  /// Part of an invoice: the money taken with it, as versions 2.3.0 to 2.3.2
  /// sent it. Kept for what they left in a queue; the server records both or
  /// neither.
  static const receiptKey = '_receipt';

  static Future<Map<String, dynamic>> updateDoc(
    String doctype,
    String name,
    Map<String, dynamic> data,
  ) async {
    final response = await _send(
      'PUT',
      '/api/resource/$doctype/${Uri.encodeComponent(name)}',
      data: data,
    );
    return _unwrapDoc(response.data);
  }

  /// Submits an already-saved document (docstatus 0 â†’ 1) via the plain
  /// resource PUT endpoint â€” the standard REST mechanism, same one
  /// [updateDoc] already uses for everything else. Only meant for
  /// doctypes this app deliberately submits with NO workflow gate
  /// (Expense Claim, Vehicle Log business rule â€” explicit product
  /// decision, not a shortcut) since a workflow-governed doctype must go
  /// through `apply_workflow` instead to respect its states.
  static Future<Map<String, dynamic>> submitDoc(String doctype, String name) {
    return updateDoc(doctype, name, {'docstatus': 1});
  }

  /// Real server reachability, not just "the phone has a network
  /// interface" â€” a `connectivity_plus` signal alone is a common false
  /// positive on Egyptian mobile networks (captive portals, dead-SIM data)
  /// and tells you nothing about whether THIS specific ERPNext domain is
  /// actually reachable. `frappe.ping` is Frappe's own built-in
  /// unauthenticated health-check method, so this is cheap: no doctype
  /// permission, no meaningful payload. Never throws â€” any failure (no
  /// session, timeout, DNS, 5xx) just means "not reachable right now".
  static Future<bool> ping({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    try {
      final response = await _send('GET', '/api/method/ping').timeout(timeout);
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// `hrms.hr.doctype.vehicle_log.vehicle_log.make_expense_claim` â€”
  /// confirmed real whitelisted method (see the app's own source): computes
  /// `fuel_qty Ã— price + sum(service_detail.expense_amount)`, returns an
  /// unsaved `Expense Claim` dict with `employee`/`vehicle_log` already set
  /// and ONE combined expense row, and throws if a claim already exists
  /// for this Vehicle Log (duplicate-claim guard) or if the computed total
  /// is zero. Callers should replace the single generic row with properly
  /// categorized ones before inserting â€” this method only hands back the
  /// safe linkage + computed total, not the final row shape.
  static Future<Map<String, dynamic>> makeExpenseClaimFromVehicleLog(
    String vehicleLogName,
  ) {
    return callMethod(
      '/api/method/hrms.hr.doctype.vehicle_log.vehicle_log.make_expense_claim',
      params: {'docname': vehicleLogName},
    );
  }

  static Future<Map<String, dynamic>> getDoc(
    String doctype,
    String name,
  ) async {
    final response = await _send(
      'GET',
      '/api/resource/$doctype/${Uri.encodeComponent(name)}',
    );
    return _unwrapDoc(response.data);
  }

  /// The full `Workflow` definition for a DocType â€” the actual ordered list
  /// of states this site configured (`states` child table, DocType
  /// "Workflow Document State", field `state`), used to draw a real
  /// progress stepper instead of showing only the current state in
  /// isolation. `Workflow`/`Workflow Document State`/`Workflow Transition`
  /// are standard Frappe framework DocTypes (not custom to this site), so
  /// their field names are framework knowledge, not a guess â€” but this
  /// site's specific workflow name/state list/order is read live, nothing
  /// hardcoded. Returns null if this DocType has no active workflow.
  static Future<Map<String, dynamic>?> getWorkflowDefinition(
    String doctype,
  ) async {
    try {
      return (await CacheService.getListCached(
        cacheDoctype: 'Workflow_active',
        cacheKey: doctype,
        fetch: () async {
          final matches = await getList(
            'Workflow',
            filters: [
              ['document_type', '=', doctype],
              ['is_active', '=', 1],
            ],
            fields: const ['name'],
            limit: 1,
          );
          final name = matches.firstOrNull?['name'] as String?;
          return [if (name != null) await getDoc('Workflow', name)];
        },
      )).rows.firstOrNull;
    } catch (_) {
      return null;
    }
  }

  /// The moves of a document so far and who has it now. Null on a site
  /// without the method, or with no connection and no saved copy.
  static Future<
    ({
      List<({String from, String to, String by, DateTime? at})> moves,
      List<String> holders,
      Map<String, List<String>> ahead,
      Map<String, Uint8List> pictures,
    })?
  >
  getDocumentPath(String doctype, String name) async {
    try {
      final row = (await CacheService.getListCached(
        cacheDoctype: 'DocumentPath',
        cacheKey: '$doctype|$name',
        fetch: () async => [
          await callMethod(
            '/api/method/red_app.document_path.path',
            params: {'doctype': doctype, 'name': name},
          ),
        ],
      )).rows.first;
      return (
        moves: [
          for (final move in row['moves'] as List)
            (
              from: '${(move as Map)['from']}',
              to: '${move['to']}',
              by: '${move['by']}',
              at: DateTime.tryParse('${move['at']}'),
            ),
        ],
        holders: [for (final holder in row['holders'] as List) '$holder'],
        ahead: {
          for (final MapEntry(:key, :value)
              in (row['ahead'] as Map? ?? const {}).entries)
            '$key': [for (final person in value as List) '$person'],
        },
        pictures: {
          for (final MapEntry(:key, :value)
              in (row['pictures'] as Map? ?? const {}).entries)
            '$key': base64Decode('$value'),
        },
      );
    } catch (_) {
      return null;
    }
  }

  /// The state immediately before the document's current `workflow_state`,
  /// plus who actually made that change â€” both read from the document's
  /// real `Version` audit trail (standard Frappe framework DocType, same
  /// mechanism that previously confirmed a real docstatus/workflow_state
  /// jump on `SAL-ORD-2026-00009`). Used to correct the approval-progress
  /// stepper when the current state was reached by a branch (e.g. a
  /// manager's "Ø·Ù„Ø¨ ØªØ¹Ø¯ÙŠÙ„" sending the document back to a shared revision
  /// state from one of several possible steps) rather than the next state
  /// in the states list, and to show who actually took that action â€” never
  /// hardcoded, always this specific document's own history. Returns null
  /// on any failure or if no state-changing Version exists yet â€” callers
  /// must treat null as "assume a normal adjacent transition", never as an
  /// error.
  static Future<({String fromState, String? actor})?> getLastWorkflowTransition(
    String doctype,
    String name,
  ) async {
    try {
      final versions = await getList(
        'Version',
        filters: [
          ['ref_doctype', '=', doctype],
          ['docname', '=', name],
        ],
        fields: const ['data', 'owner'],
        orderBy: 'creation desc',
        limit: 20,
      );
      for (final version in versions) {
        final raw = version['data'];
        if (raw is! String) continue;
        final parsed = jsonDecode(raw);
        final changed = parsed is Map ? parsed['changed'] : null;
        if (changed is! List) continue;
        for (final entry in changed) {
          if (entry is List &&
              entry.length >= 2 &&
              entry[0] == 'workflow_state') {
            final fromState = entry[1]?.toString();
            if (fromState == null) return null;
            return (fromState: fromState, actor: version['owner'] as String?);
          }
        }
      }
    } catch (_) {
      // Fails open to null â€” the stepper just falls back to treating the
      // transition as a normal adjacent one.
    }
    return null;
  }

  /// Best-effort: this app has no notion of "the current company" (multi-
  /// company ERPNext sites need one explicitly), so it falls back to
  /// whichever `Company` record comes back first â€” correct for the common
  /// single-company setup, not guaranteed on a multi-company site.
  static Future<String?> resolveDefaultCompany() async {
    final chosen = Companies.instance.current;
    if (chosen != null) return chosen;
    try {
      final companies = await getList(
        'Company',
        fields: const ['name'],
        limit: 1,
      );
      if (companies.isEmpty) return null;
      return companies.first['name'] as String?;
    } catch (_) {
      return null;
    }
  }

  /// Best-effort: right after creating a document, try to move it past
  /// Draft immediately â€” matching this app's "swipe = send" UX (the swipe
  /// button already says "send", not "save") instead of silently leaving
  /// every create stuck as a draft that needs a separate manual step.
  ///
  /// Uses whatever workflow is configured on this DocType (confirmed
  /// generic endpoints `frappe.model.workflow.get_transitions`/
  /// `apply_workflow`). If there's more than one available next action,
  /// this does NOT guess which one means "send" â€” it leaves the document
  /// as-is so the user picks on [DocumentDetailScreen] instead of the app
  /// silently taking the wrong branch on a multi-step approval workflow.
  /// Only falls back to a plain `docstatus` submit when there is truly no
  /// workflow at all (`get_transitions` returned nothing) and the document
  /// is still a draft.
  ///
  /// Never throws â€” the create itself already succeeded, so a failure here
  /// always still returns the (unchanged) `doc`. But it DOES report the
  /// real failure via `error` instead of swallowing it: a caller that only
  /// looked at "did workflow_state change" and showed a generic "ØªØ¹Ø°Ø±
  /// Ø¥Ø±Ø³Ø§Ù„ Ø§Ù„Ù…Ø³ØªÙ†Ø¯" on failure was hiding genuinely useful causes (e.g. a
  /// real insufficient-stock error from a `update_stock` invoice) behind
  /// that one meaningless message â€” confirmed from a real report where
  /// that's exactly what happened.
  static Future<({Map<String, dynamic> doc, Object? error})> tryAutoProgress(
    String doctype,
    Map<String, dynamic> doc,
  ) async {
    // `get_transitions` itself can throw outright for a DocType with no
    // workflow configured at all â€” it's not guaranteed to just return an
    // empty list. Treating that failure as "no workflow" (same as an empty
    // list) rather than "give up entirely" is what makes the plain-submit
    // fallback below actually run for non-workflow DocTypes â€” previously a
    // thrown exception here skipped the fallback too and left the document
    // stuck in Draft, which is the exact bug being fixed.
    List<String> actions = const [];
    try {
      final transitions = await callMethodListPost(
        '/api/method/frappe.model.workflow.get_transitions',
        params: {'doc': jsonEncode(doc)},
      );
      actions = transitions
          .whereType<Map>()
          .map((t) => t['action']?.toString())
          .whereType<String>()
          .toList();
    } catch (_) {
      actions = const [];
    }

    try {
      if (actions.length == 1) {
        final updated = await callMethodPost(
          '/api/method/frappe.model.workflow.apply_workflow',
          params: {'doc': jsonEncode(doc), 'action': actions.first},
        );
        if (updated.isNotEmpty) return (doc: updated, error: null);
      } else if (actions.isEmpty && doc['docstatus'] == 0) {
        // `get_transitions` returning nothing is NOT proof this DocType has
        // no workflow â€” it also comes back empty on a transient failure
        // (network hiccup, a stale/partial local `doc`, a transition whose
        // `condition` didn't evaluate as expected) even when a real,
        // multi-step approval workflow IS configured. Blindly submitting
        // (`docstatus: 1`) in that case is catastrophic: Frappe's own
        // docstatusâ†”workflow_state sync then snaps `workflow_state` to
        // whichever state is mapped to docstatus 1 â€” typically the FINAL
        // approved state â€” completely skipping every approval step in
        // between. Confirmed on a real document via its Version audit log
        // (a single update changed docstatus 0â†’1 and workflow_state
        // "Ù…Ø³ÙˆØ¯Ø©"â†’"Ù…Ø¹ØªÙ…Ø¯ Ù†Ù‡Ø§Ø¦ÙŠØ§" together, with no intermediate
        // apply_workflow step). So the plain-submit fallback is only safe
        // once a real `Workflow` definition for this DocType is POSITIVELY
        // confirmed NOT to exist â€” deliberately not reusing
        // [getWorkflowDefinition] here, since that helper fails open (`null`
        // = "no workflow") on any error too, same class of bug as above:
        // a transient failure fetching the Workflow list would otherwise
        // still let this fallback fire. Here, any failure to confirm keeps
        // `confirmedNoWorkflow` false â€” "unknown" is treated the same as
        // "a workflow exists", never as license to submit.
        var confirmedNoWorkflow = false;
        try {
          final matches = await getList(
            'Workflow',
            filters: [
              ['document_type', '=', doctype],
              ['is_active', '=', 1],
            ],
            fields: const ['name'],
            limit: 1,
          );
          confirmedNoWorkflow = matches.isEmpty;
        } catch (_) {
          confirmedNoWorkflow = false;
        }
        if (confirmedNoWorkflow) {
          final name = doc['name'] as String?;
          if (name != null) {
            final updated = await updateDoc(doctype, name, {'docstatus': 1});
            return (doc: updated, error: null);
          }
        }
      }
    } catch (e) {
      // The create itself already succeeded â€” the document is never lost â€”
      // but the real reason THIS step failed (e.g. a workflow permission
      // restriction, or a genuine business-rule rejection like
      // insufficient stock) is reported back instead of discarded.
      return (doc: doc, error: e);
    }
    return (doc: doc, error: null);
  }

  static Future<List<Map<String, dynamic>>> fetchTreasuryList() => getList(
    'Treasury',
    filters: const [
      ['is_group', '=', 0],
    ],
    fields: const [
      'name',
      'treasury_name',
      'treasury_type',
      'currency',
      'mode_of_payment',
      'account',
      'is_active',
    ],
    limit: 0,
  );

  static Future<List<Map<String, dynamic>>> getList(
    String doctype, {
    List<List<dynamic>>? filters,
    List<List<dynamic>>? orFilters,
    List<String>? fields,
    int limit = 50,
    String? orderBy,
  }) async {
    final query = <String, dynamic>{'limit_page_length': limit};
    if (filters != null) query['filters'] = jsonEncode(filters);
    if (orFilters != null) query['or_filters'] = jsonEncode(orFilters);
    if (fields != null) query['fields'] = jsonEncode(fields);
    if (orderBy != null) query['order_by'] = orderBy;

    final response = await _send('GET', '/api/resource/$doctype', query: query);
    final data = response.data;
    if (data is Map && data['data'] is List) {
      return List<Map<String, dynamic>>.from(
        (data['data'] as List).map((e) => Map<String, dynamic>.from(e as Map)),
      );
    }
    return const [];
  }

  /// [getDoc] for reading: with no connection, the copy saved on the phone
  /// when it was last read, and when that was.
  static Future<({Map<String, dynamic> doc, DateTime? savedAt})> getDocSaved(
    String doctype,
    String name,
  ) async {
    final result = await CacheService.getListCached(
      cacheDoctype: savedDocs,
      cacheKey: '$doctype|$name',
      fetch: () async => [await getDoc(doctype, name)],
    );
    return (
      doc: result.rows.firstOrNull ?? const <String, dynamic>{},
      savedAt: result.fromCache ? result.cachedAt : null,
    );
  }

  static const savedDocs = 'Saved_documents';

  /// [getList] for reading: with no connection, what the same question was
  /// answered last.
  static Future<List<Map<String, dynamic>>> getListSaved(
    String doctype, {
    List<List<dynamic>>? filters,
    List<String>? fields,
    int limit = 50,
    String? orderBy,
  }) async => (await CacheService.getListCached(
    cacheDoctype: 'Saved_$doctype',
    cacheKey: jsonEncode([filters, fields, limit, orderBy]),
    fetch: () => getList(
      doctype,
      filters: filters,
      fields: fields,
      limit: limit,
      orderBy: orderBy,
    ),
  )).rows;

  /// Always asked of the server: an upload cut off decides by it whether its
  /// file arrived. Files attached to one readable document, newest first. Used by the
  /// document detail screen's shared attachment preview for invoices,
  /// customers, payments, and the rest of the app's document types.
  static Future<List<Map<String, dynamic>>> getAttachments(
    String doctype,
    String name,
  ) => getList(
    'File',
    filters: [
      ['attached_to_doctype', '=', doctype],
      ['attached_to_name', '=', name],
    ],
    fields: const ['name', 'file_name', 'file_url', 'is_private', 'creation'],
    orderBy: 'creation desc',
    limit: 100,
  );

  // ---- Generic RPC (/api/method/...) ---------------------------------

  static Future<Map<String, dynamic>> callMethod(
    String path, {
    Map<String, dynamic>? params,
  }) async {
    final response = await _send('GET', path, query: params);
    return _unwrapDoc(response.data);
  }

  /// A finished PDF made by the server. Rendering one takes it a while, so
  /// this waits longer than ordinary calls.
  static Future<Uint8List> callPdf(
    String method, {
    required Map<String, dynamic> params,
  }) async {
    final response = await _send(
      'GET',
      '/api/method/$method',
      query: params,
      responseType: ResponseType.bytes,
      timeout: const Duration(seconds: 60),
    );
    final data = response.data;
    if (data is List<int> &&
        data.length > 4 &&
        String.fromCharCodes(data.take(4)) == '%PDF') {
      return Uint8List.fromList(data);
    }
    throw const ErpException('لم يُرجع الخادم ملف PDF صالحًا.');
  }

  /// The content of an attached file, by its `file_url`.
  static Future<Uint8List> fileBytes(String url) async {
    final response = await _send(
      'GET',
      url,
      responseType: ResponseType.bytes,
      timeout: const Duration(minutes: 2),
    );
    return Uint8List.fromList((response.data as List).cast<int>());
  }

  /// Same as [callMethod] but for RPCs whose payload is a bare JSON array
  /// rather than an object (e.g. `get_outstanding_reference_documents`).
  static Future<List<dynamic>> callMethodList(
    String path, {
    Map<String, dynamic>? params,
  }) async {
    final response = await _send('GET', path, query: params);
    final data = response.data;
    dynamic inner = data;
    if (data is Map) {
      inner = data['message'] ?? data['data'];
    }
    if (inner is List) return inner;
    return const [];
  }

  /// Same as [callMethod], but sends `params` as a POST form body instead of
  /// a GET query string. Required for RPCs whose params can carry a full
  /// document JSON (e.g. `get_transitions`/`apply_workflow` with a real
  /// Sales Order's `doc`) â€” confirmed live that a real order (items +
  /// payment schedule, several KB once its Arabic text is percent-encoded)
  /// sent via GET gets rejected by the server's front-end proxy with a
  /// bare `414 Request-URI Too Large` before Frappe even sees it, which is
  /// what was silently surfacing as "ØªØ¹Ø°Ø± Ø¥Ø±Ø³Ø§Ù„ Ø§Ù„Ù…Ø³ØªÙ†Ø¯" in the app. A
  /// POST body has no such length limit.
  static Future<Map<String, dynamic>> callMethodPost(
    String path, {
    Map<String, dynamic>? params,
  }) async {
    final response = await _send('POST', path, formParams: params ?? const {});
    return _unwrapDoc(response.data);
  }

  /// POST counterpart of [callMethodList] â€” see [callMethodPost].
  static Future<List<dynamic>> callMethodListPost(
    String path, {
    Map<String, dynamic>? params,
  }) async {
    final response = await _send('POST', path, formParams: params ?? const {});
    final data = response.data;
    dynamic inner = data;
    if (data is Map) {
      inner = data['message'] ?? data['data'];
    }
    if (inner is List) return inner;
    return const [];
  }

  /// Fallback price list when a customer has no `default_price_list` of
  /// their own: the site-wide `Selling Settings.selling_price_list` (a
  /// standard singleton DocType). NOT `get_party_details`'s `price_list`
  /// key â€” that call needs a `company` we don't have in this app, and
  /// silently omits pricing without one. Callers should read
  /// `Customer.default_price_list` first (already fetched alongside
  /// `credit_limit` wherever a customer is picked) and only call this when
  /// that's empty.
  static Future<String?> getSellingSettingsPriceList() async {
    try {
      final settings = await getDoc('Selling Settings', 'Selling Settings');
      final sitePriceList = settings['selling_price_list'] as String?;
      if (sitePriceList != null && sitePriceList.isNotEmpty) {
        return sitePriceList;
      }
    } catch (_) {
      // Ignored â€” pricing just stays unavailable.
    }
    return null;
  }

  /// Territories the current user can see. Tries three independent,
  /// individually fault-tolerant layers â€” a failure in one (e.g. a role
  /// without read access) falls through to the next rather than aborting
  /// the whole lookup, since a real rep account was confirmed to NOT have
  /// read permission on `User Permission` (layer 1 below), which used to
  /// take down the entire method including the layers that do work for
  /// that account. Never returns an exception's text as if it were a real
  /// territory â€” any layer that fails just contributes nothing.
  ///
  /// 1. Standard Frappe `User Permission` doctype (`allow: "Territory"`) â€”
  ///    confirmed live against the real server for an account that CAN
  ///    read it (a rep with a single assigned territory gets back exactly
  ///    one `for_value`).
  /// 2. `Territory.territory_manager` (standard field) or
  ///    `Territory.custom_sales_person` (custom field added this round) â€”
  ///    either pointing at the current user's own `Sales Person` record.
  /// 3. Last resort: a `Territory` whose name contains the Sales Person's
  ///    name (e.g. "Ø®Ø· Ø±Ø´Ø§Ø¯ Ø³Ø¹ÙŠØ¯" for "Ø±Ø´Ø§Ø¯ Ø³Ø¹ÙŠØ¯").
  ///
  /// Used only to decide whether a territory-filter picker is worth
  /// showing at all (more than one result) â€” the server's own permission
  /// engine still does the actual enforcement everywhere else in this app,
  /// this is purely a UI convenience for reps who legitimately see more
  /// than one territory.
  /// Confirmed real bug this guards against: on a weak connection, every
  /// `getList` call below used to fail silently (caught and ignored so the
  /// *other* resolution layer still got a chance to run), so a genuine
  /// network hiccup and "this rep truly has zero territories" both ended up
  /// returning the same empty list â€” and every caller reads an empty list
  /// as "no filter", so a rep briefly saw every customer/order in the
  /// system instead of just their own territory. Now each layer's failure
  /// is checked: if it was a connectivity failure (not a real permission
  /// rejection) AND nothing was resolved, this throws instead of returning
  /// `[]` â€” [getExpandedUserTerritories] below catches that at the cache
  /// layer and falls back to the last successfully resolved list instead.
  static Future<List<String>> getUserTerritories() async {
    final territories = <String>{};
    var hadConnectivityFailure = false;

    try {
      final userId = await AuthService.currentUserId();
      if (userId != null) {
        final rows = await getList(
          'User Permission',
          filters: [
            ['user', '=', userId],
            ['allow', '=', 'Territory'],
          ],
          fields: const ['for_value'],
          limit: 50,
        );
        for (final r in rows) {
          final val = r['for_value']?.toString();
          if (val != null) territories.add(val);
        }
      }
    } catch (e) {
      // This account may simply not have read access to User Permission â€”
      // fall through to the Territory-based layers below either way, but
      // remember if this specifically looked like a dropped connection.
      if (e is ErpException && e.isConnectivityFailure) {
        hadConnectivityFailure = true;
      }
    }

    try {
      final salesPerson = await resolveCurrentSalesPerson();
      if (salesPerson != null) {
        final managerRows = await getList(
          'Territory',
          filters: [
            ['territory_manager', '=', salesPerson],
          ],
          fields: const ['name'],
          limit: 50,
        );
        for (final r in managerRows) {
          final val = r['name']?.toString();
          if (val != null) territories.add(val);
        }

        final customRows = await getList(
          'Territory',
          filters: [
            ['custom_sales_person', '=', salesPerson],
          ],
          fields: const ['name'],
          limit: 50,
        );
        for (final r in customRows) {
          final val = r['name']?.toString();
          if (val != null) territories.add(val);
        }
      }
    } catch (e) {
      // Best-effort â€” whatever layer 1 already found is still returned.
      if (e is ErpException && e.isConnectivityFailure) {
        hadConnectivityFailure = true;
      }
    }

    if (territories.isEmpty && hadConnectivityFailure) {
      throw const ErpException('تعذر تحديد مناطقك - تحقق من الاتصال بالإنترنت');
    }

    return territories.toList();
  }

  /// [getUserTerritories] expanded to every DESCENDANT territory (any depth,
  /// via the real NestedSet `lft`/`rgt` bounds) â€” a rep under a region
  /// manager sits in a sub-territory (e.g. "Ø®Ø· Ø±Ø´Ø§Ø¯ Ø³Ø¹ÙŠØ¯" under "ÙˆØ¬Ù‡ Ø¨Ø­Ø±ÙŠ"),
  /// not literally the manager's own territory name, so a manager-scoped
  /// query needs every territory below theirs, not just an exact-name match.
  /// For a rep with no sub-territories this is a no-op (their own leaf
  /// territory has no descendants) â€” safe to use unconditionally everywhere
  /// a customer/document list is scoped by territory, not just in
  /// manager-only screens.
  /// Wrapped in [CacheService] keyed per user: a connectivity failure
  /// anywhere in here (the base [getUserTerritories] call now throws on one
  /// instead of returning `[]`, same as a failure in the expansion queries
  /// below) falls back to the LAST successfully resolved expanded set
  /// instead of silently collapsing to "no territories" â€” which every
  /// caller in this app reads as "no filter, show everything". Only the
  /// very first resolution ever (no cache yet, e.g. right after a fresh
  /// install with no network) can still propagate the failure â€” every
  /// caller must treat that as a real error, never as "proceed unfiltered".
  static Future<List<String>> getExpandedUserTerritories({
    bool refresh = false,
  }) async {
    final userId = await AuthService.currentUserId() ?? 'unknown';
    if (!refresh) {
      final saved = await CacheService.read('_ExpandedUserTerritories', userId);
      if (saved != null) {
        return saved.rows.map((r) => r['t'] as String).toList();
      }
    }
    final result = await CacheService.getListCached(
      cacheDoctype: '_ExpandedUserTerritories',
      cacheKey: userId,
      fetch: () async {
        final territories = await getUserTerritories();
        if (territories.isEmpty) return const [];

        final allTerritoryNames = Set<String>.from(territories);
        final territoryRows = await getList(
          'Territory',
          filters: [
            ['name', 'in', territories],
          ],
          fields: const ['name', 'lft', 'rgt'],
          limit: territories.length,
        );
        for (final row in territoryRows) {
          final lft = row['lft'] as num?;
          final rgt = row['rgt'] as num?;
          if (lft == null || rgt == null) continue;
          final descendants = await getList(
            'Territory',
            filters: [
              ['lft', '>', lft],
              ['rgt', '<', rgt],
            ],
            fields: const ['name'],
            limit: 0,
          );
          allTerritoryNames.addAll(
            descendants.map((d) => d['name'] as String?).whereType<String>(),
          );
        }
        return allTerritoryNames.map((t) => {'t': t}).toList();
      },
    );
    return result.rows.map((r) => r['t'] as String).toList();
  }

  /// The `Sales Person` record linked to the current user â€” tries the
  /// reliable `custom_user` field first (Link â†’ User, added this round),
  /// then falls back to matching `sales_person_name` against the user's
  /// own `full_name`/`first_name` for records not backfilled yet. Each
  /// layer is independently fault-tolerant, same rationale as
  /// [getUserTerritories]. Never returns an exception's text as if it were
  /// a real Sales Person name â€” returns null (never blocks document
  /// creation) on any failure or when nothing matches.
  static Future<String?> resolveCurrentSalesPerson() async {
    final user = await AuthService.currentUserId();
    if (user == null) return null;
    try {
      // Cached so offline work (visits, orders) still resolves the rep.
      final rows = (await CacheService.getListCached(
        cacheDoctype: 'Sales Person_self',
        cacheKey: user,
        fetch: () => getList(
          'Sales Person',
          filters: [
            ['custom_user', '=', user],
            ['enabled', '=', 1],
          ],
          fields: const ['name'],
          limit: 2,
        ),
      )).rows;
      if (rows.length == 1) return rows.single['name'] as String?;
    } on ErpException catch (e) {
      if (e.sessionExpired) rethrow;
    }
    return null;
  }

  /// The `Employee` record linked to the current user, via the standard
  /// `Employee.user_id` field (confirmed real field, not a custom one) â€”
  /// needed anywhere a doctype requires `employee` directly (Vehicle Log,
  /// Expense Claim) rather than `Sales Person`. Same fail-safe contract as
  /// [resolveCurrentSalesPerson]: never throws, returns null on any
  /// failure or no match rather than blocking document creation.
  static Future<String?> resolveCurrentEmployee() async {
    try {
      final userId = await AuthService.currentUserId();
      if (userId == null) return null;
      final rows = (await CacheService.getListCached(
        cacheDoctype: 'Employee_self',
        cacheKey: userId,
        fetch: () => getList(
          'Employee',
          filters: [
            ['user_id', '=', userId],
            ['status', '=', 'Active'],
          ],
          fields: const ['name'],
          limit: 1,
        ),
      )).rows;
      if (rows.isNotEmpty) return rows.first['name'] as String?;
    } catch (_) {
      // Ignored â€” caller treats null as "couldn't resolve, don't block".
    }
    return null;
  }

  static bool vehicleAssignedTo(Map<String, dynamic> row, String? employee) =>
      employee != null &&
      employee.trim().isNotEmpty &&
      row['employee'] == employee;

  static Future<List<Map<String, dynamic>>> myVehicles({
    String query = '',
  }) async {
    final epoch = AuthService.sessionEpoch;
    final employee = await resolveCurrentEmployee();
    if (employee == null ||
        employee.trim().isEmpty ||
        epoch != AuthService.sessionEpoch) {
      return [];
    }
    // The full assigned list is cached (offline-capable); search filters it
    // locally, so the picker works with no connection too.
    final rows = (await CacheService.getListCached(
      cacheDoctype: 'Vehicle_mine',
      cacheKey: employee,
      fetch: () => getList(
        'Vehicle',
        filters: [
          ['employee', '=', employee],
        ],
        fields: const [
          'name',
          'license_plate',
          'make',
          'model',
          'employee',
          'last_odometer',
          'fuel_type',
        ],
        limit: 100,
      ),
    )).rows;
    if (epoch != AuthService.sessionEpoch) return [];
    return arabicSearch(
      rows.where((row) => vehicleAssignedTo(row, employee)),
      query,
      (row) => '${row['license_plate'] ?? ''} ${row['name']}',
    );
  }

  /// This month's target vs. actual for one `Sales Person` â€” reusable for
  /// both the rep's own performance card and a region manager's team
  /// dashboard (called once per rep in their team). `targetAmount` is the
  /// rep's ANNUAL target (`Sales Person.targets`, real ERPNext field,
  /// summed across every row for the current Fiscal Year) divided evenly
  /// across 12 months. `Target Detail.distribution_id` (Link â†’
  /// `Monthly Distribution`, standard ERPNext monthly-percentage template)
  /// is genuinely mandatory server-side, so every target actually saved on
  /// this server necessarily has one attached â€” an "ØªÙˆØ²ÙŠØ¹ Ù…ØªØ³Ø§ÙˆÙ" (Equal
  /// Distribution, ~8.33%/month) template was created for exactly this so
  /// managers can save targets at all. An even 12-way split here matches
  /// that template's own math exactly, without an extra round trip to
  /// re-derive it per rep â€” not a shortcut around a missing feature. Null
  /// `targetAmount` means no target is configured at all for this rep this
  /// year â€” callers must show that as "no target set", never as a 0/0
  /// (misleadingly implies a target of zero was met). `achievedAmount` is
  /// real submitted Sales Invoice totals this calendar month, attributed
  /// by `owner` (there's no Permission Query Script on Sales Invoice to
  /// lean on â€” see docs â€” so this filters explicitly rather than trusting
  /// an unfiltered list). Returns null only on total failure to even load
  /// the Sales Person doc.
  static Future<({num? targetAmount, num achievedAmount})?>
  getMonthPerformanceForSalesPerson(String salesPersonName) async {
    try {
      final spDoc = await getDoc('Sales Person', salesPersonName);
      final userId = spDoc['custom_user'] as String?;

      num? monthlyTarget;
      final targets = spDoc['targets'];
      if (targets is List) {
        final today = DateTime.now().toIso8601String().split('T').first;
        final fiscalYears = await getList(
          'Fiscal Year',
          filters: [
            ['year_start_date', '<=', today],
            ['year_end_date', '>=', today],
          ],
          fields: const ['name'],
          limit: 1,
        );
        final currentFY = fiscalYears.isNotEmpty
            ? fiscalYears.first['name'] as String?
            : null;
        if (currentFY != null) {
          num annualSum = 0;
          var found = false;
          for (final row in targets.whereType<Map>()) {
            if (row['fiscal_year'] == currentFY) {
              final amt = row['target_amount'] as num?;
              if (amt != null) {
                annualSum += amt;
                found = true;
              }
            }
          }
          if (found) monthlyTarget = annualSum / 12;
        }
      }

      num achieved = 0;
      if (userId != null) {
        final now = DateTime.now();
        final firstOfMonth = DateTime(
          now.year,
          now.month,
          1,
        ).toIso8601String().split('T').first;
        final invoices = await getList(
          'Sales Invoice',
          filters: [
            ['owner', '=', userId],
            ['docstatus', '=', 1],
            ['posting_date', '>=', firstOfMonth],
          ],
          fields: const ['grand_total'],
          limit: 500,
        );
        for (final inv in invoices) {
          achieved += (inv['grand_total'] as num?) ?? 0;
        }
      }

      return (targetAmount: monthlyTarget, achievedAmount: achieved);
    } catch (_) {
      return null;
    }
  }

  /// Best-effort "who's this employee's manager" resolution for
  /// `Expense Claim.expense_approver` â€” that field is a Link to **User**
  /// (confirmed), not Employee, so this is a real two-hop lookup:
  /// `Employee.reports_to` (the manager's Employee record) â†’ that
  /// manager's own `user_id`. Purely a documentation/record field in this
  /// app (no approval gate is built on it, by explicit design), so a
  /// failure or missing manager just means the field stays empty â€” never
  /// blocks the expense from being recorded.
  static Future<String?> resolveExpenseApprover(String employeeName) async {
    try {
      final employee = await getDoc('Employee', employeeName);
      final managerEmployee = employee['reports_to'] as String?;
      if (managerEmployee == null || managerEmployee.isEmpty) return null;
      final manager = await getDoc('Employee', managerEmployee);
      return manager['user_id'] as String?;
    } catch (_) {
      return null;
    }
  }

  /// `Company.cost_center` (default cost center) and
  /// `Company.default_payable_account` â€” both confirmed real fields,
  /// resolved via the employee's own `Company` since a bare REST insert of
  /// `Expense Claim` never gets Desk client JS's usual auto-fill for
  /// either. Both are genuinely required for the server to actually post
  /// GL entries for a paid Expense Claim (confirmed live: omitting
  /// `cost_center` on the expense line throws, and omitting
  /// `payable_account` fails GL entry construction even when
  /// `is_paid=1` bypasses the payable leg itself). Returns nulls on any
  /// failure â€” caller decides whether that's fatal.
  static Future<({String? costCenter, String? payableAccount})>
  resolveExpenseAccountingDefaults(String employeeName) async {
    try {
      final employee = await getDoc('Employee', employeeName);
      final company = employee['company'] as String?;
      if (company == null) return (costCenter: null, payableAccount: null);
      final companyDoc = await getDoc('Company', company);
      return (
        costCenter: companyDoc['cost_center'] as String?,
        payableAccount: companyDoc['default_payable_account'] as String?,
      );
    } catch (_) {
      return (costCenter: null, payableAccount: null);
    }
  }

  /// The current rep's own stock warehouses â€” `Sales Person.custom_car_warehouse`
  /// (Ù…Ø®Ø²Ù† Ø§Ù„Ø³ÙŠØ§Ø±Ø© Ø§Ù„Ø´Ø®ØµÙŠ) + `custom_transit_warehouse` (Ù…Ø®Ø²Ù† Ø§Ù„ØªØ±Ø§Ù†Ø²ÙŠØª Ø¨ØªØ§Ø¹
  /// Ù…Ù†Ø·Ù‚ØªÙ‡), both confirmed real custom fields on this server. This is
  /// where goods a warehouse keeper transfers to the rep actually land â€”
  /// used for batch lookups (a batch only means something in the specific
  /// warehouse it's sitting in) and the "Ø­Ø±ÙƒØ© Ø§Ù„Ù…Ø®Ø²ÙˆÙ†" screen. Best-effort:
  /// returns an empty list on any failure rather than throwing, since
  /// nothing here should block the caller's own primary flow.
  static Future<List<String>> getCurrentRepWarehouses() async {
    try {
      final (:car, :transit) = await _ownWarehouses();
      return {?car, ?transit}.toList();
    } catch (_) {
      return const [];
    }
  }

  /// Kept on the phone: an invoice cannot be written without the car's
  /// warehouse, and it is written with or without a connection.
  static Future<({String? car, String? transit})> _ownWarehouses() async {
    final salesPerson = await resolveCurrentSalesPerson();
    if (salesPerson == null) return (car: null, transit: null);
    final row = (await CacheService.getListCached(
      cacheDoctype: 'Sales Person_warehouses',
      cacheKey: salesPerson,
      fetch: () async {
        final doc = await getDoc('Sales Person', salesPerson);
        return [
          {
            'car': doc['custom_car_warehouse'],
            'transit': doc['custom_transit_warehouse'],
          },
        ];
      },
    )).rows.single;
    String? name(String key) {
      final value = (row[key] as String?)?.trim();
      return value == null || value.isEmpty ? null : value;
    }

    return (car: name('car'), transit: name('transit'));
  }

  /// Warehouses from which the current rep may actually sell. Goods in the
  /// transit warehouse are still in the custody-transfer flow and must never
  /// be offered on an invoice before receipt is confirmed.
  static Future<List<String>> getCurrentRepSellingWarehouses() async {
    try {
      return [?(await _ownWarehouses()).car];
    } catch (_) {
      return const [];
    }
  }

  /// Real, live available quantity per batch for [itemCode] in [warehouse]
  /// â€” `erpnext.stock.doctype.batch.batch.get_batch_qty` (confirmed
  /// whitelisted, real-time from stock ledger/reservations, not the
  /// possibly-stale `Batch.batch_qty` aggregate field). Returns
  /// `{batch_no, qty}` maps; callers filter to `qty > 0` themselves since
  /// this can include exhausted batches.
  static Future<List<Map<String, dynamic>>> getAvailableBatches({
    required String itemCode,
    required String warehouse,
  }) async {
    try {
      return _maps(
        await callMethodList(
          '/api/method/erpnext.stock.doctype.batch.batch.get_batch_qty',
          params: {'item_code': itemCode, 'warehouse': warehouse},
        ),
      );
    } on ErpException catch (e) {
      if (!e.isConnectivityFailure) rethrow;
      final kept = await CacheService.read('Batches', warehouse);
      if (kept == null) rethrow;
      return kept.rows.where((row) => row['item'] == itemCode).toList();
    }
  }

  static List<Map<String, dynamic>> _maps(List<dynamic> rows) => [
    for (final row in rows)
      if (row is Map) Map<String, dynamic>.from(row),
  ];

  /// Every batch in the car with its item, for [getAvailableBatches] when
  /// there is no connection.
  static Future<void> keepCarBatches() async {
    for (final warehouse in await getCurrentRepSellingWarehouses()) {
      await CacheService.getListCached(
        cacheDoctype: 'Batches',
        cacheKey: warehouse,
        fetch: () async {
          final batches = _maps(
            await callMethodList(
              '/api/method/erpnext.stock.doctype.batch.batch.get_batch_qty',
              params: {'warehouse': warehouse},
            ),
          );
          if (batches.isEmpty) return const [];
          final items = {
            for (final row in await getList(
              'Batch',
              filters: [
                [
                  'name',
                  'in',
                  {for (final b in batches) b['batch_no']}.toList(),
                ],
              ],
              fields: const ['name', 'item'],
              limit: 0,
            ))
              row['name']: row['item'],
          };
          return [
            for (final b in batches) {...b, 'item': items[b['batch_no']]},
          ];
        },
      );
    }
  }

  /// Serial numbers currently available in one selling warehouse.
  static Future<List<Map<String, dynamic>>> getAvailableSerialNumbers({
    required String itemCode,
    required String warehouse,
  }) {
    return getList(
      'Serial No',
      filters: [
        ['item_code', '=', itemCode],
        ['warehouse', '=', warehouse],
        ['status', '=', 'Active'],
      ],
      fields: const ['name', 'serial_no', 'batch_no', 'warehouse'],
      orderBy: 'creation asc',
      limit: 500,
    );
  }

  // ---- Confirmed endpoint wrappers -----------------------------------

  /// `erpnext.accounts.party.get_party_details` â€” confirmed in
  /// erpnext-app-openapi. All query params are optional there; `party` and
  /// `party_type` are what we actually need for a sales rep picking a
  /// customer.
  static Future<Map<String, dynamic>> getPartyDetails({
    required String party,
    String partyType = 'Customer',
    String? company,
    String? priceList,
    String? doctype,
  }) {
    return callMethod(
      '/api/method/erpnext.accounts.party.get_party_details',
      params: {
        'party': party,
        'party_type': partyType,
        'company': ?company,
        'price_list': ?priceList,
        'doctype': ?doctype,
      },
    );
  }

  /// `erpnext.selling.doctype.sales_order.sales_order.make_sales_invoice`
  /// â€” confirmed, `source_name` required. Returns a draft Sales Invoice
  /// doc that still needs to be POSTed to `/api/resource/Sales Invoice`
  /// to actually save it.
  static Future<Map<String, dynamic>> makeSalesInvoiceFromOrder(
    String sourceName,
  ) async {
    final results = await Future.wait<Map<String, dynamic>>([
      callMethod(
        '/api/method/erpnext.selling.doctype.sales_order.sales_order.make_sales_invoice',
        params: {'source_name': sourceName},
      ),
      getDoc('Sales Order', sourceName),
    ]);
    return mergeSalesOrderCommercialTerms(results[0], results[1]);
  }

  /// ERPNext 16 deliberately excludes `payment_terms_template` from the
  /// standard Sales Order -> Sales Invoice mapper. Preserve the commercial
  /// agreement entered on the order while leaving all accounting/stock fields
  /// to the core mapper.
  static Map<String, dynamic> mergeSalesOrderCommercialTerms(
    Map<String, dynamic> invoiceDraft,
    Map<String, dynamic> salesOrder,
  ) {
    final merged = Map<String, dynamic>.from(invoiceDraft);
    for (final field in const [
      'payment_terms_template',
      'payment_schedule',
      'tc_name',
      'terms',
    ]) {
      final value = salesOrder[field];
      final meaningful = value is String
          ? value.trim().isNotEmpty
          : value is List
          ? value.isNotEmpty
          : value != null;
      if (meaningful) merged[field] = value;
    }
    return merged;
  }

  /// `erpnext.accounts.doctype.sales_invoice.sales_invoice.make_sales_return`
  /// â€” confirmed, `source_name` required. Returns a draft credit-note doc
  /// (negative quantities) for the rep to review before submitting.
  static Future<Map<String, dynamic>> makeSalesReturn(String sourceName) {
    return callMethod(
      '/api/method/erpnext.accounts.doctype.sales_invoice.sales_invoice.make_sales_return',
      params: {'source_name': sourceName},
    );
  }

  /// What a receipt starts from. The server fills it in again when the
  /// receipt arrives, so without a connection the customer and the company
  /// are enough: money must never wait for a server.
  static Future<Map<String, dynamic>> _collectionDraft(String customer) async {
    final user = '${await AuthService.currentUserId()}';
    try {
      final draft = await callMethod(
        '${operations}collection_draft',
        params: {'customer': customer},
      );
      await CacheService.put('CollectionCompany', user, [
        {'name': draft['company']},
      ]);
      return draft;
    } on ErpException catch (e) {
      if (!e.isConnectivityFailure) rethrow;
      final company =
          await Companies.saved() ??
          (await CacheService.read(
            'CollectionCompany',
            user,
          ))?.rows.firstOrNull?['name'];
      if (company == null) rethrow;
      return {
        'doctype': 'Payment Entry',
        'payment_type': 'Receive',
        'company': company,
        'party_type': 'Customer',
        'party': customer,
        'posting_date': DateTime.now().toIso8601String().split('T').first,
      };
    }
  }

  /// `erpnext.selling.doctype.customer.customer.make_payment_entry` â€”
  /// confirmed, `source_name` (= customer name) required. Returns a draft
  /// Payment Entry doc that still needs to be POSTed to
  /// `/api/resource/Payment Entry`.
  static Future<Map<String, dynamic>> makePaymentEntryFromCustomer(
    String customerName,
  ) async {
    if (await mayBeFieldSite) return _collectionDraft(customerName);
    return callMethod(
      '/api/method/erpnext.selling.doctype.customer.customer.make_payment_entry',
      params: {'source_name': customerName},
    );
  }

  /// `erpnext.accounts.doctype.payment_entry.payment_entry.get_outstanding_reference_documents`
  /// â€” the real bug behind "Ù„Ø§ ØªÙˆØ¬Ø¯ ÙÙˆØ§ØªÙŠØ± Ù…Ø³ØªØ­Ù‚Ø©" always showing even for
  /// customers with real unpaid invoices, confirmed live this round:
  /// without `party_account` in `args`, this RPC throws
  /// (`cannot unpack non-iterable NoneType object`) â€” Desk's own JS
  /// resolves and injects `party_account` before calling this, which a
  /// bare REST call skips entirely. Resolved here from
  /// `Company.default_receivable_account`/`default_payable_account`
  /// (confirmed real fields) so the caller doesn't need to know about it.
  static Future<List<dynamic>> getOutstandingReferenceDocuments({
    required String party,
    required String company,
    String partyType = 'Customer',
    String paymentType = 'Receive',
    String? partyAccount,
  }) async {
    if (partyType == 'Customer' &&
        paymentType == 'Receive' &&
        await isFieldSite) {
      return callMethodList(
        '${operations}references',
        params: {'customer': party},
      );
    }
    try {
      if (partyAccount == null) {
        final companyDoc = await getDoc('Company', company);
        partyAccount = partyType == 'Customer'
            ? companyDoc['default_receivable_account'] as String?
            : companyDoc['default_payable_account'] as String?;
      }
    } catch (_) {
      // Best-effort â€” the RPC below will very likely fail without it, but
      // a Company-lookup hiccup shouldn't be what blocks payment collection.
    }

    final args = jsonEncode({
      'party_type': partyType,
      'payment_type': paymentType,
      'party': party,
      'company': company,
      'party_account': ?partyAccount,
    });
    return callMethodList(
      '/api/method/erpnext.accounts.doctype.payment_entry.payment_entry.get_outstanding_reference_documents',
      params: {'args': args},
    );
  }

  /// `erpnext.accounts.doctype.payment_entry.payment_entry.get_payment_entry`
  /// â€” the standard ERPNext "Create > Payment" RPC used from a specific
  /// Sales Invoice/Sales Order, not from the customer generally. Returns a
  /// draft Payment Entry already carrying a `references` row for just this
  /// one document (`allocated_amount` = its outstanding amount), unlike
  /// [makePaymentEntryFromCustomer] which starts blank and needs the
  /// outstanding invoices fetched separately.
  static Future<Map<String, dynamic>> getPaymentEntryForDoc(
    String doctype,
    String name,
  ) {
    return callMethod(
      '/api/method/erpnext.accounts.doctype.payment_entry.payment_entry.get_payment_entry',
      params: {'dt': doctype, 'dn': name},
    );
  }

  /// What [uploadPhoto] may carry.
  static const photoKinds = {'.jpg', '.jpeg', '.png', '.webp', '.pdf'};

  /// Attaches a picture or PDF to a saved document. Sending the same [key]
  /// again makes no second attachment. Returns the server's receipt, given
  /// only once the file is kept there.
  static Future<Map<String, dynamic>> uploadPhoto({
    required String key,
    required String sha256,
    required String filePath,
    required String doctype,
    required String docname,
  }) async {
    final receipt = await _postFile('/api/method/red_app.mobile_files.upload', {
      'key': key,
      'sha256': sha256,
      'doctype': doctype,
      'docname': docname,
    }, filePath);
    if (receipt['saved'] != true || receipt['key'] != key) {
      throw const ErpException('لم يؤكد الخادم حفظ الملف، وستُعاد المحاولة.');
    }
    return receipt;
  }

  /// The receipt of a file whose answer was lost, or null if it never came.
  static Future<Map<String, dynamic>?> photoReceipt(String key) async {
    final Map<String, dynamic> answer;
    try {
      answer = await callMethodPost(
        '/api/method/red_app.mobile_files.status',
        params: {
          'keys': jsonEncode([key]),
        },
      );
    } on ErpException catch (e) {
      if (e.statusCode == 403 && !await _isSignedIn()) throw _sessionGone;
      rethrow;
    }
    final receipt = answer[key];
    return receipt is Map && receipt['saved'] == true && receipt['key'] == key
        ? Map<String, dynamic>.from(receipt)
        : null;
  }

  /// Attaches a file of a kind [uploadPhoto] does not take (Word, Excel,
  /// text) through Frappe's own endpoint.
  static Future<void> uploadFile({
    required String filePath,
    required String doctype,
    required String docname,
  }) async {
    final saved = await _postFile('/api/method/upload_file', {
      'doctype': doctype,
      'docname': docname,
      'is_private': 1,
    }, filePath);
    if (saved['name'] == null || saved['file_url'] == null) {
      throw const ErpException('لم يؤكد الخادم حفظ الملف، وستُعاد المحاولة.');
    }
  }

  static const _sessionGone = ErpException(
    'انتهت صلاحية الجلسة، برجاء تسجيل الدخول مرة أخرى.',
    serverRejected: true,
    sessionExpired: true,
  );

  /// Tells a refused permission from a session that is over: Frappe answers
  /// 403 to both.
  static Future<bool> _isSignedIn() async {
    try {
      await _send('GET', '/api/method/frappe.auth.get_logged_user');
      return true;
    } on ErpException catch (e) {
      if (e.sessionExpired || e.statusCode == 403) return false;
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> _postFile(
    String path,
    Map<String, dynamic> fields,
    String filePath, {
    bool isRetry = false,
  }) async {
    final domain = await AuthService.currentDomain();
    final token = await AuthService.currentAccessToken();
    if (domain == null || token == null) throw _sessionGone;

    final dio = _dio ??= Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 20),
        headers: const {'Accept': 'application/json'},
        validateStatus: (status) => status != null && status < 500,
      ),
    );
    dio.options.baseUrl = domain;

    Response response;
    final cancel = CancelToken();
    try {
      response = await dio
          .post(
            path,
            data: FormData.fromMap({
              ...fields,
              'file': await MultipartFile.fromFile(filePath),
            }),
            cancelToken: cancel,
            options: Options(
              headers: {
                'Authorization': 'Bearer $token',
                // Encoded, for a header carries no Arabic.
                Companies.header: ?_companyHeader,
              },
              // The server compares, shrinks and stores before it answers.
              receiveTimeout: const Duration(minutes: 1),
              validateStatus: (status) => status != null && status < 500,
            ),
          )
          .timeout(const Duration(minutes: 5));
    } on DioException catch (e) {
      throw _mapDioException(e);
    } on TimeoutException {
      cancel.cancel();
      throw const ErpException(
        'انتهت مهلة الاتصال بالخادم، تأكد من الشبكة وحاول مرة أخرى.',
      );
    }

    final status = response.statusCode ?? 0;
    if (status == 401 || status == 403 && !await _isSignedIn()) {
      if (isRetry) throw _sessionGone;
      try {
        await AuthService.refreshSession();
      } on AuthException catch (e) {
        if (!e.serverRejected) throw ErpException(e.message);
        throw _sessionGone;
      }
      return _postFile(path, fields, filePath, isRetry: true);
    }
    if (status >= 400) throw _mapErrorResponse(response);
    return _unwrapDoc(response.data);
  }

  /// `erpnext.stock.doctype.material_request.material_request.make_in_transit_stock_entry`
  /// â€” confirmed, `source_name` AND `in_transit_warehouse` both required.
  static Future<Map<String, dynamic>> makeInTransitStockEntry({
    required String sourceName,
    required String inTransitWarehouse,
  }) {
    return callMethod(
      '/api/method/erpnext.stock.doctype.material_request.material_request.make_in_transit_stock_entry',
      params: {
        'source_name': sourceName,
        'in_transit_warehouse': inTransitWarehouse,
      },
    );
  }

  /// `erpnext.stock.doctype.stock_entry.stock_entry.make_stock_in_entry`
  /// â€” confirmed via the app catalog (`commit` app endpoint discovery),
  /// `source_name` required. Leg 2 of the in-transit transfer: takes the
  /// leg-1 Stock Entry (transit warehouse â†’ source) created by
  /// [makeInTransitStockEntry] and returns a draft moving stock from the
  /// transit warehouse into the rep's real destination warehouse.
  static Future<Map<String, dynamic>> makeStockInEntry(String sourceName) {
    return callMethod(
      '/api/method/erpnext.stock.doctype.stock_entry.stock_entry.make_stock_in_entry',
      params: {'source_name': sourceName},
    );
  }

  static Future<String> confirmMaterialReceipt({
    required String stockEntryName,
    List<Map<String, dynamic>>? items,
  }) async {
    final params = <String, dynamic>{'stock_entry_name': stockEntryName};
    if (items != null) {
      params['items'] = jsonEncode(items);
    }
    final response = await _send(
      'POST',
      '/api/method/red_app.api.confirm_material_receipt',
      formParams: params,
    );
    return response.data['message'] as String;
  }

  /// **Not confirmed.** `red_app` is a custom app not covered by either
  /// OpenAPI spec; this path follows the same `<app>.api.<method>` naming
  /// convention as `mobile_control`'s endpoints, but the real path needs
  /// to be confirmed against the actual server (see integration notes).
  /// Any failure here (404, different shape, ...) is treated as "credit
  /// info unavailable" rather than a hard error, since it's a secondary
  /// enhancement on the customer list, not a blocker.
  /// Live credit/debt status, saved per customer so it is still shown
  /// (with its timestamp in `_cachedAt`) when the server is unreachable.
  static Future<Map<String, dynamic>?> getCustomerCreditStatus(
    String customer, {
    String? company,
  }) async {
    final key = '$customer|${company ?? Companies.instance.current ?? ''}';
    final live = await _liveCustomerCreditStatus(customer, company: company);
    if (live != null) {
      try {
        await CacheService.put('CustomerCredit', key, [live]);
      } catch (_) {}
      return live;
    }
    try {
      final cached = await CacheService.read('CustomerCredit', key);
      if (cached != null && cached.rows.isNotEmpty) {
        return {
          ...cached.rows.first,
          '_cachedAt': cached.cachedAt.toIso8601String(),
        };
      }
    } catch (_) {}
    return null;
  }

  /// Visit types as configured in ERPNext (Customer Visit.visit_type
  /// options, via red_app `visit_types`), saved on the phone for offline
  /// use. Empty when never loaded — no list is hard-coded in the app.
  static Future<List<String>> visitTypes() async {
    try {
      final live = (await callMethodList(
        '${operations}visit_types',
      )).map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
      if (live.isNotEmpty) {
        try {
          await CacheService.put('VisitTypes', 'all', [
            {'types': live},
          ]);
        } catch (_) {}
        return live;
      }
    } catch (_) {}
    try {
      final cached = await CacheService.read('VisitTypes', 'all');
      final types = cached?.rows.firstOrNull?['types'];
      if (types is List) return types.map((e) => e.toString()).toList();
    } catch (_) {}
    return const [];
  }

  /// The customer's advance (payments not yet allocated to any invoice) —
  /// the same total ERPNext deducts from a new invoice when
  /// `allocate_advances_automatically` is on. Field site only. Saved per
  /// customer so the rep still sees it offline (`_cachedAt` then set).
  /// `null` means unknown — never treat that as zero.
  static Future<Map<String, dynamic>?> getCustomerAdvance(
    String customer,
  ) async {
    if (!await mayBeFieldSite) return null;
    final key = Companies.key(customer);
    try {
      final live = await callMethod(
        '${operations}customer_advance',
        params: {'customer': customer},
      );
      if (live['amount'] is num) {
        try {
          await CacheService.put('CustomerAdvance', key, [live]);
        } catch (_) {}
        return live;
      }
    } catch (_) {}
    try {
      final cached = await CacheService.read('CustomerAdvance', key);
      if (cached != null && cached.rows.isNotEmpty) {
        return {
          ...cached.rows.first,
          '_cachedAt': cached.cachedAt.toIso8601String(),
        };
      }
    } catch (_) {}
    return null;
  }

  static Future<Map<String, dynamic>?> _liveCustomerCreditStatus(
    String customer, {
    String? company,
  }) async {
    final params = <String, dynamic>{
      'customer': customer,
      if (company != null && company.isNotEmpty) 'company': company,
    };
    // Keep the Python dotted path first for backwards compatibility with
    // existing deployments/old app versions.  Some sites expose the same
    // operation as an API Server Script, whose route is the short path.
    for (final path in const [
      '/api/method/red_app.api.get_customer_credit_status',
      '/api/method/get_customer_credit_status',
    ]) {
      try {
        return await callMethod(path, params: params);
      } on ErpException catch (e) {
        // Server unreachable: the second route would fail the same way.
        if (e.isConnectivityFailure && !e.sessionExpired) break;
        // Otherwise try the compatible route; credit is supplementary and
        // should not prevent the customer/document itself from opening.
      }
    }
    return null;
  }

  // ---- Response unwrapping / error mapping ---------------------------

  /// REST creates/reads wrap the doc in `{"data": {...}}`; RPC methods
  /// wrap their return value in `{"message": ...}` per Frappe convention.
  /// Handles both through the one shared `_send` path.
  static Map<String, dynamic> _unwrapDoc(dynamic data) {
    if (data is Map) {
      final map = Map<String, dynamic>.from(data);
      final inner = map['data'] ?? map['message'];
      if (inner is Map) return Map<String, dynamic>.from(inner);
      if (map.containsKey('name') || map.containsKey('doctype')) return map;
    }
    return const <String, dynamic>{};
  }

  /// The proxy answering for a server that is off or still starting, or a
  /// server whose database is: nothing was refused, it has to wait.
  static bool _isAway(Response response) {
    if (const {502, 503, 504}.contains(response.statusCode)) return true;
    if (response.statusCode != 500) return false;
    final data = response.data;
    final said = data is Map
        ? '${data['exception'] ?? ''} ${data['exc'] ?? ''}'
        : '$data';
    return RegExp(
      "can't connect to|gone away|lost connection|connection refused",
      caseSensitive: false,
    ).hasMatch(said);
  }

  static ErpException _mapErrorResponse(Response response) {
    if (_isAway(response)) {
      return ErpException(
        'الخادم غير متاح مؤقتًا. حاول مرة أخرى بعد قليل.',
        statusCode: response.statusCode,
      );
    }
    final error = _describeError(response);
    return ErpException(
      error.message,
      serverRejected: error.serverRejected,
      sessionExpired: error.sessionExpired,
      statusCode: response.statusCode,
    );
  }

  static ErpException _describeError(Response response) {
    var data = response.data;
    if (data is List<int>) {
      // A file was asked for, but errors still arrive as JSON.
      try {
        data = jsonDecode(utf8.decode(data));
      } on FormatException {
        data = null;
      }
    }
    if (data is Map) {
      final messages = <String>[];
      void collect(dynamic value, [int depth = 0]) {
        if (depth > 5 || value == null) return;
        if (value is List) {
          for (final item in value) {
            collect(item, depth + 1);
          }
        } else if (value is Map) {
          collect(value['message'], depth + 1);
        } else if (value is String && value.trim().isNotEmpty) {
          try {
            final decoded = jsonDecode(value);
            if (decoded != value) {
              collect(decoded, depth + 1);
              return;
            }
          } on FormatException {
            if (value.trimLeft().startsWith('{') ||
                value.trimLeft().startsWith('[')) {
              return;
            }
            /* Plain validation message. */
          }
          final clean = value
              .replaceAll(RegExp(r'<[^>]*>'), '')
              .replaceAll('&nbsp;', ' ')
              .replaceAll('&amp;', '&')
              .replaceAll('&lt;', '<')
              .replaceAll('&gt;', '>')
              .trim();
          if (clean.isNotEmpty &&
              !clean.contains('Traceback (') &&
              !clean.contains('Traceback with variables') &&
              !messages.contains(clean)) {
            messages.add(clean);
          }
        }
      }

      collect(data['_server_messages']);
      collect(data['message']);
      if (messages.isNotEmpty) {
        return ErpException(
          messages.join('\n'),
          serverRejected: true,
          sessionExpired: response.statusCode == 401,
        );
      }
      final excType = data['exc_type']?.toString() ?? '';
      final exception = data['exception']?.toString() ?? '';
      if (excType == 'PermissionError' ||
          exception.contains('PermissionError')) {
        return const ErpException(
          'ليس لديك صلاحية لتنفيذ هذا الإجراء.',
          serverRejected: true,
        );
      }
      final serverMessage = data['message'];
      if (serverMessage is String && serverMessage.trim().isNotEmpty) {
        // Frappe's own validation messages (e.g. "Insufficient stock",
        // mandatory field errors) are already short and in the site's
        // configured language â€” safe to surface directly.
        return ErpException(serverMessage, serverRejected: true);
      }
    }

    if (response.statusCode == 401) {
      return const ErpException(
        'انتهت صلاحية الجلسة أو ليس لديك صلاحية كافية.',
        serverRejected: true,
        sessionExpired: true,
      );
    }

    return ErpException(
      'رفض الخادم الطلب (HTTP ${response.statusCode ?? "غير معروف"}) ولم يُرجع سببًا قابلًا للعرض. راجع سجل الأخطاء لدى الإدارة.',
      serverRejected: true,
    );
  }

  static ErpException _mapDioException(DioException e) {
    if (e.response != null) {
      return _mapErrorResponse(e.response!);
    }

    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return const ErpException(
          'انتهت مهلة الاتصال بالخادم، تأكد من الشبكة وحاول مرة أخرى.',
        );
      case DioExceptionType.connectionError:
        return const ErpException(
          'تعذر الاتصال بالخادم، تأكد من اتصالك بالإنترنت.',
        );
      default:
        return const ErpException('حدث خطأ غير متوقع، حاول مرة أخرى لاحقًا.');
    }
  }
}
