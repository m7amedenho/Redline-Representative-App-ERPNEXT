import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../theme/app_theme.dart';
import 'auth_service.dart';
import 'erp_service.dart';
import 'print_bundle.dart';

/// Who this site belongs to, as its administrators filled it in. Every field
/// may be empty: the app then shows REDLINE's own, and prints stay neutral.
class CompanyIdentity {
  CompanyIdentity(this._json);

  static final neutral = CompanyIdentity(const {});

  final Map<String, dynamic> _json;

  String _text(String key) => _json[key]?.toString().trim() ?? '';

  String get version => _text('version');
  String get companyName => _text('company_name');
  String get tagline => _text('tagline');
  String get taxId => _text('tax_id');
  String get phone => _text('phone');
  String get email => _text('email');
  String get website => _text('website');
  late final Color? primaryColor = _color('primary_color');
  late final Color? lightColor = _color('light_color');

  /// Server methods returning finished PDF files: `document`, `statement`,
  /// `report`. A missing key means "draw it on the phone".
  Map<String, String> get printMethods => {
    if (_json['print_methods'] is Map)
      for (final e in (_json['print_methods'] as Map).entries)
        if (e.value is String && (e.value as String).isNotEmpty)
          e.key.toString(): e.value as String,
  };

  late final Uint8List? logo = _image('logo');
  late final Uint8List? headerImage = _image('header_image');
  late final Uint8List? footerImage = _image('footer_image');

  Color? _color(String key) {
    final hex = _text(key).replaceFirst('#', '');
    final value = hex.length == 6 ? int.tryParse(hex, radix: 16) : null;
    return value == null ? null : Color(0xFF000000 | value);
  }

  Uint8List? _image(String key) {
    final image = _json[key];
    if (image is! Map || image['data'] is! String) return null;
    // Flutter and the PDF writer draw bitmaps only.
    if (image['mime']?.toString().contains('svg') ?? false) return null;
    try {
      return base64Decode(image['data'] as String);
    } on FormatException {
      return null;
    }
  }
}

/// Everything about a site that the app must not know by itself: the company
/// identity, its print designs, and which optional server parts it has.
///
/// Offline first. Each answer is kept in its own file under a folder named
/// after the site, survives logout, and is replaced only by a complete newer
/// answer — a failed call never touches what is stored.
class SiteSettings extends ChangeNotifier {
  SiteSettings._();
  static final instance = SiteSettings._();

  static const _identityFile = 'identity.json';
  static const _printFile = 'print_bundle.json';
  static const _featuresFile = 'features.json';

  @visibleForTesting
  static Directory? debugRoot;

  String? _site;
  CompanyIdentity _identity = CompanyIdentity.neutral;
  PrintBundle? _bundle;
  bool? _fieldOperations;
  Future<void>? _refreshing;

  CompanyIdentity get identity => _identity;

  @visibleForTesting
  void debugReset() {
    _site = null;
    _apply(CompanyIdentity.neutral);
    _bundle = null;
    _fieldOperations = null;
    _refreshing = null;
  }

  @visibleForTesting
  void debugIdentity(Map<String, dynamic> json) =>
      _apply(CompanyIdentity(json));

  Future<File> _file(String site, String name) async {
    final root = debugRoot ?? await getApplicationSupportDirectory();
    final host = Uri.tryParse(site)?.host ?? site;
    final folder = host.replaceAll(RegExp('[^A-Za-z0-9.-]'), '_');
    final dir = Directory(p.join(root.path, 'site_settings', folder));
    await dir.create(recursive: true);
    return File(p.join(dir.path, name));
  }

  Future<Map<String, dynamic>?> _read(String site, String name) async {
    try {
      final file = await _file(site, name);
      if (!await file.exists()) return null;
      final json = jsonDecode(await file.readAsString());
      return json is Map ? Map<String, dynamic>.from(json) : null;
    } catch (_) {
      return null;
    }
  }

  /// Written aside then renamed, so an interrupted write leaves the old copy.
  Future<void> _write(
    String site,
    String name,
    Map<String, dynamic> json,
  ) async {
    final file = await _file(site, name);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode(json), flush: true);
    await temp.rename(file.path);
  }

  void _apply(CompanyIdentity identity) {
    _identity = identity;
    AppColors.accent = identity.primaryColor ?? AppColors.redline;
    notifyListeners();
  }

  /// Loads the stored copy for the signed-in site. No network.
  Future<String?> loadStored() async {
    final site = await AuthService.currentDomain();
    if (site == null || site == _site) return site;
    final identity = await _read(site, _identityFile);
    final features = await _read(site, _featuresFile);
    _site = site;
    _bundle = null;
    _fieldOperations = features?['field_operations'] as bool?;
    _apply(
      identity == null ? CompanyIdentity.neutral : CompanyIdentity(identity),
    );
    return site;
  }

  /// Asks the site for anything newer than the stored copy. Never throws.
  Future<void> refresh() =>
      _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<void> _refresh() async {
    try {
      final site = await loadStored();
      if (site == null) return;
      await Future.wait([
        _quietly(() => _refreshIdentity(site)),
        _quietly(() => _refreshBundle(site)),
        _quietly(() => _refreshFeatures(site)),
      ]);
    } catch (_) {}
  }

  static Future<void> _quietly(Future<void> Function() call) async {
    try {
      await call();
    } catch (_) {
      // Offline, or the site has no such method: the stored copy stays.
    }
  }

  /// The user may have moved to another site while the call was running.
  Future<bool> _still(String site) async =>
      site == _site && site == await AuthService.currentDomain();

  Future<void> _refreshIdentity(String site) async {
    final stored = _identity.version;
    final answer = await ErpService.callMethod(
      '/api/method/red_app.mobile_settings.get_app_settings',
      params: {if (stored.isNotEmpty) 'version': stored},
    );
    if (answer['changed'] != true || answer['version'] is! String) return;
    if (!await _still(site)) return;
    await _write(site, _identityFile, answer);
    _apply(CompanyIdentity(answer));
  }

  Future<void> _refreshBundle(String site) async {
    final stored = (await printBundle())?.version;
    final answer = await ErpService.callMethod(
      '/api/method/red_app.mobile_print.get_print_bundle',
      params: {'version': ?stored},
    );
    if (answer['changed'] != true) return;
    final bundle = PrintBundle.fromJson(answer);
    if (!await _still(site)) return;
    await _write(site, _printFile, answer);
    _bundle = await _withFonts(bundle);
  }

  Future<bool> _refreshFeatures(String site) async {
    bool enabled;
    try {
      final answer = await ErpService.callMethod(
        '/api/method/red_app.mobile_print.site_features',
      );
      final value = answer['field_operations'];
      if (value is! bool) {
        throw const ErpException('لم يُرجع السيرفر ردًا مفهومًا.');
      }
      enabled = value;
    } on ErpException catch (e) {
      if (!e.serverRejected || e.sessionExpired) rethrow;
      // A server older than `site_features`: ask the module itself.
      try {
        await ErpService.callMethod('${ErpService.operations}customer_scope');
        enabled = true;
      } on ErpException catch (e) {
        if (!e.serverRejected || e.sessionExpired) rethrow;
        // One refusal does not undo what this site already proved it has.
        enabled = _fieldOperations ?? false;
      }
    }
    if (!await _still(site)) return enabled;
    _fieldOperations = enabled;
    await _write(site, _featuresFile, {'field_operations': enabled});
    return enabled;
  }

  /// Whether the site has red_app's field operations. Uses the stored answer;
  /// asks once when there is none, and throws when that cannot be answered.
  Future<bool> hasFieldOperations() async {
    final site = await loadStored();
    if (site == null) return false;
    return _fieldOperations ?? await _refreshFeatures(site);
  }

  /// This site's print designs as last downloaded, or null.
  Future<PrintBundle?> printBundle() async {
    final site = await loadStored();
    if (site == null) return null;
    if (_bundle != null) return _bundle;
    final json = await _read(site, _printFile);
    if (json == null) return null;
    try {
      return _bundle = await _withFonts(PrintBundle.fromJson(json));
    } catch (_) {
      return null;
    }
  }

  static Future<PrintBundle> _withFonts(PrintBundle bundle) async {
    Future<String> font(String name) async {
      final data = await rootBundle.load('assets/fonts/$name.ttf');
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      return 'data:font/ttf;base64,${base64Encode(bytes)}';
    }

    bundle.regularFont = await font('Cairo-Regular');
    bundle.boldFont = await font('Cairo-Bold');
    return bundle;
  }
}
