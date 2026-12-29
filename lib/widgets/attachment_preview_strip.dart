import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../services/auth_service.dart';
import '../services/erp_service.dart';
import '../theme/app_theme.dart';

/// Compact image previews for the files attached to a saved ERP document.
/// Local queued photos are shown beside server files until synchronization
/// uploads them.
class AttachmentPreviewStrip extends StatelessWidget {
  const AttachmentPreviewStrip({
    super.key,
    required this.attachments,
    this.waiting = const [],
    this.loading = false,
  });

  final List<Map<String, dynamic>> attachments;

  /// Files still on the phone, each with how far its upload is.
  final List<(String path, String state)> waiting;
  final bool loading;

  static const _imageExtensions = {
    'jpg',
    'jpeg',
    'png',
    'webp',
    'gif',
    'bmp',
    'heic',
    'heif',
  };

  static bool _isImage(String path) {
    final extension = path.split('?').first.split('.').last.toLowerCase();
    return _imageExtensions.contains(extension);
  }

  @override
  Widget build(BuildContext context) {
    if (!loading && attachments.isEmpty && waiting.isEmpty) {
      return const SizedBox.shrink();
    }

    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.attach_file_rounded, size: 18),
              const SizedBox(width: 6),
              Text(
                'المرفقات (${attachments.length + waiting.length})',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              if (loading) ...[
                const SizedBox(width: 8),
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ],
            ],
          ),
          if (waiting.isNotEmpty || attachments.isNotEmpty) ...[
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (path, state) in waiting)
                    _labelled(LocalAttachment(path: path), state),
                  for (final file in attachments)
                    _labelled(_serverFilePreview(context, file), 'تم الرفع'),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  static Widget _labelled(Widget preview, String state) => Column(
    children: [
      preview,
      Padding(
        padding: const EdgeInsetsDirectional.only(top: 4, end: 8),
        child: Text(
          state,
          style: const TextStyle(fontSize: 10, color: AppColors.midGray),
        ),
      ),
    ],
  );

  Widget _serverFilePreview(BuildContext context, Map<String, dynamic> file) {
    final path = (file['file_url'] ?? '').toString();
    final fileName = (file['file_name'] ?? path).toString();
    if (!_isImage(fileName) && !_isImage(path)) {
      return _fileTile(fileName, onTap: () => _open(context, path, fileName));
    }

    return FutureBuilder<(String, Map<String, String>)>(
      future: _requestFor(path),
      builder: (context, snapshot) {
        if (snapshot.hasError) return _preview(child: _brokenPreview());
        if (!snapshot.hasData) return _preview(child: _loadingPreview());
        final (url, headers) = snapshot.data!;
        return _preview(
          child: Image.network(
            url,
            headers: headers,
            width: 76,
            height: 76,
            fit: BoxFit.cover,
            errorBuilder: (context, error, stackTrace) => _brokenPreview(),
          ),
          onTap: () => _showImage(
            context,
            Image.network(url, headers: headers, fit: BoxFit.contain),
          ),
        );
      },
    );
  }

  Future<(String, Map<String, String>)> _requestFor(String path) async {
    if (path.trim().isEmpty) throw StateError('File URL is empty');
    final domain = await AuthService.currentDomain();
    final token = await AuthService.currentAccessToken();
    if (domain == null || token == null) {
      throw StateError('No authenticated file session');
    }
    final uri = Uri.tryParse(path);
    final resolved = uri?.hasScheme == true
        ? uri!
        : Uri.parse('$domain/').resolve(path);
    final sameSite = resolved.host == Uri.parse(domain).host;
    return (
      resolved.toString(),
      sameSite ? {'Authorization': 'Bearer $token'} : <String, String>{},
    );
  }

  static Widget _preview({required Widget child, VoidCallback? onTap}) =>
      Container(
        width: 76,
        height: 76,
        margin: const EdgeInsetsDirectional.only(end: 8),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppColors.lightGray,
          borderRadius: BorderRadius.circular(10),
        ),
        child: onTap == null ? child : InkWell(onTap: onTap, child: child),
      );

  static Widget _fileTile(String name, {VoidCallback? onTap}) => _preview(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.all(6),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.insert_drive_file_outlined, size: 24),
          Text(
            name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 9),
          ),
        ],
      ),
    ),
  );

  /// Hands the file to whichever app on the phone opens its kind.
  static Future<void> _open(
    BuildContext context,
    String url,
    String name,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final bytes = await ErpService.fileBytes(url);
      final folder = await getTemporaryDirectory();
      final file = File(p.join(folder.path, p.basename(name)));
      await file.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path)]));
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(e is ErpException ? e.message : 'تعذر فتح الملف.'),
        ),
      );
    }
  }

  Widget _loadingPreview() => const Center(
    child: SizedBox(
      width: 18,
      height: 18,
      child: CircularProgressIndicator(strokeWidth: 2),
    ),
  );

  static Widget _brokenPreview() => const Center(
    child: Icon(Icons.broken_image_outlined, color: AppColors.midGray),
  );

  static void _showImage(BuildContext context, Widget image) {
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(16),
        child: InteractiveViewer(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width,
              maxHeight: MediaQuery.sizeOf(context).height * 0.85,
            ),
            child: image,
          ),
        ),
      ),
    );
  }
}

/// A picture or file that is still on the phone only.
class LocalAttachment extends StatelessWidget {
  const LocalAttachment({super.key, required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    if (!AttachmentPreviewStrip._isImage(path)) {
      return AttachmentPreviewStrip._fileTile(
        // Without the time stamp the copy was given.
        p.basename(path).replaceFirst(RegExp(r'^\d+_'), ''),
      );
    }
    return AttachmentPreviewStrip._preview(
      child: Image.file(
        File(path),
        width: 76,
        height: 76,
        cacheWidth: 228,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) =>
            AttachmentPreviewStrip._brokenPreview(),
      ),
      onTap: () => AttachmentPreviewStrip._showImage(
        context,
        Image.file(File(path), fit: BoxFit.contain),
      ),
    );
  }
}
