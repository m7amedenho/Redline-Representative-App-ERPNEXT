import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/utils/swiped_notices.dart';

void main() {
  List<String> read(List<(String, int)> swiped, {int now = 100000}) =>
      readOfSwiped(
        jsonEncode([
          for (final (name, at) in swiped)
            {'name': name, 'user': 'u', 'at': at},
        ]),
        user: 'u',
        now: now,
      ).read;

  test('one by one is read, all together is not', () {
    expect(read([('a', 1000), ('b', 2000), ('c', 3500)]), ['a', 'b', 'c']);
    expect(read([('a', 1000), ('b', 1005), ('c', 1040)]), isEmpty);
    expect(read([('a', 1000), ('b', 5000), ('c', 5020)]), ['a']);
  });

  test('what was just swiped waits, and another user\'s is left', () {
    expect(read([('a', 1000), ('b', 99900)]), ['a']);
    final other = readOfSwiped(
      '[{"name":"a","user":"x","at":1000}]',
      user: 'u',
      now: 100000,
    );
    expect(other.read, isEmpty);
    expect(other.until, lessThan(100000));
  });
}
