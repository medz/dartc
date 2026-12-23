import 'package:dartc_x86_64/dartc_x86_64.dart';
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:test/test.dart';

void main() {
  test('lanes are read, combined and written at an index', () {
    // Each repeats RDX, loads from RDI plus RSI and stores there.
    for (final (operation, width, opcode) in [
      (LaneArithmetic.add, AccessWidth.byte, 0xfc),
      (LaneArithmetic.add, AccessWidth.half, 0xfd),
      (LaneArithmetic.add, AccessWidth.word32, 0xfe),
      (LaneArithmetic.add, AccessWidth.word, 0xd4),
      (LaneArithmetic.subtract, AccessWidth.byte, 0xf8),
      (LaneArithmetic.subtract, AccessWidth.half, 0xf9),
      (LaneArithmetic.subtract, AccessWidth.word32, 0xfa),
      (LaneArithmetic.subtract, AccessWidth.word, 0xfb),
      (LaneArithmetic.and, AccessWidth.byte, 0xdb),
      (LaneArithmetic.or, AccessWidth.half, 0xeb),
      (LaneArithmetic.xor, AccessWidth.word32, 0xef),
      (LaneArithmetic.addDouble, AccessWidth.word, 0x58),
      (LaneArithmetic.subtractDouble, AccessWidth.word, 0x5c),
      (LaneArithmetic.multiplyDouble, AccessWidth.word, 0x59),
      (LaneArithmetic.divideDouble, AccessWidth.word, 0x5e),
      (LaneArithmetic.equal, AccessWidth.byte, 0x74),
      (LaneArithmetic.equal, AccessWidth.half, 0x75),
      (LaneArithmetic.equal, AccessWidth.word32, 0x76),
      (LaneArithmetic.greater, AccessWidth.byte, 0x64),
      (LaneArithmetic.greater, AccessWidth.half, 0x65),
      (LaneArithmetic.greater, AccessWidth.word32, 0x66),
    ]) {
      final f = WordBuilder((library: 'test', name: 'lanes'));
      final b = f.block(3);
      final [base, by, word] = b.parameters;
      final all = b.add(RepeatLane(word, width));
      final lanes = b.add(LoadLanes(b.add(AddI64(base, by))));
      final made = b.add(BinaryLanes(operation, width, lanes, all));
      b
        ..add(StoreLanes(b.add(AddI64(base, by)), made))
        ..add(StoreLanes(base, all))
        ..end = Return(b.number(0));
      final code = compileFunction(f.finish(), 'lanes', (d) => d.name).code;
      final repeat = switch (width) {
        .byte => [0x66, 0x0f, 0x60, 0xc0, 0x66, 0x0f, 0x61, 0xc0, ..._lowest],
        .half => [0x66, 0x0f, 0x61, 0xc0, ..._lowest],
        .word32 => _lowest,
        .word => [0x66, 0x0f, 0x6c, 0xc0],
      };
      final expected = [
        ...[0x66, 0x48, 0x0f, 0x6e, 0xc2, ...repeat],
        ...[0x0f, 0x10, 0x0c, 0x37],
        ...[0x66, 0x0f, opcode, 0xc8],
        ...[0x0f, 0x11, 0x0c, 0x37],
      ];
      expect(code.take(expected.length), expected);
    }
  });

  test('the sum of all lanes goes into a word', () {
    for (final (width, neighbours) in [
      (AccessWidth.byte, _bytes),
      (AccessWidth.half, _halves),
      (AccessWidth.word32, _units),
    ]) {
      final f = WordBuilder((library: 'test', name: 'sum'));
      final b = f.block(1);
      final lanes = b.add(LoadLanes(b.parameters.single));
      b.end = Return(b.add(SumLanes(lanes, width)));
      final code = compileFunction(f.finish(), 'sum', (d) => d.name).code;
      final expected = [
        ...[0x0f, 0x10, 0x07, 0x66, 0x44, 0x0f, 0x28, 0xf8],
        ...neighbours,
        ...[0x66, 0x45, 0x0f, 0x70, 0xf7, 0xee],
        ...[0x66, 0x45, 0x0f, 0xd4, 0xfe],
        ...[0x66, 0x4c, 0x0f, 0x7e, 0xf8],
      ];
      expect(code.take(expected.length), expected);
    }
  });
}

/// PSHUFD, which repeats the lowest four bytes.
const _lowest = [0x66, 0x0f, 0x70, 0xc0, 0x00];

/// Each sum begins in XMM15. A shift tells which part of a pair goes to the
/// other one.
const _units = [
  ...[0x66, 0x45, 0x0f, 0x28, 0xf7],
  ...[0x66, 0x41, 0x0f, 0x73, 0xd6, 32],
  ...[0x66, 0x41, 0x0f, 0x73, 0xf7, 32],
  ...[0x66, 0x41, 0x0f, 0x73, 0xd7, 32],
  ...[0x66, 0x45, 0x0f, 0xd4, 0xfe],
];
const _halves = [
  ...[0x66, 0x45, 0x0f, 0x28, 0xf7],
  ...[0x66, 0x41, 0x0f, 0x72, 0xd6, 16],
  ...[0x66, 0x41, 0x0f, 0x72, 0xf7, 16],
  ...[0x66, 0x41, 0x0f, 0x72, 0xd7, 16],
  ...[0x66, 0x45, 0x0f, 0xfe, 0xfe],
  ..._units,
];

/// PXOR and PSADBW.
const _bytes = [0x66, 0x45, 0x0f, 0xef, 0xf6, 0x66, 0x45, 0x0f, 0xf6, 0xfe];
