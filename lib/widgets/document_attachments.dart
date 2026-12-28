import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../local_db/app_database.dart';
import '../local_db/sync_job_type.dart';
import '../services/erp_service.dart';
import '../services/sync_engine.dart';
import '../theme/app_theme.dart';
import '../utils/attachment_draft.dart';
import 'attachment_field.dart';
import 'attachment_preview_strip.dart';

/// The attachments of a saved document — on the server and still on the phone
/// — with a button to add more for whoever may edit the document.
class DocumentAttachments extends StatefulWidget {
  const DocumentAttachments({
    super.key,
    required this.doctype,
    required this.name,
  });

  final String doctype;
  final String name;

  @override
  State<DocumentAttachments> createState() => DocumentAttachmentsState();
}

class DocumentAttachmentsState extends State<DocumentAttachments> {
  List<Map<String, dynamic>> _saved = const [];
  List<SyncJob> _waiting = const [];
  bool _loading = true, _mayAdd = false;
  StreamSubscription<List<SyncJob>>? _queue;

  @override
  void initState() {
    super.initState();
    reload();
    _checkPermission();
    final db = AppDatabase.instance;
    _queue =
        (db.select(db.syncJobs)
              ..where((t) => t.jobType.equals(SyncJobType.photoAttach.name))
              ..where((t) => t.status.isNotIn([SyncJobStatus.success.name]))
              ..orderBy([(t) => OrderingTerm.asc(t.id)]))
            .watch()
            .listen((jobs) {
              if (!mounted) return;
              final mine = jobs.where((job) {
                final to = jsonDecode(job.payload) as Map<String, dynamic>;
                return to['doctype'] == widget.doctype &&
                    to['docname'] == widget.name;
              }).toList();
              final uploaded = mine.length < _waiting.length;
              setState(() => _waiting = mine);
              if (uploaded) reload();
            });
  }

  @override
  void dispose() {
    _queue?.cancel();
    super.dispose();
  }

  Future<void> reload() async {
    try {
      final files = await ErpService.getAttachments(
        widget.doctype,
        widget.name,
      );
      if (mounted) setState(() => _saved = files);
    } catch (_) {
      // What is already shown stays.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Offline the button is offered; the server decides at upload anyway.
  Future<void> _checkPermission() async {
    var may = true;
    try {
      final answer = await ErpService.callMethod(
        '/api/method/frappe.client.has_permission',
        params: {
          'doctype': widget.doctype,
          'docname': widget.name,
          'perm_type': 'write',
        },
      );
      may = answer['has_permission'] == true;
    } catch (e) {
      may = e is ErpException && e.isConnectivityFailure;
    }
    if (mounted) setState(() => _mayAdd = may);
  }

  Future<void> _add() => pickAttachments(context, (path, name) async {
    final kept = await AttachmentDraft.keep(path, name: name);
    await SyncEngine().attach(widget.doctype, widget.name, [kept]);
  });

  @override
  Widget build(BuildContext context) {
    final refused = _waiting
        .where(
          (job) =>
              job.status == SyncJobStatus.failed.name ||
              job.status == SyncJobStatus.needsReview.name,
        )
        .toList();
    final names = {for (final file in _saved) file['file_name']?.toString()};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AttachmentPreviewStrip(
          attachments: _saved,
          localPaths: [
            for (final job in _waiting)
              if (job.localPhotoPath case final path?
                  when !names.contains(p.basename(path)))
                path,
          ],
          loading: _loading,
        ),
        for (final job in refused)
          Row(
            children: [
              const Icon(
                Icons.error_outline_rounded,
                color: AppColors.danger,
                size: 16,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'تعذر رفع مرفق: ${job.lastError ?? ''}',
                  style: const TextStyle(color: AppColors.danger, fontSize: 12),
                ),
              ),
              TextButton(
                onPressed: () => SyncEngine().retry(job),
                child: const Text('إعادة'),
              ),
              TextButton(
                onPressed: () => SyncEngine().discard(job),
                child: const Text('حذف'),
              ),
            ],
          ),
        if (_mayAdd) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _add,
            icon: const Icon(Icons.attach_file_rounded, size: 16),
            label: const Text('إرفاق صور أو ملفات'),
          ),
        ],
      ],
    );
  }
}
