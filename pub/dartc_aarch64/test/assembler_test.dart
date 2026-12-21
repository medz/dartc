import 'dart:typed_data';

import 'package:dartc_aarch64/assembler.dart';
import 'package:dartc_isa/dartc_isa.dart';
import 'package:test/test.dart';

void main() {
  test('a label or narrow store ends the initialized prefix', _reservation);

  test('a single leaf moves a branch, a retained call and its root map', () {
    final leaf = (Arm64Assembler()..constant(0, 0x12345678)).finish().text;
    final calls = NativeCalls({'outer'}, (_) => leaf.bytes);
    final a = Arm64Assembler(calls), end = CodeLabel();
    final frame = a.managedFrame({}, (i) => i);
    a
      ..jumpIf(.eq, end)
      ..call('only');
    frame.safepoint(a.offset);
    a
      ..bind(end)
      ..call('shared');
    frame.safepoint(a.offset);
    a.call('shared');
    final image = a.finish({'outer': 0, 'done': a.offset});
    final text = image.text;
    expect(text.inlined[('outer', 'only')]!.pc, 4);
    expect(text.bytes.skip(4).take(8), leaf.bytes);
    expect(ByteData.sublistView(text.bytes).getUint32(0, .little), 0x54000060);
    expect(text.relocations.map((r) => r.offset), [12, 16]);
    expect(text.safepoints.single.offset, 16);
    expect(text.symbols['done'], 20);
    expect(image.finalOffset!(end.offset), 12);
  });

  test('another entry or an aliased result keeps SDIV', () {
    final a = Arm64Assembler()
      ..constant(14, 3)
      ..bind(CodeLabel())
      ..sdiv(7, 19, 14)
      ..constant(14, 3)
      ..sdiv(19, 19, 14);
    final code = ByteData.sublistView(a.finish().text.bytes);
    expect(code.getUint32(4, .little), 0x9ace0e67);
    expect(code.getUint32(12, .little), 0x9ace0e73);
  });

  test('a shift stays visible at a label or when its result survives', () {
    final a = Arm64Assembler()
      ..constant(14, 40)
      ..asrImmediate(1, 0, 63)
      ..bind(CodeLabel())
      ..and(1, 1, 14)
      ..constant(14, 40)
      ..asrImmediate(1, 0, 63)
      ..and(0, 1, 14);
    final code = ByteData.sublistView(a.finish().text.bytes);
    expect(code.getUint32(4, .little), 0x937ffc01);
    expect(code.getUint32(16, .little), 0x937ffc01);
    expect(code.getUint32(20, .little), 0x8a0e0020);
  });

  _encodingTests();
}

void _encodingTests() {
  test('every canonical logical immediate round-trips', () {
    var count = 0;
    for (var size = 2; size <= 64; size *= 2) {
      for (var length = 1; length < size; length++) {
        var mask = 0;
        for (var i = 0; i < 64; i += size) {
          mask |= ((1 << length) - 1) << i;
        }
        for (var r = 0; r < size; r++) {
          final bits = Arm64Assembler.maskOf(mask)!;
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
      expect(Arm64Assembler.maskOf(invalid), isNull);
    }
  });

  test('signed, scaled and floating accesses use the selected registers', () {
    final a = Arm64Assembler()
      ..loadWidth(.i8, 4, 5, 4095)
      ..loadWidthAt(.u16, 5, 6, 7, isScaled: true)
      ..loadWidth(.f32, 8, 9, 12)
      ..store(11, 31, 32760, float: true)
      ..storeWidth(.f32, 11, 31, 4, scratch: 22)
      ..pair(12, 13, 31, -512, load: true, float: true)
      ..stepPair(4, 5, 1, load: true, backward: true)
      ..stepPair(4, 5, 3, load: false, backward: false)
      ..stepByte(4, 1, load: true, backward: false)
      ..stepByte(4, 3, load: false, backward: true)
      ..neon(.dup16b, 0, 1)
      ..storeVector(0, 0)
      ..storeVector(0, 0, index: 2)
      ..subsImmediate(2, 2, 16)
      ..storeByteAt(1, 0, 2)
      ..addSigned(7, 4, 0x123456);
    final bytes = ByteData.sublistView(a.finish().text.bytes);
    expect(
      [
        for (var i = 0; i < bytes.lengthInBytes; i += 4)
          bytes.getUint32(i, .little),
      ],
      [
        0x39bffca4,
        0x786778c5,
        0xbd400d28,
        0x1e22c108,
        0xfd3fffeb,
        0x1e624176,
        0xbd0007f6,
        0x6d6037ec,
        0xa9ff1424,
        0xa8811464,
        0x38401424,
        0x381ffc64,
        0x4e010c20,
        0x3d800000,
        0x3ca26800,
        0xf1004042,
        0x38226801,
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

void _reservation() {
  final ends = <int>[];
  Null guard(int bytes, int end) {
    expect(bytes, 24);
    ends.add(end);
    return null;
  }

  final reserve = (symbol: 'reserve', payload: 8, guard: guard);
  final a = Arm64Assembler(
    NativeCalls({'outer'}, (_) => null, reservation: reserve),
  );
  for (final width in [Access.i64, Access.i32]) {
    a
      ..constant(1, 24)
      ..call('reserve')
      ..storeWidth(width, 2, 0, 8, scratch: 3)
      ..store(4, 0, 16);
  }
  a
    ..constant(1, 24)
    ..call('reserve')
    ..store(2, 0, 8)
    ..bind(CodeLabel())
    ..store(4, 0, 16)
    ..finish({'outer': 0});
  expect(ends, [24, 8, 16]);
}
