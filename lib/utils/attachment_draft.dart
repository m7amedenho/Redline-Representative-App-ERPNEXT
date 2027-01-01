import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../services/sync_engine.dart';
import 'photo_shrink.dart';

class AttachmentTooBig implements Exception {
  const AttachmentTooBig();
}

/// Files chosen in a form whose document is not saved yet. A file can only be
/// attached to a saved document, so they are kept on the phone — copied at
/// once, for the system may clear the picker's own copy — and handed to the
/// upload queue together with the document.
class AttachmentDraft extends ChangeNotifier {
  /// The server takes requests of up to 50 MB.
  static const maxBytes = 48 * 1024 * 1024;

  static const _documents = {
    '.pdf',
    '.doc',
    '.docx',
    '.xls',
    '.xlsx',
    '.txt',
    '.csv',
  };

  @visibleForTesting
  static Directory? debugFolder;

  List<String> _paths = [];
  Future<void>? _choosing;
  bool _disposed = false;

  List<String> get paths => List.unmodifiable(_paths);

  /// Whether chosen files are still being made ready.
  bool get isBusy => _choosing != null;

  static Future<Directory> folder() async =>
      debugFolder ??
      Directory(
        p.join((await getApplicationSupportDirectory()).path, 'pending_photos'),
      );

  /// A durable copy under a name of its own, by which a repeated upload is
  /// recognised; a picture is made light first, or kept as it is when that
  /// fails. Throws [FileSystemException] when the copy cannot be made and
  /// [AttachmentTooBig] when the server would not take it.
  static Future<String> keep(
    String source, {
    String? name,
    bool shrink = true,
  }) async {
    final into = await folder();
    await into.create(recursive: true);
    final light =
        shrink && !_documents.contains(p.extension(source).toLowerCase())
        ? await PhotoShrink.jpeg(source)
        : null;
    if (light == null && await File(source).length() > maxBytes) {
      throw const AttachmentTooBig();
    }
    final label = name == null
        ? p.extension(source)
        : '_${name.replaceAll(RegExp(r'[\\/:*?"<>|#%]'), '_')}';
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final kept = p.join(
      into.path,
      '$stamp${light == null ? label : p.setExtension(label, '.jpg')}',
    );
    // Under its name only when complete.
    final part = File('$kept.part');
    if (light == null) {
      await File(source).copy(part.path);
    } else {
      await part.writeAsBytes(light, flush: true);
    }
    await part.rename(kept);
    return kept;
  }

  /// Runs [choose], which adds files; saving waits for it, so that a file
  /// still being made ready is not left behind.
  Future<void> during(Future<void> Function() choose) async {
    if (_choosing != null) return;
    final done = Completer<void>();
    _choosing = done.future;
    _changed();
    try {
      await choose();
    } finally {
      _choosing = null;
      done.complete();
      _changed();
    }
  }

  Future<void> add(String source, {String? name, bool shrink = true}) async {
    final kept = await keep(source, name: name, shrink: shrink);
    if (_disposed) return _delete([kept]);
    _paths = [..._paths, kept];
    notifyListeners();
  }

  /// Files chosen before the app was closed, those still there.
  void restore(Iterable<String> kept) {
    _paths = [
      for (final path in kept)
        if (File(path).existsSync()) path,
    ];
    notifyListeners();
  }

  void clear() {
    unawaited(_delete(_paths));
    _paths = [];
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
    await _choosing;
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
    if (name == null || _paths.isEmpty && !isBusy) return;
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
        await add(
          path,
          name: cut < 0 ? null : name.substring(cut + 1),
          shrink: false,
        );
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
  void dispose({bool keepFiles = false}) {
    _disposed = true;
    if (!keepFiles) unawaited(_delete(_paths));
    super.dispose();
  }
}
