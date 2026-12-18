import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('every bundled app icon parses as SVG', () async {
    final files = Directory('assets/Icons/app')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.svg'))
        .toList();
    expect(files, isNotEmpty);
    for (final file in files) {
      final name = file.uri.pathSegments.last;
      final data = await rootBundle.loadString('assets/Icons/app/$name');
      final info = await vg.loadPicture(SvgStringLoader(data), null);
      expect(info.size.width, greaterThan(0), reason: name);
      info.picture.dispose();
    }
  });
}
