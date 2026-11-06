import 'dart:io';

import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import '../theme/app_theme.dart';

/// Compact image previews for the files attached to a saved ERP document.
/// Local queued photos are shown beside server files until synchronization
/// uploads them.
class AttachmentPreviewStrip extends StatelessWidget {
  const AttachmentPreviewStrip({
    super.key,
    required this.attachments,
    this.localPaths = const [],
    this.loading = false,
  });

  final List<Map<String, dynamic>> attachments;
  final List<String> localPaths;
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

  bool _isImage(String path) {
    final extension = path.split('?').first.split('.').last.toLowerCase();
    return _imageExtensions.contains(extension);
  }

  @override
  Widget build(BuildContext context) {
    if (!loading && attachments.isEmpty && localPaths.isEmpty) {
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
                'المرفقات (${attachments.length + localPaths.length})',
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
          if (localPaths.isNotEmpty || attachments.isNotEmpty) ...[
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final path in localPaths)
                    if (_isImage(path))
                      _preview(
                        child: Image.file(
                          File(path),
                          width: 76,
                          height: 76,
                          fit: BoxFit.cover,
                          errorBuilder: (context, error, stackTrace) =>
                              _brokenPreview(),
                        ),
                        onTap: () => _showImage(
                          context,
                          Image.file(File(path), fit: BoxFit.contain),
                        ),
                      ),
                  for (final file in attachments)
                    _serverFilePreview(context, file),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _serverFilePreview(BuildContext context, Map<String, dynamic> file) {
    final path = (file['file_url'] ?? '').toString();
    final fileName = (file['file_name'] ?? path).toString();
    if (!_isImage(fileName) && !_isImage(path)) {
      return Container(
        width: 76,
        height: 76,
        margin: const EdgeInsetsDirectional.only(end: 8),
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: AppColors.lightGray,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.insert_drive_file_outlined, size: 24),
            Text(
              fileName,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 9),
            ),
          ],
        ),
      );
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

  Widget _preview({required Widget child, VoidCallback? onTap}) => Container(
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

  Widget _loadingPreview() => const Center(
    child: SizedBox(
      width: 18,
      height: 18,
      child: CircularProgressIndicator(strokeWidth: 2),
    ),
  );

  Widget _brokenPreview() => const Center(
    child: Icon(Icons.broken_image_outlined, color: AppColors.midGray),
  );

  void _showImage(BuildContext context, Widget image) {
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
