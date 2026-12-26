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

  test('a loop of less than eight trips stays as it is', _fewTrips);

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
}

void _fewTrips() {
  for (final (most, wide) in [(7, false), (8, true)]) {
    final ops = widenLoops(
      _sum(.word32, most: most),
      orders: _all,
    ).blocks.expand((b) => b.definitions).map((d) => d.$2);
    expect(ops.any((op) => op is LaneOp), wide, reason: '$most trips');
  }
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

/// `for (i = 0; i < n; i++) if (most < from[i]) most = from[i]`.
LirFunction _greatest(AccessWidth width) => _folding(
  width,
  (most, read) => [
    (const ValueId(12), SignedLessI64(most, read)),
    (const ValueId(9), SelectI64(const ValueId(12), read, most)),
  ],
);

/// `for (i = 0; i < n; i++) sum += from[i]`, with [most] trips if it is given.
LirFunction _sum(AccessWidth width, {int? most}) => _folding(
  width,
  most: most,
  (sum, read) => [(const ValueId(9), AddI64(sum, read))],
);

LirFunction _folding(
  AccessWidth width,
  List<(ValueId, WordOp)> Function(ValueId sum, ValueId read) change, {
  int step = 1,
  int? most,
}) {
  const v = ValueId.new, b = BlockId.new;
  const from = ValueId(0), n = ValueId(1), sum = ValueId(3), i = ValueId(4);
  final limit = most == null ? n : v(18);
  return LirFunction(Declaration(library: 'test', name: 'fold'), [
    BasicBlock(
      b(0),
      [from, n],
      [
        (v(2), ConstI64(0)),
        if (most != null) ...[
          (v(16), ConstI64(most)),
          (v(17), SignedLessI64(n, v(16))),
          (v(18), SelectI64(v(17), n, v(16))),
        ],
      ],
      Jump(Edge(b(1), [v(2), v(2)])),
    ),
    BasicBlock(
      b(1),
      [sum, i],
      [
        (v(13), ConstI64(1 - step)),
        (v(14), AddI64(limit, v(13))),
        (v(5), SignedLessI64(i, step == 1 ? limit : v(14))),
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
