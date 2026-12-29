import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../local_db/app_database.dart';
import '../local_db/sync_job_type.dart';
import 'auth_service.dart';
import 'cache_service.dart';
import 'erp_service.dart';
import 'photo_uploads.dart';
import 'sync_status_service.dart';

class _ReplayResult {
  const _ReplayResult(this.doctype, this.name, {this.attachTo});
  final String doctype;
  final String name;

  /// Where the job's attachments belong, if not on [doctype]/[name].
  final (String, String)? attachTo;
}

/// Uploads durable local jobs. Expense jobs use one atomic server operation
/// and retain the same request ID across retries and app restarts.
class SyncEngine {
  @visibleForTesting
  static void debugUse(AppDatabase db) => _instance = SyncEngine._(db);

  SyncEngine._(this._db) {
    // Only reacts to a genuine offline→online transition with something
    // actually queued — `SyncStatusService` notifies on every change
    // (pending count, `isChecking`, ...), and `drainQueue` itself calls
    // `checkNow` (which notifies again), so reacting to every notification
    // unconditionally would ping the server in a tight loop.
    _statusListener = () {
      final status = SyncStatusService();
      final becameOnline = status.isOnline && !_wasOnline;
      _wasOnline = status.isOnline;
      if (becameOnline && status.pendingCount > 0) {
        unawaited(drainQueue(now: true));
      }
    };
    SyncStatusService().addListener(_statusListener);
    // Jobs left over from a previous app session need a drain attempt on
    // THIS launch too, not just on a future offline→online transition —
    // `drainQueue` re-checks reachability and re-queries the table
    // directly, so this is safe even if we're actually offline right now.
    unawaited(drainQueue(now: true));
    // Work kept for a user goes on as soon as they sign in again.
    AuthService.onIdentity = () {
      _db.lookAgain();
      unawaited(drainQueue(now: true));
    };
  }

  static SyncEngine? _instance;

  factory SyncEngine() => _instance ??= SyncEngine._(AppDatabase.instance);

  final AppDatabase _db;
  late final _photos = PhotoUploads(_db, onLater: _later);
  Timer? _timer;
  bool _now = false;
  late final VoidCallback _statusListener;
  bool _draining = false;
  bool _wasOnline = false;
  bool _recovered = false;
  bool _drainRequested = false;

  /// Saves a new offline action and immediately tries to drain the queue
  /// (a no-op if we're not actually online — [drainQueue] checks first).
  /// [attachments] are durable copies (see `AttachmentDraft`) to upload to
  /// the document once the job has created it; saved with it or not at all.
  Future<int> enqueue({
    required SyncJobType type,
    required Map<String, dynamic> payload,
    List<String> attachments = const [],
  }) async {
    if (const {
          'salesOrderCreate',
          'salesInvoiceCreate',
          'materialRequestCreate',
          'customerVisitCreate',
          'customerRegistrationCreate',
        }.contains(type.name) &&
        await ErpService.mayBeFieldSite) {
      payload = {
        ...payload,
        '_mobileKey': payload['_mobileKey'] ?? ErpService.newRequestKey(),
      };
    }
    final owner = (await AuthService.owners()).firstOrNull;
    final files = await _prepare(attachments);
    final id = await _db.transaction(() async {
      final id = await _db
          .into(_db.syncJobs)
          .insert(
            SyncJobsCompanion.insert(
              jobType: type.name,
              payload: jsonEncode(payload),
              owner: Value(owner),
            ),
          );
      await _insertAttachments(files, const {}, owner, waitFor: id);
      return id;
    });
    unawaited(drainQueue());
    // Expenses always pass through the queue, server or no server; their
    // screen waits for the answer and decides for itself.
    if (type != SyncJobType.expenseClaimPersonalCreate &&
        type != SyncJobType.expenseClaimVehicleLogChain) {
      onQueued?.call();
    }
    return id;
  }

  /// Called when something had to be kept on the phone because the server
  /// could not be reached.
  static VoidCallback? onQueued;

  /// Uploads [paths] to a document that is already on the server.
  Future<void> attach(String doctype, String name, List<String> paths) async {
    final owner = (await AuthService.owners()).firstOrNull;
    final files = await _prepare(paths);
    await _db.transaction(
      () => _insertAttachments(files, {
        'doctype': doctype,
        'docname': name,
      }, owner),
    );
    PhotoUploads.onWaiting?.call(true);
    unawaited(drainQueue());
  }

  static Future<List<(String, String?)>> _prepare(List<String> paths) async => [
    for (final path in paths) (path, await PhotoUploads.hash(path)),
  ];

  Future<void> _insertAttachments(
    List<(String, String?)> files,
    Map<String, dynamic> target,
    String? owner, {
    int? waitFor,
  }) async {
    for (final (path, digest) in files) {
      await _db
          .into(_db.syncJobs)
          .insert(
            SyncJobsCompanion.insert(
              jobType: SyncJobType.photoAttach.name,
              payload: jsonEncode(target),
              localPhotoPath: Value(path),
              uploadKey: Value(ErpService.newRequestKey()),
              sha256: Value(digest),
              owner: Value(owner),
              dependsOnJobId: Value(waitFor),
            ),
          );
    }
  }

  /// Sends a stopped job again.
  Future<void> retry(SyncJob job) async {
    await (_db.update(
      _db.syncJobs,
    )..where((t) => t.id.equals(job.id) & t.status.equals(job.status))).write(
      const SyncJobsCompanion(
        status: Value('pending'),
        lastError: Value(null),
        nextAttemptAt: Value(null),
      ),
    );
    await drainQueue();
  }

  /// Removes a job from the phone with the attachments still waiting for it.
  Future<void> discard(SyncJob job) async {
    final removed = await _db.transaction(() async {
      final waiting = await (_db.select(
        _db.syncJobs,
      )..where((t) => t.dependsOnJobId.equals(job.id))).get();
      await (_db.delete(_db.syncJobs)..where(
            (t) => t.id.equals(job.id) | t.dependsOnJobId.equals(job.id),
          ))
          .go();
      return [job, ...waiting];
    });
    for (final gone in removed) {
      final path = gone.localPhotoPath;
      if (path == null) continue;
      try {
        await File(path).delete();
      } on FileSystemException {
        // Already gone.
      }
    }
  }

  /// Waits (bounded) for one queued job to leave the pending/inProgress
  /// states. Returns the final row, or null when it is still waiting after
  /// [timeout] (offline or a slow server) — the job stays queued and is
  /// replayed later with the same idempotency key either way.
  Future<SyncJob?> waitForJob(
    int id, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final job = await (_db.select(
        _db.syncJobs,
      )..where((t) => t.id.equals(id))).getSingleOrNull();
      if (job == null) return null;
      if (job.status != SyncJobStatus.pending.name &&
          job.status != SyncJobStatus.inProgress.name) {
        return job;
      }
      if (job.status == SyncJobStatus.pending.name &&
          !SyncStatusService().isOnline &&
          !_draining) {
        return null;
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    return null;
  }

  /// Forces a drain attempt right now — used by the "sync now" button and
  /// after enqueueing. Safe to call anytime: it's a no-op while already
  /// draining, and it verifies real reachability itself rather than
  /// trusting a possibly-stale cached `isOnline` flag. With [now], files
  /// waiting for their next attempt go too.
  Future<void> drainQueue({bool now = false}) async {
    _now |= now;
    if (!await _sendDocuments()) return;
    final all = _now;
    _now = false;
    await _photos.run(now: all);
  }

  /// Whether the server could still be reached at the end.
  Future<bool> _sendDocuments() async {
    if (_draining) {
      _drainRequested = true;
      return false;
    }
    _draining = true;
    try {
      final owners = await AuthService.owners();
      if (owners.isNotEmpty) await _db.adoptJobs(owners.first);
      if (!_recovered) {
        await (_db.update(_db.syncJobs)
              ..where((t) => t.status.equals('inProgress'))
              ..where(
                (t) => t.jobType.equals(SyncJobType.photoAttach.name).not(),
              ))
            .write(
              const SyncJobsCompanion(
                status: Value('needsReview'),
                lastError: Value(
                  'توقف التطبيق أثناء الإرسال. راجع المستندات قبل إعادة المحاولة.',
                ),
              ),
            );
        _recovered = true;
      }
      if (!await SyncStatusService().checkNow()) return false;
      while (true) {
        final job =
            await (_db.jobsOf(owners)
                  ..where((t) => t.status.equals(SyncJobStatus.pending.name))
                  ..where(
                    (t) => t.jobType.equals(SyncJobType.photoAttach.name).not(),
                  )
                  ..where((t) => t.dependsOnJobId.isNull())
                  ..orderBy([(t) => OrderingTerm.asc(t.id)])
                  ..limit(1))
                .getSingleOrNull();
        if (job == null) return true;

        // Re-verify before EVERY job, not just once at the start — a
        // multi-item queue on a flaky connection can easily lose
        // reachability partway through.
        if (!await SyncStatusService().checkNow()) return false;
        // Signed out or in as somebody else meanwhile.
        if (!listEquals(owners, await AuthService.owners())) {
          _drainRequested = true;
          return false;
        }
        await _processJob(job);
      }
    } finally {
      _draining = false;
      if (_drainRequested) {
        _drainRequested = false;
        unawaited(drainQueue());
      }
    }
  }

  void _later(DateTime at) {
    if (!SyncStatusService.mayWorkInBackground) return;
    _timer?.cancel();
    final wait = at.difference(DateTime.now());
    _timer = Timer(
      wait < const Duration(seconds: 1) ? const Duration(seconds: 1) : wait,
      drainQueue,
    );
  }

  /// The queue of the signed-in user as it changes, the finished jobs left
  /// out unless [finished].
  Stream<List<SyncJob>> watch({bool finished = false}) =>
      _db.select(_db.syncJobs).watch().asyncMap((jobs) async {
        final owners = await AuthService.owners();
        return [
          for (final job in jobs)
            if ((job.owner == null || owners.contains(job.owner)) &&
                (finished || job.status != SyncJobStatus.success.name))
              job,
        ];
      });

  Future<void> _processJob(SyncJob job) async {
    await _setStatus(job.id, SyncJobStatus.inProgress);
    try {
      final payload = jsonDecode(job.payload) as Map<String, dynamic>;
      final result = await _replay(job, payload);
      final (doctype, name) = result.attachTo ?? (result.doctype, result.name);
      await _db.transaction(() async {
        await (_db.update(
          _db.syncJobs,
        )..where((t) => t.id.equals(job.id))).write(
          SyncJobsCompanion(
            status: Value(SyncJobStatus.success.name),
            resultDoctype: Value(result.doctype),
            resultName: Value(result.name),
            updatedAt: Value(DateTime.now()),
          ),
        );
        // The document exists now, so its attachments may go.
        await (_db.update(
          _db.syncJobs,
        )..where((t) => t.dependsOnJobId.equals(job.id))).write(
          SyncJobsCompanion(
            payload: Value(jsonEncode({'doctype': doctype, 'docname': name})),
            dependsOnJobId: const Value(null),
          ),
        );
      });
    } catch (e) {
      final message = e is ErpException
          ? e.message
          : 'حدث خطأ غير متوقع أثناء إعادة الإرسال';
      await (_db.update(_db.syncJobs)..where((t) => t.id.equals(job.id))).write(
        SyncJobsCompanion(
          status: Value(
            e is ErpException && e.serverRejected
                ? SyncJobStatus.failed.name
                : 'needsReview',
          ),
          lastError: Value(message),
          retryCount: Value(job.retryCount + 1),
          updatedAt: Value(DateTime.now()),
        ),
      );
    }
  }

  Future<void> _setStatus(int jobId, SyncJobStatus status) {
    return (_db.update(_db.syncJobs)..where((t) => t.id.equals(jobId))).write(
      SyncJobsCompanion(status: Value(status.name)),
    );
  }

  Future<_ReplayResult> _replay(
    SyncJob job,
    Map<String, dynamic> payload,
  ) async {
    switch (job.jobType) {
      case 'salesOrderCreate':
        return _replaySalesOrderCreate(payload);
      case 'salesInvoiceCreate':
        return _replaySalesInvoiceCreate(payload);
      case 'paymentEntryCreate':
        return _replayPaymentEntryCreate(job, payload);
      case 'customerVisitCreate':
        return _replayCustomerVisitCreate(payload);
      case 'materialRequestCreate':
        return _replayMaterialRequestCreate(payload);
      case 'customerRegistrationCreate':
        return _replayCustomerRegistrationCreate(payload);
      case 'expenseClaimPersonalCreate':
      case 'expenseClaimVehicleLogChain':
        if (job.steps != null && !payload.containsKey('requestId')) {
          throw const ErpException(
            'عملية قديمة بدأت بالفعل. راجع سجل السيارة والمصروف قبل إنشاء سند دفع.',
            serverRejected: true,
          );
        }
        if (!payload.containsKey('requestId')) {
          throw const ErpException(
            'مصروف محفوظ بإصدار قديم: راجع عدم تسجيله بالسيرفر ثم أعد إدخاله بالإصدار الجديد.',
            serverRejected: true,
          );
        }
        final result = await ErpService.callMethodPost(
          '/api/method/red_app.mobile_expenses.record_expense',
          params: {'payload': jsonEncode(payload)},
        );
        return _ReplayResult(
          'Payment Entry',
          result['payment_entry'] as String,
          attachTo: switch (result['expense_claim']) {
            final String claim => ('Expense Claim', claim),
            _ => null,
          },
        );
      case 'genericApiCall':
        return _replayGenericApiCall(payload);
      default:
        throw ErpException('نوع عملية غير معروف: ${job.jobType}');
    }
  }

  Future<_ReplayResult> _replaySalesOrderCreate(
    Map<String, dynamic> payload,
  ) async {
    final fields = Map<String, dynamic>.from(payload);
    final salesPerson = await ErpService.resolveCurrentSalesPerson();
    if (salesPerson != null) {
      fields['sales_team'] = [
        {'sales_person': salesPerson, 'allocated_percentage': 100},
      ];
    }
    final created = await ErpService.createDoc('Sales Order', fields);
    return _ReplayResult('Sales Order', created['name'] as String);
  }

  /// Financially sensitive by explicit instruction — queued anyway,
  /// accepting the concurrent-credit-limit risk the plan originally
  /// carved this out to avoid. `update_stock`/`is_return`/etc. are already
  /// baked into `payload` from the live screen; only `sales_team` (needs
  /// `resolveCurrentSalesPerson`) is deferred to here.
  Future<_ReplayResult> _replaySalesInvoiceCreate(
    Map<String, dynamic> payload,
  ) async {
    final fields = Map<String, dynamic>.from(payload);
    final salesPerson = await ErpService.resolveCurrentSalesPerson();
    if (salesPerson != null) {
      fields['sales_team'] = [
        {'sales_person': salesPerson, 'allocated_percentage': 100},
      ];
    }
    final created = await ErpService.createDoc('Sales Invoice', fields);
    return _ReplayResult('Sales Invoice', created['name'] as String);
  }

  /// Financially sensitive by explicit instruction, same as the invoice
  /// path — the concurrent-credit-limit conflict risk this reintroduces is
  /// accepted, not overlooked. Unlike the other create flows, nothing here
  /// needs live resolution at replay time: the payload is `_draftDoc`
  /// (already fetched live when the rep picked the customer) plus purely
  /// local selections, so this is a direct, single `createDoc` call.
  Future<_ReplayResult> _replayPaymentEntryCreate(
    SyncJob job,
    Map<String, dynamic> payload,
  ) async {
    // Persist the created name before submit.  If connectivity drops after
    // creation, retrying the queue submits that same draft instead of
    // creating a second receipt for the same cash collection.
    if (payload.containsKey('custom_mobile_receipt_key')) {
      final result = await ErpService.collect(payload);
      return _ReplayResult('Payment Entry', result['name'] as String);
    }
    var name = job.resultName;
    if (name == null || name.isEmpty) {
      final created = await ErpService.createDoc('Payment Entry', payload);
      name = created['name'] as String;
      await (_db.update(_db.syncJobs)..where((t) => t.id.equals(job.id))).write(
        SyncJobsCompanion(
          resultDoctype: const Value('Payment Entry'),
          resultName: Value(name),
          updatedAt: Value(DateTime.now()),
        ),
      );
    }
    await ErpService.submitDoc('Payment Entry', name);
    return _ReplayResult('Payment Entry', name);
  }

  Future<_ReplayResult> _replayCustomerVisitCreate(
    Map<String, dynamic> payload,
  ) async {
    final body = Map<String, dynamic>.from(payload);
    final salesPerson = await ErpService.resolveCurrentSalesPerson();
    if (salesPerson != null) body['sales_person'] = salesPerson;
    final created = await ErpService.createDoc('Customer Visit', body);
    return _ReplayResult('Customer Visit', created['name'] as String);
  }

  Future<_ReplayResult> _replayMaterialRequestCreate(
    Map<String, dynamic> payload,
  ) async {
    final created = await ErpService.createDoc('Material Request', payload);
    return _ReplayResult('Material Request', created['name'] as String);
  }

  /// Covers every write that doesn't need a live-resolution step first —
  /// comments, plain document edits, and workflow transitions. Unlike the
  /// dedicated create flows above, the payload here already contains
  /// exactly what would have been sent live, captured at the moment the
  /// rep tapped the action.
  ///
  /// `applyWorkflow`'s `doc` snapshot is whatever the document looked like
  /// AT THAT MOMENT — if it changed through some other path before this
  /// replays, the transition still runs against the current server-side
  /// document (Frappe resolves the actual record by name), but the
  /// snapshot itself won't reflect any such change. No different from
  /// what a live retry days later would face.
  Future<_ReplayResult> _replayGenericApiCall(
    Map<String, dynamic> payload,
  ) async {
    final operation = payload['operation'] as String;
    switch (operation) {
      case 'create':
        final doctype = payload['doctype'] as String;
        final data = Map<String, dynamic>.from(payload['data'] as Map);
        await _resolveProposedCreditLimit(data);
        final created = await ErpService.createDoc(doctype, data);
        return _ReplayResult(doctype, created['name'] as String);
      case 'update':
        final doctype = payload['doctype'] as String;
        final name = payload['name'] as String;
        final data = Map<String, dynamic>.from(payload['data'] as Map);
        await _resolveProposedCreditLimit(data);
        await ErpService.updateDoc(doctype, name, data);
        return _ReplayResult(doctype, name);
      case 'submit':
        final doctype = payload['doctype'] as String;
        final name = payload['name'] as String;
        await ErpService.submitDoc(doctype, name);
        return _ReplayResult(doctype, name);
      case 'applyWorkflow':
        final doctype = payload['doctype'] as String;
        final name = payload['name'] as String;
        final action = payload['action'] as String;
        final docJson = payload['doc'] as String;
        await ErpService.callMethodPost(
          '/api/method/frappe.model.workflow.apply_workflow',
          params: {'doc': docJson, 'action': action},
        );
        return _ReplayResult(doctype, name);
      default:
        throw ErpException('عملية غير معروفة: $operation');
    }
  }

  /// Both Customer creation AND edits can carry a `_proposedCreditLimit`
  /// marker (set by the screen instead of the real `credit_limits` field
  /// when queued offline, since resolving the company needs a live call) —
  /// shared so the generic `create`/`update` replay path handles a queued
  /// customer edit's credit limit exactly the same way as a queued
  /// creation's.
  Future<void> _resolveProposedCreditLimit(Map<String, dynamic> body) async {
    final proposedLimit = body.remove('_proposedCreditLimit') as num?;
    if (proposedLimit == null || proposedLimit <= 0) return;
    final company = await ErpService.resolveDefaultCompany();
    if (company != null) {
      body['credit_limits'] = [
        {'company': company, 'credit_limit': proposedLimit},
      ];
    }
  }

  Future<_ReplayResult> _replayCustomerRegistrationCreate(
    Map<String, dynamic> payload,
  ) async {
    final body = Map<String, dynamic>.from(payload);
    await _resolveProposedCreditLimit(body);

    final currentUserId = await AuthService.currentUserId();
    if (currentUserId != null) body['account_manager'] = currentUserId;

    final salesPerson = await ErpService.resolveCurrentSalesPerson();
    if (salesPerson != null) {
      body['sales_team'] = [
        {'sales_person': salesPerson, 'allocated_percentage': 100},
      ];
    }

    final created = await ErpService.createDoc('Customer', body);
    try {
      await CacheService.invalidate('Customer_list');
    } catch (_) {
      // Do not retry a successful creation because a local cache write failed.
    }
    return _ReplayResult('Customer', created['name'] as String);
  }
}
