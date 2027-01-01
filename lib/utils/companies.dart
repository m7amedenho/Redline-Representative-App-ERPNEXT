import 'package:flutter/foundation.dart';

import '../services/auth_service.dart';
import '../services/cache_service.dart';
import '../services/erp_service.dart';

/// The company the app works in, for a user who may open several. Chosen in
/// the account screen and named to the server with every request, which
/// checks it again; see erpnext/red_app_patch/company_choice.py.
class Companies extends ChangeNotifier {
  Companies._();
  static final instance = Companies._();

  static const header = 'X-Red-Company';

  List<String> _names = const [];
  String? _default, _picked;
  int? _epoch;

  /// Empty unless there is something to choose from.
  List<String> get names =>
      _names.length > 1 && _epoch == AuthService.sessionEpoch
      ? _names
      : const [];

  /// Null for a user with one company: the server then knows it by itself.
  String? get current => names.isEmpty
      ? null
      : names.contains(_picked)
      ? _picked
      : names.contains(_default)
      ? _default
      : null;

  /// Keeps what is saved on the phone for one company apart from another.
  static String key(String base) {
    final company = instance.current;
    return company == null ? base : '$base|$company';
  }

  /// For lists of documents that carry a company.
  static List<List<dynamic>>? get filter {
    final company = instance.current;
    return company == null
        ? null
        : [
            ['company', '=', company],
          ];
  }

  Future<String> _scope() async =>
      '${await AuthService.currentDomain()}|${await AuthService.currentUserId()}';

  /// The copy saved on the phone. Never throws.
  Future<void> load() async {
    try {
      final epoch = AuthService.sessionEpoch;
      final scope = await _scope();
      final list = await CacheService.read('Companies', scope);
      final picked = await CacheService.read('CompanyPicked', scope);
      if (epoch != AuthService.sessionEpoch) return;
      _set(
        epoch,
        list?.rows.firstOrNull,
        picked?.rows.firstOrNull?['name'] as String?,
      );
    } catch (_) {}
  }

  /// The company work is done in, as the phone knows it: also that of a user
  /// with only one.
  static Future<String?> saved() async {
    final current = instance.current;
    if (current != null) return current;
    final list = (await CacheService.read(
      'Companies',
      await instance._scope(),
    ))?.rows.firstOrNull;
    final names = (list?['companies'] as List?) ?? const [];
    return names.length == 1 ? names.single as String? : null;
  }

  /// Asks the server for the user's companies. Never throws: offline, or on a
  /// site without this, the saved copy stays.
  Future<void> refresh() async {
    try {
      final epoch = AuthService.sessionEpoch;
      final scope = await _scope();
      if (!await ErpService.isFieldSite) return;
      final answer = await ErpService.callMethod(
        '/api/method/red_app.company_choice.my_companies',
      );
      if (answer['companies'] is! List || epoch != AuthService.sessionEpoch) {
        return;
      }
      await CacheService.put('Companies', scope, [answer]);
      await load();
    } catch (_) {}
  }

  Future<void> pick(String name) async {
    if (!names.contains(name)) return;
    await CacheService.put('CompanyPicked', await _scope(), [
      {'name': name},
    ]);
    _picked = name;
    notifyListeners();
  }

  void _set(int epoch, Map<String, dynamic>? list, String? picked) {
    _epoch = epoch;
    _names = ((list?['companies'] as List?) ?? const [])
        .whereType<String>()
        .toList();
    _default = list?['default'] as String?;
    _picked = picked;
    notifyListeners();
  }

  @visibleForTesting
  void debugSet(List<String> names, {String? fallback}) => _set(
    AuthService.sessionEpoch,
    {'companies': names, 'default': fallback},
    null,
  );
}
