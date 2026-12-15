part of '../dartc_optimize.dart';

/// Form a strided fill only for a local binary list. Keep the entry
/// test and exit values. The private induction variable can die here.
MirFunction fillBitRuns(MirFunction f) {
  late final blocks = {for (final b in f.blocks) b.id: b};
  late final incoming = _predecessors(f);
  final changed = <BlockId, List<BasicBlock<MirOp>>>{};
  late var next = f.valueLimit;
  late var label = blocks.keys.fold(0, (n, k) => n > k.index ? n : k.index + 1);
  for (final range in IndexRanges.analyze(f)) {
    for (final h in f.blocks) {
      final test = h.end;
      if (h.parameters.length != 1 ||
          h.definitions.length != 1 ||
          test is! Branch ||
          changed.containsKey(h.id)) {
        continue;
      }
      final (id, cmp) = h.definitions.single;
      final i = h.parameters.single;
      if (cmp is! IntLess ||
          cmp.left != range.last ||
          cmp.right != i ||
          id != test.condition ||
          !range.holds(h.id, i, .nonnegative)) {
        continue;
      }
      final site = _oneByte(range, h, test, blocks, incoming);
      if (site == null) continue;
      final (:step, :data, :value, :literal) = site;
      if (!_binaryBytes(f, data, range._ops)) continue;
      final fill = BlockId(label++);
      changed[h.id] = [
        BasicBlock(
          h.id,
          [i],
          h.definitions,
          Branch(id, test.yes, Edge(fill)),
          cold: h.cold,
        ),
        BasicBlock(fill, [], [
          if (literal != null) (step, literal),
          (ValueId(next++), FillBits(data, i, cmp.left, step, value)),
        ], Jump(test.yes)),
      ];
    }
  }
  if (changed.isEmpty) return f;
  return f.withBlocks(
    _reachable([
      for (final b in f.blocks)
        if (changed[b.id] case final path?) ...path else b,
    ]),
  );
}

({ValueId step, ValueId data, int value, IntLiteral? literal})? _oneByte(
  IndexRanges range,
  BasicBlock<MirOp> h,
  Branch test,
  Map<BlockId, BasicBlock<MirOp>> blocks,
  Map<BlockId, List<BasicBlock<MirOp>>> incoming,
) {
  final i = h.parameters.single;
  final inside = <BlockId>{};
  final defs = <(ValueId, MirOp)>[];
  var edge = test.no;
  while (edge.block != h.id) {
    final b = blocks[edge.block]!;
    if (incoming[b.id]?.length != 1 ||
        !inside.add(b.id) ||
        b.parameters.isNotEmpty ||
        b.end is! Jump) {
      return null;
    }
    defs.addAll(b.definitions);
    edge = (b.end as Jump).edge;
  }
  IntLiteral? literal;
  if (defs case [
    _,
    _,
    (final step, final IntLiteral constant),
    (_, IntAdd(:final right)),
  ]) {
    if (step != right || constant.value < 0 || constant.value >= 1 << 62) {
      return null;
    }
    literal = constant;
    defs.removeAt(2);
  }
  if (defs case [
    (final byte, IntLiteral(:final value)),
    (_, WriteByte(:final list, :final index, value: final src)),
    (final result, IntAdd(:final left, :final right)),
  ]) {
    if (byte != src ||
        index != i ||
        left != i ||
        edge.arguments.single != result ||
        range._ops[list] is! NewByteList ||
        (range._ops[list] as NewByteList).length != range.length ||
        right == i ||
        (literal == null &&
            (!range.holds(h.id, right, .small) ||
                !range.holds(h.id, right, .nonnegative)))) {
      return null;
    }
    final private = {i, h.definitions.single.$1, for (final (v, _) in defs) v};
    if (private.contains(right)) return null;
    if (literal != null) private.add(right);
    if (test.yes.arguments.any(private.contains)) return null;
    for (final b in blocks.values) {
      if (inside.contains(b.id) || b == h) continue;
      if (b.definitions.any((d) => mirInputs(d.$2).any(private.contains)) ||
          b.end.edges.any((e) => e.arguments.any(private.contains))) {
        return null;
      }
      switch (b.end) {
        case Return(:final value) || Branch(condition: final value)
            when private.contains(value):
          return null;
        default:
          break;
      }
    }
    return (step: right, data: list, value: value, literal: literal);
  }
  return null;
}
