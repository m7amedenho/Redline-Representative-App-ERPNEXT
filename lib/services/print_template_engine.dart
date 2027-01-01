import 'dart:convert';

import 'package:jinja/jinja.dart';

import '../utils/companies.dart';
import 'print_bundle.dart';

/// Runs the site's own ERPNext print formats (Jinja) on the phone.
///
/// The design itself is never written here: the template, its CSS, images
/// and letterhead all come from the server through [PrintBundle]. This class
/// only supplies the few `frappe.*` helpers those templates call, answered
/// from the document in hand instead of the database.
class PrintTemplateEngine {
  PrintTemplateEngine(this.bundle);

  final PrintBundle bundle;

  /// Batch numbers the app already loaded for an item row.
  static const batchesKey = '_batches';

  // Any `String Function` with two free parameters looks like a macro to the
  // package and gets its arguments packed, hence the `Object?` returns below.
  // The optimizer shares one list between loop turns (`set x = []`): off.
  late final Environment _env = Environment(
    optimize: false,
    getAttribute: _attribute,
    getItem: _item,
    filters: {
      'e': _escape,
      'escape': _escape,
      'format': (Object? a, Object? b) => _percentFormat(a, b) as Object?,
      'striptags': (Object? v) => _stripTags(_text(v)),
      'first': (Object? v) => _list(v).firstOrNull,
      'last': (Object? v) => _list(v).lastOrNull,
      'list': _list,
      'float': (Object? v, [num fallback = 0]) => _num(v) ?? fallback,
      'sum': (Object? v) =>
          _list(v).fold<num>(0, (sum, x) => sum + (_num(x) ?? 0)),
      'unique': (Object? v) => _list(v).toSet().toList(),
      'select': (Object? v) => _list(v).where(_truthy).toList(),
      // The package hands this one filter its arguments still packed.
      'map': (Object? v, List<Object?> _, Map<Object?, Object?> named) => [
        for (final row in _list(v)) _attribute(_text(named['attribute']), row),
      ],
      'selectattr': (Object? v, String name, [String? test, Object? other]) => [
        for (final row in _list(v))
          if (test == null
              ? _truthy(_attribute(name, row))
              : _attribute(name, row) == other)
            row,
      ],
    },
  );

  /// Batch number → expiry date, for the items being printed.
  Map<String, String> _batchExpiry = const {};
  Map<String, dynamic> _doc = const {};

  /// One document in the site's print format for its type, as a full page.
  ///
  /// [stamp] is always shown: a copy drawn on the phone has no signatures,
  /// so it must never look like an approved document.
  String document({
    required String doctype,
    required Map<String, dynamic> doc,
    required String stamp,
    required String stampNote,
    Map<String, String> batchExpiry = const {},
  }) {
    final format = bundle.documents[doctype];
    if (format == null) throw StateError('No print format for $doctype');
    _batchExpiry = batchExpiry;
    _doc = {...doc, 'doctype': doctype};
    final body = _env.fromString(format.html).render({
      ..._globals,
      'doc': _Doc(_doc, this),
      'no_letterhead': 0,
      'approval_panel': (Object? _) => <String, Object?>{
        'slots': const <Object?>[],
        'stamp': {'text': stamp, 'kind': 'wait', 'note': stampNote},
      },
    });
    return _page(css: format.css, body: body);
  }

  /// A table (statement, stock movement, expenses…) in the site's report
  /// design, with its letterhead on every page.
  String report({
    required String reportName,
    required List<Map<String, dynamic>> columns,
    required List<Map<String, dynamic>> rows,
    required Map<String, dynamic> filters,
    required String stamp,
  }) {
    final format =
        bundle.reports[reportName] ?? bundle.reports.values.firstOrNull;
    if (format == null) throw StateError('No report format');
    _batchExpiry = const {};
    _doc = const {};
    final body = _env.fromString(format.html).render({
      ..._globals,
      'columns': columns,
      'data': rows,
      'filters': filters,
      'report': {'report_name': reportName},
      'no_letterhead': 0,
    });
    final head = bundle.letterHeads[bundle.defaultLetterHead];
    final header = head == null
        ? ''
        : _env.fromString(head.content).render({..._globals, 'doc': null});
    return _page(
      css: format.css,
      landscape: true,
      header: header,
      body: '$body<div id="footer-html">${head?.footer ?? ''}</div>',
      stamp: stamp,
    );
  }

  /// Wraps a rendered format for the phone's own HTML-to-PDF converter,
  /// which (unlike the server's) has no separate header/footer files: the
  /// table head and the fixed footer are what repeat on every page here.
  String _page({
    required String css,
    required String body,
    String header = '',
    String stamp = '',
    bool landscape = false,
  }) {
    final html =
        '''
<!DOCTYPE html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><style>
@font-face{font-family:Cairo;font-weight:400;src:url(${PrintBundle.regularFontToken})}
@font-face{font-family:Cairo;font-weight:700;src:url(${PrintBundle.boldFontToken})}
*{box-sizing:border-box}
.m-page{width:100%;border-collapse:collapse}
.m-page>*>tr>td{padding:0;border:0}
$css
</style></head><body><table class="m-page"><thead><tr><td><div class="m-head-space"></div><div class="letter-head">$header</div></td></tr></thead>
<tbody><tr><td><div class="print-format">$body</div></td></tr></tbody>
<tfoot><tr><td><div class="m-foot-space"></div></td></tr></tfoot></table>
${stamp.isEmpty ? '' : '<div class="m-stamp">${_escape(stamp)}</div>'}
<style>
@page{size:${landscape ? 'A4 landscape' : 'A4'};margin:0 0 5mm;@bottom-center{content:"صفحة " counter(page) " من " counter(pages);font:8pt Cairo;color:#4a5a50}}
html,body{margin:0!important;padding:0!important;background:#fff}
.print-format{margin:0!important;padding:0!important;max-width:none!important}
#footer-html{position:fixed;bottom:0;left:0;right:0;display:block!important}
#footer-html .visible-pdf{display:none}
.m-head-space{height:${landscape ? 0 : 4}mm}
.m-foot-space{height:26mm}
.m-stamp{position:fixed;bottom:20mm;left:0;right:0;text-align:center;font:700 9pt/5mm Cairo;color:#b36b00}
</style></body></html>''';
    return bundle.withAssets(html);
  }

  Map<String, Object?> get _globals => {
    // A design holds an Arabic half and an English one.
    'print_lang': () => 'ar' as Object?,
    'say': (Object? text) => text,
    '_': (Object? v, [Object? _, Object? _]) =>
        bundle.translations[_text(v)] ?? _text(v),
    'frappe': {
      'format': (Object? v, [Object? df, Object? _]) =>
          _formatField(v, df) as Object?,
      // Only asked for the batches inside an item's bundle.
      'get_all': (Object? _, {Object? filters, Object? fields}) => [
        for (final item in _list(_doc['items']).whereType<Map>())
          if (filters is Map &&
              item['serial_and_batch_bundle'] == filters['parent'])
            for (final batch in _list(item[batchesKey])) {'batch_no': batch},
      ],
      'db': {
        'get_default': (Object? key) => key == 'company'
            ? Companies.instance.current ?? bundle.defaultCompany
            : null,
        'get_value': _dbValue,
      },
      'utils': {
        'fmt_money': (Object? v, {Object? precision, Object? currency}) =>
            money(v, (_num(precision) ?? 2).toInt()),
        'formatdate': (Object? v, [Object? _]) => date(v) as Object?,
        // Only ever compared with another date, so a number (20261222) does.
        'getdate': (Object? v) =>
            int.tryParse(
              _text(v).split(RegExp('[ T]')).first.replaceAll('-', ''),
            ) ??
            0,
        'today': () => DateTime.now().toIso8601String().split('T').first,
        // The server already wrote the amount in words on a saved document.
        'money_in_words': (Object? _, [Object? _]) => _doc['in_words'] ?? '',
      },
    },
  };

  Object? _dbValue(
    Object? doctype,
    Object? name,
    Object? field, {
    // The name the templates use.
    // ignore: non_constant_identifier_names
    Object? as_dict,
  }) {
    final key = _text(name);
    return switch (doctype) {
      'Company' => bundle.companies[key],
      'Letter Head' => bundle.letterHeads[key]?.footer,
      'Batch' => _batchExpiry[key],
      _ => null,
    };
  }

  // ---- Values as ERPNext prints them -------------------------------

  static String money(Object? value, [int precision = 2]) {
    final number = _num(value) ?? 0;
    final fixed = number.abs().toStringAsFixed(precision);
    final parts = fixed.split('.');
    final whole = parts.first.replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (_) => ',',
    );
    final sign = number < 0 && double.parse(fixed) != 0 ? '-' : '';
    return '$sign$whole${parts.length > 1 ? '.${parts[1]}' : ''}';
  }

  static String date(Object? value) {
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(_text(value));
    return match == null ? _text(value) : '${match[3]}-${match[2]}-${match[1]}';
  }

  String _formatField(Object? value, Object? df) {
    if (value == null) return '';
    final type = df is Map ? df['fieldtype'] : null;
    if (type == 'Date' || type == 'Datetime') return date(value);
    if (type == 'Currency') return money(value);
    return _escape(value);
  }

  String _formatted(String field) {
    final value = _doc[field];
    if (value == null) return '';
    if (value is! num) return date(value);
    final symbol = _text(bundle.currencySymbols[_text(_doc['currency'])]);
    return symbol.isEmpty ? money(value) : '$symbol ${money(value)}';
  }

  // ---- Python behaviour the templates rely on ----------------------

  Object? _attribute(String name, Object? object) {
    if (object == null) return null;
    if (object is _Doc) {
      if (name == 'get') return object.get;
      if (name == 'get_formatted') return object.formatted;
      return object.data[name];
    }
    if (object is Map) {
      if (object.containsKey(name)) return object[name];
      return switch (name) {
        'get' => (Object? key, [Object? fallback]) => object[key] ?? fallback,
        'items' => () => [
          for (final e in object.entries) [e.key, e.value],
        ],
        'values' => () => object.values.toList(),
        'keys' => () => object.keys.toList(),
        'update' => (Map<Object?, Object?> other) {
          object.addAll(other);
          return null;
        },
        _ => null,
      };
    }
    if (object is List) {
      return switch (name) {
        'append' => (Object? v) {
          object.add(v);
          return null;
        },
        'insert' => (int i, Object? v) {
          object.insert(i, v);
          return null;
        },
        _ => null,
      };
    }
    if (object is String) {
      return switch (name) {
        'startswith' => (String s) => object.startsWith(s),
        'endswith' => (String s) => object.endsWith(s),
        'replace' => (String a, String b) => object.replaceAll(a, b),
        'title' =>
          () => object
              .split(' ')
              .map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1))
              .join(' '),
        'strip' => ([String? chars]) => _strip(object, chars, left: true),
        'rstrip' => ([String? chars]) => _strip(object, chars),
        'format' => (Object? v) => _braceFormat(object, v),
        _ => null,
      };
    }
    return _item(name, object);
  }

  static Object? _item(Object? key, dynamic object) {
    if (object == null) return null;
    if (object is _Doc) return object.data[key];
    if (object is Map) return object[key];
    if (object is List) {
      if (key is! int) return null;
      final i = key < 0 ? object.length + key : key;
      return i >= 0 && i < object.length ? object[i] : null;
    }
    try {
      // Jinja's own loop and namespace objects.
      // ignore: avoid_dynamic_calls
      return object[key];
    } on NoSuchMethodError {
      return null;
    }
  }

  static String _strip(String s, String? chars, {bool left = false}) {
    final set = chars ?? ' \t\r\n';
    var a = 0;
    var b = s.length;
    while (left && a < b && set.contains(s[a])) {
      a++;
    }
    while (b > a && set.contains(s[b - 1])) {
      b--;
    }
    return s.substring(a, b);
  }

  static String _braceFormat(String pattern, Object? value) {
    final spec = RegExp(r'\{:,\.(\d+)f\}').firstMatch(pattern);
    return pattern.replaceFirst(
      RegExp(r'\{[^}]*\}'),
      spec == null ? _text(value) : money(value, int.parse(spec[1]!)),
    );
  }

  static String _percentFormat(Object? pattern, Object? value) {
    final number = _num(value) ?? 0;
    final text = _text(pattern);
    if (text.contains('%g')) {
      final plain = number == number.roundToDouble()
          ? number.toStringAsFixed(0)
          : number.toStringAsFixed(6).replaceFirst(RegExp(r'0+$'), '');
      return text.replaceFirst('%g', plain);
    }
    final fixed = RegExp(r'%\.(\d+)f').firstMatch(text);
    return fixed == null
        ? text.replaceFirst(RegExp('%[sd]'), _text(value))
        : text.replaceFirst(
            fixed[0]!,
            number.toStringAsFixed(int.parse(fixed[1]!)),
          );
  }

  static String _text(Object? v) => v?.toString() ?? '';
  static String _stripTags(String v) =>
      v.replaceAll(RegExp('<[^>]*>'), '').trim();
  static String _escape(Object? v) =>
      const HtmlEscape(HtmlEscapeMode.attribute).convert(_text(v));
  static num? _num(Object? v) => v is num ? v : num.tryParse(_text(v));
  static List<Object?> _list(Object? v) => switch (v) {
    null => <Object?>[],
    final Map<Object?, Object?> m => m.keys.toList(),
    final Iterable<Object?> i => i.toList(),
    _ => <Object?>[v],
  };
  static bool _truthy(Object? v) =>
      !(v == null ||
          v == false ||
          v == 0 ||
          v == '' ||
          (v is Iterable && v.isEmpty) ||
          (v is Map && v.isEmpty));
}

class _Doc {
  _Doc(this.data, this._engine);
  final Map<String, dynamic> data;
  final PrintTemplateEngine _engine;

  Object? get(Object? key, [Object? fallback]) => data[key] ?? fallback;
  String formatted(Object? key) => _engine._formatted(key.toString());
}
