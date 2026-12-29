import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../theme/app_theme.dart';
import '../utils/attachment_draft.dart';
import 'attachment_preview_strip.dart';

enum _Source { camera, gallery, files }

/// What the server accepts besides pictures.
const _documents = XTypeGroup(
  label: 'documents',
  extensions: ['pdf', 'doc', 'docx', 'xls', 'xlsx', 'txt', 'csv'],
  mimeTypes: [
    'application/pdf',
    'application/msword',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'application/vnd.ms-excel',
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'text/plain',
    'text/csv',
  ],
);

/// Asks for a source, then passes each chosen file to [take]. [take] gets a
/// name only for documents: a picture's own name says nothing.
Future<void> pickAttachments(
  BuildContext context,
  Future<void> Function(String path, String? name) take,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final source = await showModalBottomSheet<_Source>(
    context: context,
    backgroundColor: AppColors.white,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (value, icon, label) in const [
            (_Source.camera, Icons.camera_alt_rounded, 'التقاط صورة'),
            (_Source.gallery, Icons.photo_library_rounded, 'صور من المعرض'),
            (_Source.files, Icons.attach_file_rounded, 'ملف (PDF أو مستند)'),
          ])
            ListTile(
              leading: Icon(icon, color: AppColors.accent),
              title: Text(label),
              onTap: () => Navigator.of(context).pop(value),
            ),
        ],
      ),
    ),
  );
  if (source == null) return;
  var failed = 0, tooBig = 0;
  try {
    final files = switch (source) {
      _Source.camera => [
        ?await ImagePicker().pickImage(source: ImageSource.camera),
      ],
      _Source.gallery => await ImagePicker().pickMultiImage(),
      _Source.files => await openFiles(acceptedTypeGroups: [_documents]),
    };
    for (final file in files) {
      try {
        await take(file.path, source == _Source.files ? file.name : null);
        await _dropPickerCopy(file.path);
      } on AttachmentTooBig {
        tooBig++;
      } catch (_) {
        failed++;
      }
    }
  } catch (_) {
    failed++;
  }
  if (failed + tooBig == 0) return;
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        failed > 0
            ? 'تعذر إرفاق بعض الملفات. تحقق من صلاحية الكاميرا والصور.'
            : 'لا يمكن إرفاق ملف أكبر من 48 ميجابايت.',
      ),
    ),
  );
}

/// On Android the camera's and pickers' files are copies in the app's cache,
/// never the user's own; elsewhere they may be, and are left alone.
Future<void> _dropPickerCopy(String path) async {
  if (!Platform.isAndroid) return;
  try {
    if (p.isWithin((await getTemporaryDirectory()).path, path)) {
      await File(path).delete();
    }
  } catch (_) {
    // The system clears its cache.
  }
}

/// The attachments of a document being written. They are uploaded once it is
/// saved.
class AttachmentField extends StatelessWidget {
  const AttachmentField({super.key, required this.draft});

  final AttachmentDraft draft;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: draft,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: draft.isBusy
              ? null
              : () => draft.during(
                  () => pickAttachments(
                    context,
                    (path, name) => draft.add(path, name: name),
                  ),
                ),
          icon: const Icon(Icons.attach_file_rounded, size: 18),
          label: Text(
            draft.isBusy
                ? 'جارٍ تجهيز المرفقات…'
                : draft.paths.isEmpty
                ? 'إرفاق صور أو ملفات'
                : 'إرفاق المزيد (${draft.paths.length})',
          ),
        ),
        if (draft.paths.isNotEmpty) ...[
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final path in draft.paths)
                  Stack(
                    children: [
                      LocalAttachment(path: path),
                      PositionedDirectional(
                        top: 0,
                        end: 8,
                        child: IconButton.filled(
                          tooltip: 'إزالة المرفق',
                          visualDensity: VisualDensity.compact,
                          iconSize: 14,
                          constraints: const BoxConstraints(
                            minWidth: 26,
                            minHeight: 26,
                          ),
                          padding: EdgeInsets.zero,
                          style: IconButton.styleFrom(
                            backgroundColor: AppColors.black,
                          ),
                          onPressed: () => draft.remove(path),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ],
    ),
  );
}
