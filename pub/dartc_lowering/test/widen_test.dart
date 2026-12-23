import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

void main() {
  test('a wide loop tests the distance of two addresses it cannot know', () {
    final wide = widenLoops(_loop(apart: null));
    final ops = wide.blocks.expand((b) => b.definitions).map((d) => d.$2);
    expect(ops.whereType<LoadLanes>(), hasLength(1));
    expect(ops.whereType<StoreLanes>(), hasLength(1));
    expect(ops.whereType<UnsignedLessI64>(), hasLength(1));
    // The loop that was there takes what is left.
    expect(ops.whereType<StoreWord>(), hasLength(1));
  });

  test('a loop whose store a later trip reads stays as it is', () {
    for (final (apart, wide) in [
      (4, false),
      (12, false),
      (16, true),
      (-4, true),
    ]) {
      final ops = widenLoops(_loop(apart: apart)).blocks
          .expand((b) => b.definitions)
          .map((d) => d.$2);
      expect(ops.any((op) => op is LaneOp), wide, reason: '$apart bytes');
    }
  });
}

/// `for (i = 0; i < n; i++) to[i] = from[i] ^ mask`, where [apart] tells how
/// many bytes `to` lies beyond `from`.
LirFunction _loop({required int? apart}) {
  const v = ValueId.new, b = BlockId.new;
  const to = ValueId(0), from = ValueId(1), mask = ValueId(2), i = ValueId(5);
  return LirFunction(
    (library: 'test', name: 'loop'),
    [
      BasicBlock(
        b(0),
        [to, from, mask, v(3)],
        [(v(4), ConstI64(0))],
        Jump(Edge(b(1), [v(4)])),
      ),
      BasicBlock(
        b(1),
        [i],
        [(v(6), SignedLessI64(i, v(3)))],
        Branch(v(6), Edge(b(2)), Edge(b(3))),
      ),
      BasicBlock(b(2), [], [
        (v(7), ConstI64(-4)),
        (v(8), SubProductI64(from, i, v(7))),
        (v(9), LoadWord(v(8), .word32)),
        (v(10), XorI64(v(9), mask)),
        (v(11), SubProductI64(apart == null ? to : from, i, v(7))),
        (v(12), StoreWord(v(11), v(10), .word32, apart ?? 0)),
        (v(13), ConstI64(1)),
        (v(14), AddI64(i, v(13))),
      ], Jump(Edge(b(1), [v(14)]))),
      BasicBlock(b(3), [], [], Return(mask)),
    ],
  );
}
