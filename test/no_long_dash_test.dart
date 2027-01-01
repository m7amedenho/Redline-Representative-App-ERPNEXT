import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The long dash is not wanted anywhere the user reads: « - » or « | » is.
void main() {
  test('no text of the app holds a long dash', () {
    final found = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final lines = file.readAsLinesSync();
      for (final (i, line) in lines.indexed) {
        final code = line.trimLeft().startsWith('//')
            ? ''
            : line.split(' // ').first;
        // Code that looks for the dash to take it out is fine.
        if (code.contains('—') && !code.contains(RegExp('RegExp|replaceAll'))) {
          found.add('${file.path}:${i + 1}');
        }
      }
    }
    expect(found, isEmpty);
  });
}
