import 'dart:typed_data';

import 'package:image/image.dart';

int _sum(Iterable<int> bytes) =>
    bytes.fold(17, (sum, byte) => (sum * 31 + byte) & 0xffffffff);

void main() {
  final image = Image(width: 640, height: 480);
  for (final pixel in image) {
    pixel
      ..r = pixel.x * 255 ~/ 640
      ..g = pixel.y * 255 ~/ 480
      ..b = (pixel.x ^ pixel.y) & 255;
  }
  drawCircle(image, x: 320, y: 240, radius: 100, color: ColorRgb8(255, 0, 0));
  fillRect(image, x1: 10, y1: 10, x2: 90, y2: 60, color: ColorRgb8(0, 9, 200));
  drawString(image, 'Hello', font: arial24, x: 20, y: 100);
  final changed = gaussianBlur(
    copyResize(image, width: 320, interpolation: Interpolation.cubic),
    radius: 3,
  );
  final writers = <String, Uint8List Function(Image)>{
    'png': encodePng,
    'jpg': encodeJpg,
    'gif': encodeGif,
    'bmp': encodeBmp,
    'tga': encodeTga,
    'tiff': encodeTiff,
  };
  for (final MapEntry(key: name, value: write) in writers.entries) {
    for (final source in [image, changed]) {
      final bytes = write(source);
      final back = decodeImage(bytes);
      // Compilers may compress a picture differently, so only what it decodes
      // to is told.
      print(
        '$name ${back?.width}x${back?.height} '
        '${back == null ? 0 : _sum(back.toUint8List())}',
      );
    }
  }
}
