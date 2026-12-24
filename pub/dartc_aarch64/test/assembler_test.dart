import 'dart:typed_data';

import 'package:dartc_aarch64/assembler.dart';
import 'package:dartc_isa/dartc_isa.dart';
import 'package:test/test.dart';

void main() {
  test('every canonical logical immediate round-trips', () {
    var count = 0;
    for (var size = 2; size <= 64; size *= 2) {
      for (var length = 1; length < size; length++) {
        var mask = 0;
        for (var i = 0; i < 64; i += size) {
          mask |= ((1 << length) - 1) << i;
        }
        for (var r = 0; r < size; r++) {
          final bits =
              _wordOf((a) => a.andImmediate(0, 0, mask)) >> 10 & 0x1fff;
          expect(bits >> 12, size == 64 ? 1 : 0);
          expect(bits >> 6 & 63, r);
          expect(bits & 63, (64 - 2 * size) % 64 + length - 1);
          mask = mask >>> 1 | mask << 63;
          count++;
        }
      }
    }
    expect(count, 5334);
    for (final invalid in [0, -1, 5, 0x1111111111111113, 0x8080808080808081]) {
      expect(
        () => _wordOf((a) => a.andImmediate(0, 0, invalid)),
        throwsA(isA<TypeError>()),
      );
    }
  });

  test('accesses scale their offsets to the width', () {
    final a = Arm64Assembler()
      ..loadWidth(.byte, 4, 5, 4095)
      ..loadWidthAt(.half, 5, 6, 7)
      ..storeWidth(.word32, 11, 31, 4)
      ..store(11, 31, 32760)
      ..loadPair(12, 13, 31, -512)
      ..vectorPair(2, 3, 1, 32, load: true)
      ..vectorPair(4, 5, 3, 0, load: false)
      ..repeatByte(0, 1)
      ..storeWidthAt(.byte, 1, 0, 2)
      ..storeWidthAt(.word32, 1, 0, 2)
      ..addSigned(7, 4, 0x123456);
    final bytes = ByteData.sublistView(a.finish().text.bytes);
    expect(
      [
        for (var i = 0; i < bytes.lengthInBytes; i += 4)
          bytes.getUint32(i, .little),
      ],
      [
        0x397ffca4,
        0x786768c5,
        0xb90007eb,
        0xf93fffeb,
        0xa96037ec,
        0xad410c22,
        0xad001464,
        0x4e010c20,
        0x38226801,
        0xb8226801,
        0x91448c87,
        0x911158e7,
      ],
    );
    expect(() => a.load(0, 1, 32768), throwsRangeError);
    expect(() => a.load(0, 1, 7), throwsRangeError);
  });

  test(
    'a conditional branch cannot wrap past its positive limit',
    _branchLimit,
  );
}

void _branchLimit() {
  final a = Arm64Assembler(), end = CodeLabel();
  a.jumpIf(.eq, end);
  while (a.offset < 1 << 20) {
    a.ret();
  }
  a.bind(end);
  expect(a.finish, throwsRangeError);
}

int _wordOf(void Function(Arm64Assembler a) emit) {
  final a = Arm64Assembler();
  emit(a);
  return ByteData.sublistView(a.finish().text.bytes).getUint32(0, .little);
}
