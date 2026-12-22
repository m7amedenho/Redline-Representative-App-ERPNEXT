/// One print format exactly as the site keeps it.
class PrintFormatSource {
  const PrintFormatSource({required this.html, required this.css});

  factory PrintFormatSource.fromJson(Map<String, dynamic> json) =>
      PrintFormatSource(
        html: json['html']?.toString() ?? '',
        css: json['css']?.toString() ?? '',
      );

  final String html;
  final String css;
}

class LetterHeadSource {
  const LetterHeadSource({required this.content, required this.footer});
  final String content;
  final String footer;
}

/// Everything needed to print this site's designs with no connection:
/// templates, images, letterheads and the small lookups they use. All of it
/// is downloaded from the site; none of it is written in the app.
class PrintBundle {
  PrintBundle._(this._json);

  /// Throws [FormatException] when the payload is not a usable bundle, so a
  /// bad answer can never replace a good stored copy.
  factory PrintBundle.fromJson(Map<String, dynamic> json) {
    if (json['version'] is! String ||
        json['documents'] is! Map ||
        json['reports'] is! Map) {
      throw const FormatException('Invalid print bundle');
    }
    return PrintBundle._(json);
  }

  static const regularFontToken = '@@font:regular@@';
  static const boldFontToken = '@@font:bold@@';

  final Map<String, dynamic> _json;

  /// Data URIs of the fonts shipped with the app, set once at load time.
  String regularFont = '';
  String boldFont = '';

  String get version => _json['version'] as String;

  Map<String, dynamic> _map(String key) => _json[key] is Map
      ? Map<String, dynamic>.from(_json[key] as Map)
      : const <String, dynamic>{};

  Map<String, PrintFormatSource> _formats(String key) => {
    for (final e in _map(key).entries)
      if (e.value is Map)
        e.key: PrintFormatSource.fromJson(
          Map<String, dynamic>.from(e.value as Map),
        ),
  };

  late final Map<String, PrintFormatSource> documents = _formats('documents');
  late final Map<String, PrintFormatSource> reports = _formats('reports');
  late final Map<String, LetterHeadSource> letterHeads = {
    for (final e in _map('letter_heads').entries)
      if (e.value is Map)
        e.key: LetterHeadSource(
          content: (e.value as Map)['content']?.toString() ?? '',
          footer: (e.value as Map)['footer']?.toString() ?? '',
        ),
  };
  late final Map<String, dynamic> companies = _map('companies');
  late final Map<String, dynamic> translations = _map('translations');
  late final Map<String, dynamic> currencySymbols = _map('currency_symbols');
  late final Map<String, dynamic> _assets = _map('assets');

  String get defaultLetterHead =>
      _json['default_letter_head']?.toString() ?? '';
  String get defaultCompany => _json['default_company']?.toString() ?? '';

  static final _assetToken = RegExp('@@asset:([0-9a-f]+)@@');

  /// Puts the images (sent once each, however many templates use them) and
  /// the fonts back into a rendered page.
  String withAssets(String html) => html
      .replaceAllMapped(_assetToken, (m) => _assets[m[1]]?.toString() ?? '')
      .replaceAll(regularFontToken, regularFont)
      .replaceAll(boldFontToken, boldFont);
}
