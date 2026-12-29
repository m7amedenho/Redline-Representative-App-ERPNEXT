import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;

/// A picture made light enough for a weak connection while the figures on a
/// paper invoice stay readable.
abstract final class PhotoShrink {
  static const side = 2000, quality = 80;

  /// The picture as JPEG, turned the way it was taken and never enlarged, or
  /// null when it cannot be read. The engine decodes it (HEIC too, where the
  /// phone can) at the final size, so a large photograph is never unpacked
  /// whole; the encoding runs in an isolate of its own.
  static Future<Uint8List?> jpeg(String path) async {
    try {
      final codec = await ui.instantiateImageCodecWithSize(
        await ui.ImmutableBuffer.fromFilePath(path),
        getTargetSize: (width, height) {
          final scale = min(1.0, side / max(width, height));
          return ui.TargetImageSize(
            width: max(1, (width * scale).round()),
            height: max(1, (height * scale).round()),
          );
        },
      );
      final image = (await codec.getNextFrame()).image;
      codec.dispose();
      final width = image.width, height = image.height;
      final pixels = await image.toByteData();
      image.dispose();
      if (pixels == null) return null;
      return await _encodeApart(pixels.buffer.asUint8List(), width, height);
    } catch (_) {
      return null;
    }
  }

  static Future<Uint8List> _encodeApart(Uint8List rgba, int width, int height) {
    final sent = TransferableTypedData.fromList([rgba]);
    return Isolate.run(() {
      final pixels = sent.materialize().asUint8List();
      // The colours arrive multiplied by their opacity: put them on white.
      for (var i = 0; i < pixels.length; i += 4) {
        final white = 255 - pixels[i + 3];
        if (white == 0) continue;
        for (var c = i; c < i + 3; c++) {
          pixels[c] = min(255, pixels[c] + white);
        }
      }
      return img.encodeJpg(
        img.Image.fromBytes(
          width: width,
          height: height,
          bytes: pixels.buffer,
          numChannels: 4,
        ),
        quality: quality,
      );
    });
  }
}
