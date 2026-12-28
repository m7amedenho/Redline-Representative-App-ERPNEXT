import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../services/sync_engine.dart';

/// Files chosen in a form whose document is not saved yet. A file can only be
/// attached to a saved document, so they are kept on the phone — copied at
/// once, for the system may clear the picker's own copy — and handed to the
/// upload queue together with the document.
class AttachmentDraft extends ChangeNotifier {
  static const maxBytes = 10 * 1024 * 1024;

  @visibleForTesting
  static Directory? debugFolder;

  List<String> _paths = [];
  bool _disposed = false;

  List<String> get paths => List.unmodifiable(_paths);

  /// A durable copy under a name of its own, by which a repeated upload is
  /// recognised. Throws [FileSystemException] when it cannot be made.
  static Future<String> keep(String source, {String? name}) async {
    final folder =
        debugFolder ??
        Directory(
          p.join(
            (await getApplicationSupportDirectory()).path,
            'pending_photos',
          ),
        );
    await folder.create(recursive: true);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final label = name == null
        ? p.extension(source)
        : '_${name.replaceAll(RegExp(r'[\\/:*?"<>|#%]'), '_')}';
    final kept = p.join(folder.path, '$stamp$label');
    await File(source).copy(kept);
    return kept;
  }

  Future<void> add(String source, {String? name}) async {
    final kept = await keep(source, name: name);
    if (_disposed) return _delete([kept]);
    _paths = [..._paths, kept];
    notifyListeners();
  }

  void remove(String path) {
    _paths = _paths.where((other) => other != path).toList();
    unawaited(_delete([path]));
    notifyListeners();
  }

  /// Gives the files to [send]; from then on they are the queue's. They come
  /// back if it throws.
  Future<T> handOver<T>(Future<T> Function(List<String> paths) send) async {
    final handed = _paths;
    _paths = [];
    try {
      final result = await send(handed);
      _changed();
      return result;
    } catch (_) {
      _paths = [...handed, ..._paths];
      _changed();
      rethrow;
    }
  }

  /// Uploads to a document just saved on the server. Never throws: the
  /// document exists, and an error here must not look like it does not.
  Future<void> attachTo(String doctype, String? name) async {
    if (name == null || _paths.isEmpty) return;
    try {
      await handOver((paths) => SyncEngine().attach(doctype, name, paths));
    } catch (e) {
      debugPrint('Attachments not queued: $e');
    }
  }

  /// After the server refused the document: its queued copy keeps the files
  /// it was given, and the form, open for correction, gets its own.
  Future<void> takeBack(List<String> handed) async {
    for (final path in handed) {
      try {
        final name = p.basename(path);
        final cut = name.indexOf('_');
        await add(path, name: cut < 0 ? null : name.substring(cut + 1));
      } on FileSystemException {
        // Already uploaded or removed.
      }
    }
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  static Future<void> _delete(List<String> paths) async {
    for (final path in paths) {
      try {
        await File(path).delete();
      } on FileSystemException {
        // Nothing left to remove.
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_delete(_paths));
    super.dispose();
  }
}
