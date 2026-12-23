import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

const _all = (words: true, unsigned: true);

void main() {
  test('a wide loop tests the distance of two addresses it cannot know', () {
    final wide = widenLoops(_loop(apart: null), orders: _all);
    final ops = wide.blocks.expand((b) => b.definitions).map((d) => d.$2);
    // So little work takes two vectors for each step of the counter.
    expect(ops.whereType<LoadLanes>(), hasLength(2));
    expect(ops.whereType<StoreLanes>(), hasLength(2));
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
      final ops = widenLoops(
        _loop(apart: apart),
        orders: _all,
      ).blocks.expand((b) => b.definitions).map((d) => d.$2);
      expect(ops.any((op) => op is LaneOp), wide, reason: '$apart bytes');
    }
  });

  test('a loop that picks needs a processor that orders its numbers', () {
    for (final (width, orders, wide) in [
      (AccessWidth.word, _all, true),
      (AccessWidth.word, (words: false, unsigned: true), false),
      (AccessWidth.word32, _all, true),
      (AccessWidth.word32, (words: false, unsigned: false), true),
    ]) {
      final ops = widenLoops(
        _greatest(width),
        orders: orders,
      ).blocks.expand((b) => b.definitions).map((d) => d.$2);
      expect(ops.any((op) => op is SelectLanes), wide, reason: '$width');
      expect(
        ops.whereType<BinaryLanes>().any(
          (o) => o.operation == .greaterUnsigned,
        ),
        wide && width == .word32 && orders.unsigned,
      );
    }
  });

  test('a sum of words has four parts and one of less stays a word', () {
    for (final (width, loads, words) in [
      (AccessWidth.word, 4, 2),
      (AccessWidth.word32, 1, 0),
    ]) {
      final ops = widenLoops(
        _sum(width),
        orders: _all,
      ).blocks.expand((b) => b.definitions).map((d) => d.$2);
      expect(ops.whereType<LoadLanes>(), hasLength(loads));
      expect(ops.whereType<LaneWord>(), hasLength(words));
      expect(ops.whereType<SumLanes>(), hasLength(words == 0 ? 1 : 0));
    }
  });

  test('a counter of bytes moves on by one number or a part of it', () {
    for (final (step, wide) in [(4, true), (2, true), (3, false), (8, false)]) {
      final ops = widenLoops(
        _swapped(step),
        orders: _all,
      ).blocks.expand((b) => b.definitions).map((d) => d.$2);
      expect(ops.any((op) => op is SwapLanes), wide, reason: '$step');
    }
  });
}

/// `for (i = 0; i <= n - step; i += step) sum += swapped(from[i])`, where an
/// element lies four bytes after the last one.
LirFunction _swapped(int step) => _folding(
  .word32,
  step: step,
  (sum, read) => [
    (const ValueId(12), SwapBytesI64(read, .word32)),
    (const ValueId(9), AddI64(sum, const ValueId(12))),
  ],
);

/// `for (i = 0; i < n; i++) if (most < from[i]) most = from[i]`.
LirFunction _greatest(AccessWidth width) => _folding(
  width,
  (most, read) => [
    (const ValueId(12), SignedLessI64(most, read)),
    (const ValueId(9), SelectI64(const ValueId(12), read, most)),
  ],
);

/// `for (i = 0; i < n; i++) sum += from[i]`.
LirFunction _sum(AccessWidth width) =>
    _folding(width, (sum, read) => [(const ValueId(9), AddI64(sum, read))]);

LirFunction _folding(
  AccessWidth width,
  List<(ValueId, WordOp)> Function(ValueId sum, ValueId read) change, {
  int step = 1,
}) {
  const v = ValueId.new, b = BlockId.new;
  const from = ValueId(0), n = ValueId(1), sum = ValueId(3), i = ValueId(4);
  return LirFunction(
    (library: 'test', name: 'fold'),
    [
      BasicBlock(
        b(0),
        [from, n],
        [(v(2), ConstI64(0))],
        Jump(Edge(b(1), [v(2), v(2)])),
      ),
      BasicBlock(
        b(1),
        [sum, i],
        [
          (v(13), ConstI64(1 - step)),
          (v(14), AddI64(n, v(13))),
          (v(5), SignedLessI64(i, v(14))),
        ],
        Branch(v(5), Edge(b(2)), Edge(b(3))),
      ),
      BasicBlock(b(2), [], [
        (v(6), ConstI64(-width.bytes ~/ step)),
        (v(7), SubProductI64(from, i, v(6))),
        (v(8), LoadWord(v(7), width)),
        ...change(sum, v(8)),
        (v(10), ConstI64(step)),
        (v(11), AddI64(i, v(10))),
      ], Jump(Edge(b(1), [v(9), v(11)]))),
      BasicBlock(b(3), [], [], Return(sum)),
    ],
  );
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
