import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../services/auth_service.dart';
import '../services/cache_service.dart';
import '../services/erp_service.dart';
import '../widgets/search_picker.dart';

/// Keeps a form on the phone while it is being filled, so that closing the
/// app or an empty battery loses nothing. One is kept for each [form] and
/// signed-in user; signing out removes it with the rest of their data.
class FormDraft {
  FormDraft(this.form, this.read) {
    _life = AppLifecycleListener(onInactive: () => unawaited(flush()));
  }

  static const _doctype = 'FormDraft';
  static const _wait = Duration(milliseconds: 400);

  /// Counts up when a draft appears, goes away or is left behind.
  static final changed = ValueNotifier(0);

  /// Forms on their way to the server at this moment.
  static final _sending = <String>{};

  final String form;

  /// What was entered, or null when nothing was.
  final Map<String, dynamic>? Function() read;

  late final AppLifecycleListener _life;
  Timer? _timer;
  Future<void> _writing = Future.value();
  String? _saved;
  String? _sentKey, _sentAs;

  /// Until [load] has looked, and after [finish], nothing is written.
  bool _paused = true;

  /// Whether what was entered is still kept on the phone.
  bool get isKept => _saved != null;

  static Future<String> _name(String form) async =>
      '${(await AuthService.owners()).firstOrNull ?? ''}|$form';

  /// What was left unfinished in [form], and since when.
  static Future<({Map<String, dynamic> data, DateTime at})?> peek(
    String form,
  ) async {
    if (_sending.contains(form)) return null;
    try {
      final name = await _name(form);
      final kept = await CacheService.read(_doctype, name);
      final data = kept?.rows.firstOrNull;
      if (data == null) return null;
      if (data['_key'] case final String key when await _arrived(form, key)) {
        await CacheService.remove(_doctype, name);
        return null;
      }
      return (data: data, at: kept!.cachedAt);
    } catch (e) {
      debugPrint('Draft not read: $e');
      return null;
    }
  }

  /// Whether the app was closed between saving the document and forgetting
  /// the draft. Unknown counts as no: saved again, it keeps its [key].
  static Future<bool> _arrived(String form, String key) async {
    if (await CacheService.isQueued(key)) return true;
    try {
      final found = await ErpService.getList(
        form == 'sales-invoice' ? 'Sales Invoice' : 'Sales Order',
        filters: [
          ['custom_field_request_key', '=', key],
        ],
        fields: const ['name'],
        limit: 1,
      ).timeout(const Duration(seconds: 3));
      return found.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// The names of the files that kept drafts still need.
  static Future<Set<String>> files() async => {
    for (final data in await CacheService.readAll(_doctype))
      for (final path in data['files'] as List? ?? const [])
        p.basename(path as String),
  };

  Future<({Map<String, dynamic> data, DateTime at})?> load() async {
    final kept = await peek(form);
    _sentKey = kept?.data['_key'] as String?;
    _sentAs = kept?.data['_as'] as String?;
    if (kept != null) _saved = '';
    _paused = false;
    return kept;
  }

  /// Something may have changed.
  void touch() {
    if (!_paused) _timer ??= Timer(_wait, () => unawaited(flush()));
  }

  Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    if (_paused) return _writing;
    final data = read();
    final text = data == null
        ? null
        : jsonEncode({...data, '_key': ?_sentKey, '_as': ?_sentAs});
    if (text == _saved) return _writing;
    final first = (text == null) != (_saved == null);
    _saved = text;
    return _write(text, tell: first);
  }

  /// The key under which [content] is sent. Sent again unchanged, even after
  /// the app was closed in between, it has the same key, by which the server
  /// returns the document it already made instead of making a second.
  Future<String> requestKey(Object content) async {
    final text = jsonEncode(content);
    if (_sentKey == null || _sentAs != text) {
      _sentKey = ErpService.newRequestKey();
      _sentAs = text;
    }
    await flush();
    _sending.add(form);
    return _sentKey!;
  }

  /// Saving ended, whatever came of it.
  void sent() {
    if (_sending.remove(form)) changed.value++;
  }

  /// The form was saved, or given up: there is nothing to come back to.
  Future<void> finish() {
    _timer?.cancel();
    _timer = null;
    _paused = true;
    final key = _sentKey;
    _saved = _sentKey = _sentAs = null;
    return _write(null, tell: true, sentAs: key);
  }

  /// The form is empty again and may be filled anew.
  void restart() => _paused = false;

  /// With [sentAs], only the draft sent under that key is removed, not a new
  /// one begun while it was on its way.
  Future<void> _write(String? text, {required bool tell, String? sentAs}) =>
      _writing = _writing.then((_) async {
        try {
          final name = await _name(form);
          if (sentAs != null) {
            final kept = await CacheService.read(_doctype, name);
            if (kept?.rows.firstOrNull?['_key'] != sentAs) return;
          }
          text == null
              ? await CacheService.remove(_doctype, name)
              : await CacheService.put(_doctype, name, [
                  jsonDecode(text) as Map<String, dynamic>,
                ]);
          if (tell) changed.value++;
        } catch (e) {
          debugPrint('Draft not kept: $e');
        }
      });

  void dispose() {
    if (_timer != null) unawaited(flush());
    _paused = true;
    _life.dispose();
  }
}

Map<String, dynamic>? pickedToJson(PickedRecord? record) => record == null
    ? null
    : {'name': record.name, 'label': record.label, 'subtitle': record.subtitle};

PickedRecord? pickedFromJson(Object? json) => json is! Map
    ? null
    : PickedRecord(
        name: json['name'] as String,
        label: json['label'] as String,
        subtitle: json['subtitle'] as String?,
      );
