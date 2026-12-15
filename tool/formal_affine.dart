part of 'formal.dart';

/// Inspect the rewritten edge along with its preheader, test and old
/// back edge. Other blocks must survive unchanged. Lean resolves both
/// expressions by following actual operands and argument positions.
void _checkAffine(
  StringBuffer out,
  MirFunction f,
  BasicBlock<MirOp> step,
  int width, {
  bool source = false,
}) {
  final header = (step.end as Jump).edge.block;
  final test = f.blocks.singleWhere((b) => b.id == header);
  final entry = f.blocks.singleWhere(
    (b) => b != step && b.end.edges.any((e) => e.block == header),
  );
  final rewritten = foldIntegerLoops(f);
  if (rewritten.blocks.length != f.blocks.length - 1) {
    throw StateError('No single loop removed from ${f.declaration}');
  }
  verifyMir(rewritten, .functionOptimization, const {});
  _Pruned(rewritten).check(out, faults: source);
  for (final block in f.blocks) {
    if (block != entry &&
        block != test &&
        block != step &&
        !rewritten.blocks.contains(block)) {
      throw StateError('Unexpected update of block ${block.id.index}');
    }
  }
  final first = rewritten.blocks.singleWhere((b) => b.id == entry.id);
  final last = rewritten.blocks.singleWhere((b) => b.id == header);
  String encode(List<BasicBlock<MirOp>> blocks) =>
      _leanBlocks(f.withBlocks(blocks), (op) => _parallelOp(op, f.declaration));
  final original = encode([entry, test, step]);
  void expect(BasicBlock<MirOp> b, bool valid) => out.writeln(
    'example : affine.check $width $original ${encode([b, last])} = $valid := by decide +kernel',
  );
  expect(first, true);
  if (source) {
    for (var j = entry.definitions.length; j < first.definitions.length; j++) {
      final (v, op) = first.definitions[j];
      if (op is! IntLiteral) continue;
      expect(
        BasicBlock(
          first.id,
          first.parameters,
          first.definitions.toList()..[j] = (v, IntLiteral(op.value ^ 1)),
          first.end,
        ),
        false,
      );
    }
  }
}

void _affineCases(StringBuffer out) {
  final random = Random(364);
  for (var n = 0; n < 48; n++) {
    final w = [0, 1, 7, 15, 31, 53, 63, 64][(n + n ~/ 8) % 8];
    final lo = random.nextInt(1000) - 500;
    final hi = lo + [1, 2, 3, 63, 64, 257, 65537, 1 << 40][n % 8];
    final f = _recurrence(
      w,
      lo,
      hi,
      random.nextInt(63) - 31,
      n.isOdd,
      hoist: n % 3 == 0,
    );
    _checkAffine(out, f, f.blocks[2], w);
  }
  for (final reason in [
    'call',
    'product',
    'stride',
    'mask',
    'test',
    'overflow',
  ]) {
    final f = _recurrence(
      7,
      -2,
      reason == 'overflow' ? (1 << 63) - 1 : 1,
      3,
      false,
      fault: reason,
    );
    if (!identical(foldIntegerLoops(f), f)) {
      throw StateError('Unsound recurrence rewrite with $reason');
    }
  }
}

MirFunction _recurrence(
  int width,
  int start,
  int stop,
  int factor,
  bool reverse, {
  bool hoist = false,
  String? fault,
}) {
  const v = ValueId.new, b = BlockId.new;
  List<ValueId> args(int i, int x) => reverse ? [v(x), v(i)] : [v(i), v(x)];
  final mask = (1 << width) - 1;
  final f = MirFunction(_self, [
    BasicBlock(
      b(0),
      [v(0)],
      [
        (v(1), IntLiteral(start)),
        if (hoist) ...[(v(4), IntLiteral(stop)), (v(6), IntLiteral(factor))],
      ],
      Jump(Edge(b(1), args(1, 0))),
    ),
    BasicBlock(b(1), args(2, 3), [
      if (!hoist) (v(4), IntLiteral(stop)),
      (v(5), IntLess(v(2), v(4))),
      if (fault == 'test') (v(17), StaticCall(_outside, [v(2)])),
    ], Branch(v(5), Edge(b(2)), Edge(b(3)))),
    BasicBlock(b(2), [], [
      if (!hoist) (v(6), IntLiteral(factor)),
      (v(7), IntMultiply(v(3), v(fault == 'product' ? 3 : 6))),
      (v(8), IntLiteral(fault == 'mask' ? mask - 1 : mask)),
      (v(9), IntAnd(v(7), v(8))),
      (v(10), IntSubtract(v(9), v(2))),
      (v(11), IntLiteral(83)),
      (v(12), IntAdd(v(10), v(11))),
      if (width < 64) ...[
        (v(13), IntLiteral(mask)),
        (v(14), IntAnd(v(12), v(13))),
      ],
      (v(15), IntLiteral(fault == 'stride' ? 2 : 1)),
      (v(16), IntAdd(v(2), v(15))),
      if (fault == 'call') (v(17), StaticCall(_outside, [v(3)])),
    ], Jump(Edge(b(1), args(16, width < 64 ? 14 : 12)))),
    BasicBlock(b(3), [], [(v(18), IntAdd(v(2), v(3)))], Return(v(18))),
  ]);
  verifyMir(f, .frontend, {_outside: 1}, structured: true);
  return f;
}
