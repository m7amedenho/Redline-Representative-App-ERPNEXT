import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:red_erp/utils/attachment_draft.dart';
import 'package:red_erp/utils/photo_shrink.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('shrink');
    AttachmentDraft.debugFolder = Directory('${folder.path}/kept');
  });
  tearDown(() => folder.deleteSync(recursive: true));

  test('a large sideways photograph is light and upright', () async {
    // As a phone held upright saves it: lying down, with a note to turn it.
    // Red is the left side as saved, so it must end up on top.
    final random = Random(1);
    final photo = img.Image(width: 4000, height: 3000);
    for (final pixel in photo) {
      final noise = random.nextInt(60);
      pixel.setRgb(pixel.x < 2000 ? 255 - noise : noise, noise, 90 + noise);
    }
    photo.exif.imageIfd.orientation = 6;
    final source = File('${folder.path}/big.jpg')
      ..writeAsBytesSync(img.encodeJpg(photo, quality: 97));
    expect(source.lengthSync(), greaterThan(8 * 1024 * 1024));

    final kept = await AttachmentDraft.keep(source.path);
    expect(File(kept).lengthSync(), lessThan(1024 * 1024));
    final light = img.decodeJpg(File(kept).readAsBytesSync())!;
    expect([light.width, light.height], [1500, 2000]);
    expect(light.exif.imageIfd.orientation ?? 1, 1);
    expect(light.getPixel(750, 200).r, greaterThan(150));
    expect(light.getPixel(750, 1800).r, lessThan(100));
    expect(source.existsSync(), isTrue);
  });

  test('a small picture is not enlarged; transparency becomes white', () async {
    final source = File('${folder.path}/s.png')
      ..writeAsBytesSync(
        img.encodePng(img.Image(width: 300, height: 200, numChannels: 4)),
      );
    final light = img.decodeJpg((await PhotoShrink.jpeg(source.path))!)!;
    expect([light.width, light.height], [300, 200]);
    expect(light.getPixel(10, 10).r, greaterThan(250));
  });

  test('what cannot be shrunk and documents are kept as they are', () async {
    for (final (name, label) in [('x.heic', null), ('عقد.pdf', 'عقد.pdf')]) {
      final source = File('${folder.path}/$name')..writeAsStringSync('raw');
      final kept = await AttachmentDraft.keep(source.path, name: label);
      expect(File(kept).readAsStringSync(), 'raw');
      expect(kept, endsWith(label ?? '.heic'));
    }
  });

  test('saving at once waits for the picture being made ready', () async {
    final source = File('${folder.path}/s.jpg')
      ..writeAsBytesSync(img.encodeJpg(img.Image(width: 50, height: 50)));
    final draft = AttachmentDraft();
    final choosing = draft.during(() => draft.add(source.path));
    expect(draft.isBusy, isTrue);
    expect(await draft.handOver((paths) async => paths.length), 1);
    await choosing;
    draft.dispose();
  });
}
