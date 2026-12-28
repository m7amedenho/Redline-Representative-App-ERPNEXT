/// Searching names the way people type them: hamzas, ة/ه, ى/ي, tashkeel and
/// spaces do not count, so «ابوحمدي» finds «أبو حمدى».
library;

final _marks = RegExp('[\u0610-\u061A\u064B-\u065F\u0670\u0640ء]');
final _separators = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
const _letters = {
  'أ': 'ا',
  'إ': 'ا',
  'آ': 'ا',
  'ٱ': 'ا',
  'ى': 'ي',
  'ئ': 'ي',
  'ی': 'ي',
  'ؤ': 'و',
  'ة': 'ه',
  'ک': 'ك',
};
final _variants = RegExp('[${_letters.keys.join()}٠-٩]');

final _known = <String, List<String>>{};

/// The words of [text] in one common spelling.
List<String> _words(String text) {
  final known = _known[text];
  if (known != null) return known;
  if (_known.length > 5000) _known.clear();
  return _known[text] = text
      .toLowerCase()
      .replaceAll(_marks, '')
      .replaceAllMapped(
        _variants,
        (m) => _letters[m[0]] ?? '${m[0]!.codeUnitAt(0) - 0x660}',
      )
      .split(_separators)
      .where((w) => w.isNotEmpty)
      .toList();
}

/// How well [query] fits [text], 0 being the best; null when it does not.
int? arabicRank(String text, String query) {
  final asked = _words(query);
  if (asked.isEmpty) return 0;
  final words = _words(text);
  final joined = words.join();
  if (!asked.every(joined.contains)) return null;
  final whole = asked.join();
  if (joined.startsWith(whole)) return 0;
  if (asked.every((a) => words.any((w) => w.startsWith(a)))) return 1;
  return joined.contains(whole) ? 2 : 3;
}

bool arabicMatches(String text, String query) =>
    arabicRank(text, query) != null;

/// The rows that fit [query], the closest first. Equal ones keep their order.
List<T> arabicSearch<T>(
  Iterable<T> rows,
  String query,
  String Function(T row) text,
) {
  if (_words(query).isEmpty) return rows.toList();
  final groups = [<T>[], <T>[], <T>[], <T>[]];
  for (final row in rows) {
    final rank = arabicRank(text(row), query);
    if (rank != null) groups[rank].add(row);
  }
  return [for (final group in groups) ...group];
}

/// The same tolerance for a server `like` filter: any character stands where
/// spellings differ, and anything may stand between words.
String arabicLike(String query) {
  final words = query
      .trim()
      .replaceAll(RegExp('[%_\\\\]'), ' ')
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .map(
        (w) => w
            .replaceFirstMapped(RegExp('^([اأ]بو|عبد)(?=.)'), (m) => '${m[0]}%')
            .replaceAll(RegExp('[اأإآىيئةهوؤ]'), '_'),
      );
  return '%${words.join('%')}%';
}
