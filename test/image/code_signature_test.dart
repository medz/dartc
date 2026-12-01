import 'dart:typed_data';

import 'package:dartc_compiler/src/image/code_signature.dart';
import 'package:test/test.dart';

void main() {
  test('each ARM64 image page occupies exactly one signature slot', () {
    const page = 16384;
    final bytes = Uint8List.fromList([
      for (var i = 0; i <= 3 * page; i++) (i ~/ page + i) & 255,
    ]);
    for (var pages = 0; pages <= 3; pages++) {
      for (final offset in [-1, 0, 1]) {
        final end = pages * page + offset;
        if (end < 0) continue;
        final signed = Uint8List.sublistView(bytes, 0, end);
        final signature = codeSignature(
          signed,
          identifier: 'dartc',
          textBytes: end,
          isMain: true,
        );
        final data = ByteData.sublistView(signature);
        final directory = data.getUint32(16);
        final hashes = directory + data.getUint32(directory + 16);
        expect(1 << data.getUint8(directory + 39), page);
        expect(data.getUint32(directory + 28), (end / page).ceil());
        expect(data.getUint32(directory + 32), end);
        final expected = <int>[];
        for (var start = 0; start < end; start += page) {
          final part = Uint8List.sublistView(
            signed,
            start,
            (start + page).clamp(start, end),
          );
          final slot = codeSignature(
            part,
            identifier: 'dartc',
            textBytes: part.length,
            isMain: true,
          );
          expected.addAll(slot.sublist(slot.length - 32));
        }
        expect(
          signature.sublist(hashes),
          expected,
          reason: 'signed $end bytes',
        );
        expect(signature.length, codeSignatureSize(end, 'dartc'));
      }
    }
  });
}
