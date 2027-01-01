import 'dart:convert';

/// Which of the notices swiped off the phone were read, and up to when the
/// list was looked at.
///
/// One swiped by itself was seen. Several gone at the same moment were
/// cleared together without a look, so they stay unread.
({List<String> read, int until}) readOfSwiped(
  String json, {
  required String user,
  required int now,
}) {
  final rows = [
    for (final row in jsonDecode(json) as List)
      (
        name: '${(row as Map)['name']}',
        user: '${row['user'] ?? ''}',
        at: (row['at'] as num).toInt(),
      ),
  ]..sort((a, b) => a.at.compareTo(b.at));
  // The rest of a group may still be on its way.
  final until = now - 2 * _together;
  final read = <String>[];
  for (final (i, row) in rows.indexed) {
    if (row.at > until) break;
    final alone =
        (i == 0 || row.at - rows[i - 1].at > _together) &&
        (i == rows.length - 1 || rows[i + 1].at - row.at > _together);
    if (alone && (row.user.isEmpty || row.user == user)) read.add(row.name);
  }
  return (read: read, until: until);
}

/// In milliseconds: no two swipes of a finger are this close.
const _together = 300;
