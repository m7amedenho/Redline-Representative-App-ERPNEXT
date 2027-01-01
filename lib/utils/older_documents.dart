import 'dart:async';

import 'package:flutter/material.dart';

import '../services/erp_service.dart';
import '../theme/app_theme.dart';
import 'arabic_search.dart';
import 'companies.dart';

/// The list screens keep the latest documents on the phone. This looks for
/// the rest on the server: what is searched for, one state, or just older.
mixin OlderDocuments<T extends StatefulWidget> on State<T> {
  static const page = 100;

  String get listDoctype;
  List<String> get listFields;

  List<Map<String, dynamic>> _found = const [];
  String _query = '';
  String? _state;
  int _pages = 0;
  int _request = 0;
  bool _searching = false, _failed = false, _more = false;
  Timer? _wait;

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  /// [latest] and what was found, each document once, the newest first.
  List<Map<String, dynamic>> withOlder(List<Map<String, dynamic>> latest) {
    if (_found.isEmpty) return latest;
    final names = {for (final row in latest) row['name']};
    return [...latest, ..._found.where((row) => !names.contains(row['name']))]
      ..sort((a, b) => '${b['modified']}'.compareTo('${a['modified']}'));
  }

  /// To be called when the search text or the state filter changes.
  void lookFor(String query, String? state) {
    if (query == _query && state == _state) return;
    _query = query;
    _state = state;
    _request++;
    _wait?.cancel();
    final any = query.length > 1 || state != null;
    setState(() {
      _pages = any ? 1 : 0;
      _found = const [];
      _more = _failed = false;
      _searching = any;
    });
    if (any) _wait = Timer(const Duration(milliseconds: 500), _fetch);
  }

  Future<void> _showMore() {
    // The first page without a search is what the phone already has.
    setState(() {
      _pages = _pages == 0 ? 2 : _pages + 1;
      _searching = true;
    });
    return _fetch();
  }

  Future<void> _fetch() async {
    final request = ++_request;
    final limit = page * _pages;
    try {
      final like = arabicLike(_query);
      final rows = await ErpService.getList(
        listDoctype,
        filters: [
          ...?Companies.filter,
          if (_state != null) ['workflow_state', '=', _state],
        ],
        orFilters: _query.length > 1
            ? [
                ['customer_name', 'like', like],
                ['customer', 'like', like],
                ['name', 'like', like],
              ]
            : null,
        fields: listFields,
        orderBy: 'modified desc',
        limit: limit,
      );
      if (!mounted || request != _request) return;
      setState(() {
        _found = rows;
        _more = rows.length >= limit;
        _searching = _failed = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _searching = false;
        _failed = true;
      });
    }
  }

  /// What stands under the list; [latest] as given to [withOlder].
  Widget olderFooter(List<Map<String, dynamic>> latest) {
    if (_searching) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2.2),
          ),
        ),
      );
    }
    final more = _pages == 0 ? latest.length >= page : _more;
    if (!_failed && !more) return const SizedBox.shrink();
    return Column(
      children: [
        if (_failed)
          const Text(
            'تعذر الوصول إلى المستندات الأقدم. المعروض هو المحفوظ على الهاتف.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.midGray, fontSize: 12.5),
          ),
        TextButton(
          onPressed: _failed
              ? () {
                  setState(() {
                    _searching = true;
                    _failed = false;
                  });
                  _fetch();
                }
              : _showMore,
          child: Text(_failed ? 'إعادة المحاولة' : 'عرض الأقدم'),
        ),
      ],
    );
  }

  bool get isLookingForOlder => _searching;
}
