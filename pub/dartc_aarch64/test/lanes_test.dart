import 'dart:typed_data';

import 'package:dartc_aarch64/dartc_aarch64.dart';
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:test/test.dart';

void main() {
  test('lanes are read, combined and written at an index', () {
    // Each repeats X2, loads from X0 plus X1 and stores there.
    for (final (operation, width, repeat, combine) in [
      (LaneArithmetic.add, AccessWidth.byte, 0x4e010c40, 0x4e208421),
      (LaneArithmetic.add, AccessWidth.half, 0x4e020c40, 0x4e608421),
      (LaneArithmetic.add, AccessWidth.word32, 0x4e040c40, 0x4ea08421),
      (LaneArithmetic.add, AccessWidth.word, 0x4e080c40, 0x4ee08421),
      (LaneArithmetic.subtract, AccessWidth.byte, 0x4e010c40, 0x6e208421),
      (LaneArithmetic.subtract, AccessWidth.half, 0x4e020c40, 0x6e608421),
      (LaneArithmetic.subtract, AccessWidth.word32, 0x4e040c40, 0x6ea08421),
      (LaneArithmetic.subtract, AccessWidth.word, 0x4e080c40, 0x6ee08421),
      (LaneArithmetic.and, AccessWidth.byte, 0x4e010c40, 0x4e201c21),
      (LaneArithmetic.or, AccessWidth.half, 0x4e020c40, 0x4ea01c21),
      (LaneArithmetic.xor, AccessWidth.word32, 0x4e040c40, 0x6e201c21),
      (LaneArithmetic.addDouble, AccessWidth.word, 0x4e080c40, 0x4e60d421),
      (LaneArithmetic.subtractDouble, AccessWidth.word, 0x4e080c40, 0x4ee0d421),
      (LaneArithmetic.multiplyDouble, AccessWidth.word, 0x4e080c40, 0x6e60dc21),
      (LaneArithmetic.divideDouble, AccessWidth.word, 0x4e080c40, 0x6e60fc21),
    ]) {
      const v = ValueId.new, base = ValueId(0), by = ValueId(1);
      final block = BasicBlock<WordOp>(
        const BlockId(0),
        [base, by, v(2)],
        [
          (v(3), RepeatLane(v(2), width)),
          (v(4), AddI64(base, by)),
          (v(5), LoadLanes(v(4))),
          (v(6), BinaryLanes(operation, width, v(5), v(3))),
          (v(7), AddI64(base, by)),
          (v(8), StoreLanes(v(7), v(6))),
          (v(9), StoreLanes(base, v(3))),
        ],
        Return(by),
      );
      final f = LirFunction((library: 'test', name: 'lanes'), [block]);
      final code = compileFunction(f, 'lanes', (d) => d.name).code;
      final words = ByteData.sublistView(code);
      expect(
        [for (var i = 0; i < 16; i += 4) words.getUint32(i, .little)],
        [repeat, 0x3ce16801, combine, 0x3ca16801],
      );
    }
  });

  test('the sum of all lanes goes into a word', () {
    // UADDLV from V0 into D31.
    for (final (width, add) in [
      (AccessWidth.byte, 0x6e30381f),
      (AccessWidth.half, 0x6e70381f),
      (AccessWidth.word32, 0x6eb0381f),
    ]) {
      const v = ValueId.new;
      final block = BasicBlock<WordOp>(
        const BlockId(0),
        [v(0)],
        [(v(1), LoadLanes(v(0))), (v(2), SumLanes(v(1), width))],
        Return(v(2)),
      );
      final f = LirFunction((library: 'test', name: 'sum'), [block]);
      final code = compileFunction(f, 'sum', (d) => d.name).code;
      final words = ByteData.sublistView(code);
      expect(
        [for (var i = 0; i < 12; i += 4) words.getUint32(i, .little)],
        [0x3dc00000, add, 0x9e6603e0],
      );
    }
  });
}
