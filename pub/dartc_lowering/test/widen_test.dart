import 'dart:typed_data';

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

  test('a sum of words has four parts and one of less has two', () {
    for (final (width, loads, halves) in [
      (AccessWidth.word, 4, 0),
      (AccessWidth.word32, 2, 2),
    ]) {
      final ops = widenLoops(
        _sum(width),
        orders: _all,
      ).blocks.expand((b) => b.definitions).map((d) => d.$2);
      expect(ops.whereType<LoadLanes>(), hasLength(loads));
      expect(ops.whereType<LaneWord>(), hasLength(2));
      expect(ops.whereType<SumHalves>(), hasLength(halves));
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

  _testSingles();

  _testShifts();

  _testCounters();
}

void _testSingles() {
  test('one operation on singles needs no doubles', () {
    for (final (by, isSingle) in [(0.5, true), (0.1, false)]) {
      final ops = widenLoops(
        _scaled(by),
        orders: _all,
      ).blocks.expand((b) => b.definitions).map((d) => d.$2);
      final products = ops.whereType<BinaryLanes>();
      expect(products.map((o) => o.width).toSet(), {
        isSingle ? AccessWidth.word32 : AccessWidth.word,
      });
      expect(ops.any((op) => op is WidenLanes), !isSingle);
      expect(ops.any((op) => op is NarrowLanes), !isSingle);
    }
  });
}

void _testShifts() {
  test('a shift down needs to know the bits above the lanes', () {
    for (final (signed, extended, shift) in [
      (true, false, LaneShift.right),
      (false, false, LaneShift.right),
      (true, true, LaneShift.rightSigned),
      (false, true, null),
    ]) {
      const n = ValueId(20), word = ValueId(21), down = ValueId(12);
      final ops = widenLoops(
        _folding(
          .word32,
          (all, read) => [
            (n, ConstI64(0)),
            (word, extended ? SignExtendI32(read) : CopyI64(read)),
            (down, ShiftRightI64(word, 30, signed: signed)),
            (const ValueId(9), XorI64(all, down)),
          ],
        ),
        orders: _all,
      ).blocks.expand((b) => b.definitions).map((d) => d.$2);
      expect(ops.whereType<ShiftLanes>().map((o) => o.shift).toSet(), {?shift});
    }
  });
  test('lanes turn by a shift each way', () {
    for (final (width, shifts) in [
      (AccessWidth.word32, {LaneShift.right, LaneShift.left}),
      (AccessWidth.half, <LaneShift>{}),
    ]) {
      const turned = ValueId(12);
      final ops = widenLoops(
        _folding(
          width,
          (all, read) => [
            (turned, RotateRightI32(read, 7)),
            (const ValueId(9), XorI64(all, turned)),
          ],
        ),
        orders: _all,
      ).blocks.expand((b) => b.definitions).map((d) => d.$2);
      expect(ops.whereType<ShiftLanes>().map((o) => o.shift).toSet(), shifts);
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

void _testCounters() {
  Iterable<WordOp> widened(LirFunction f) => widenLoops(
    f,
    orders: _all,
  ).blocks.expand((b) => b.definitions).map((d) => d.$2);

  test('every parameter that moves on by a multiple of the least counts', () {
    for (final (step, wide) in [(1, true), (2, false), (-1, false)]) {
      final ops = widened(_copied(step: step));
      expect(ops.any((op) => op is StoreLanes), wide, reason: '$step');
    }
  });

  test('an index with an offset has to begin at zero or above', () {
    final ops = widened(_copied(checked: true));
    expect(ops.whereType<StoreLanes>(), isNotEmpty);
    // The start of the index and its limit are not negative together.
    expect(ops.whereType<OrI64>(), hasLength(1));
    expect(ops.whereType<ShiftRightI64>().map((o) => o.bits), contains(59));
  });

  test('all ways into a loop lead to the wide one', () {
    final wide = widenLoops(_copied(ways: 2), orders: _all);
    expect(
      wide.blocks.expand((b) => b.definitions).map((d) => d.$2),
      contains(isA<StoreLanes>()),
    );
    final [yes, no] = wide.blocks.first.end.edges.toList();
    Edge next(Edge e) => wide.blockTable[e.block]!.end.edges.single;
    expect(next(yes).block, next(no).block);
    // Only the second counter begins with something else on each way.
    expect(next(yes).arguments, hasLength(1));
  });
}

/// `for (i = 0, o = at; i < n; i++, o += step) to[o] = from[i]` with words of 32
/// bits, where the index `o` is below `size` if that is [checked], and [ways]
/// lead into the loop.
LirFunction _copied({int step = 1, bool checked = false, int ways = 1}) {
  const v = ValueId.new, b = BlockId.new;
  const to = ValueId(0), from = ValueId(1), n = ValueId(2), at = ValueId(3);
  const size = ValueId(4), i = ValueId(6), o = ValueId(7);
  return LirFunction(Declaration(library: 'test', name: 'copy'), [
    BasicBlock(
      b(0),
      [to, from, n, at, size],
      [(v(5), ConstI64(0))],
      ways == 1
          ? Jump(Edge(b(3), [v(5), at]))
          : Branch(n, Edge(b(1)), Edge(b(2))),
    ),
    if (ways == 2) ...[
      BasicBlock(b(1), [], [], Jump(Edge(b(3), [v(5), at]))),
      BasicBlock(b(2), [], [], Jump(Edge(b(3), [v(5), size]))),
    ],
    BasicBlock(
      b(3),
      [i, o],
      [(v(8), SignedLessI64(i, n))],
      Branch(v(8), Edge(b(checked ? 4 : 5)), Edge(b(6))),
    ),
    if (checked)
      BasicBlock(b(4), [], [
        (v(9), UnsignedLessI64(o, size)),
      ], Branch(v(9), Edge(b(5)), Edge(b(7)))),
    BasicBlock(b(5), [], [
      (v(10), ConstI64(-4)),
      (v(11), SubProductI64(from, i, v(10))),
      (v(12), LoadWord(v(11), .word32)),
      (v(13), SubProductI64(to, o, v(10))),
      (v(14), StoreWord(v(13), v(12), .word32)),
      (v(15), ConstI64(1)),
      (v(16), AddI64(i, v(15))),
      (v(17), ConstI64(step)),
      (v(18), AddI64(o, v(17))),
    ], Jump(Edge(b(3), [v(16), v(18)]))),
    BasicBlock(b(6), [], [], Return(n)),
    if (checked) BasicBlock(b(7), [], [], Return(at)),
  ]);
}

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
  return LirFunction(Declaration(library: 'test', name: 'fold'), [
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
  ]);
}

/// `for (i = 0; i < n; i++) to[i] = from[i] * by` with numbers of 32 bits.
LirFunction _scaled(double by) {
  const v = ValueId.new;
  final bits = (ByteData(8)..setFloat64(0, by)).getInt64(0);
  return _loop(
    apart: null,
    change: (read) => [
      (v(20), ConvertFloat(read, narrow: false)),
      (v(21), ConstI64(bits)),
      (v(22), BinaryF64(.multiply, v(20), v(21))),
      (v(10), ConvertFloat(v(22), narrow: true)),
    ],
  );
}

/// `for (i = 0; i < n; i++) to[i] = from[i] ^ mask`, or what [change] makes of
/// it, where [apart] tells how many bytes `to` lies beyond `from`.
LirFunction _loop({
  required int? apart,
  List<(ValueId, WordOp)> Function(ValueId read)? change,
}) {
  const v = ValueId.new, b = BlockId.new;
  const to = ValueId(0), from = ValueId(1), mask = ValueId(2), i = ValueId(5);
  return LirFunction(Declaration(library: 'test', name: 'loop'), [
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
      ...change?.call(v(9)) ?? [(v(10), XorI64(v(9), mask))],
      (v(11), SubProductI64(apart == null ? to : from, i, v(7))),
      (v(12), StoreWord(v(11), v(10), .word32, apart ?? 0)),
      (v(13), ConstI64(1)),
      (v(14), AddI64(i, v(13))),
    ], Jump(Edge(b(1), [v(14)]))),
    BasicBlock(b(3), [], [], Return(mask)),
  ]);
}
