part of '../dartc_lowering.dart';

typedef _Fold = ({Edge to, (ValueId, WordOp) select});

extension on _Lowering {
  /// An exceptional constant and a total integer expression can share a
  /// single return. Never speculate an operation that observes memory, can
  /// fail, or changes the order of calls.
  Iterable<BasicBlock<WordOp>> _selectReturns(
    Iterable<BasicBlock<WordOp>> blocks,
  ) {
    bool constant(BasicBlock<WordOp> b) =>
        b.cold && b.end is Return && b.definitions.singleOrNull?.$2 is ConstI64;
    if (function.signature.returnsDouble ||
        function.signature.returnsReference ||
        !_blocks.any(constant)) {
      return blocks;
    }
    final parents = <BlockId, int>{};
    final arms = <BlockId, BasicBlock<WordOp>>{};
    for (final b in blocks) {
      for (final e in b.end.edges) {
        parents[e.block] = (parents[e.block] ?? 0) + 1;
      }
      if (b.parameters.isEmpty &&
          b.end is Return &&
          (b.end as Return).rest.isEmpty &&
          b.definitions.every(
            (d) => switch (d.$2) {
              ConstI64() ||
              AddI64() ||
              SubI64() ||
              MulI64() ||
              AndI64() => true,
              _ => false,
            },
          )) {
        arms[b.id] = b;
      }
    }
    final skip = <BlockId>{};
    final result = <BasicBlock<WordOp>>[];
    for (final b in blocks) {
      if (b.end case Branch(:final condition, :final yes, :final no)
          when parents[yes.block] == 1 && parents[no.block] == 1) {
        final a = arms[yes.block], c = arms[no.block];
        if (a != null && c != null && (constant(a) || constant(c))) {
          skip.addAll([a.id, c.id]);
          final id = _fresh();
          result.add(
            BasicBlock(
              b.id,
              b.parameters,
              [
                ...b.definitions,
                ...a.definitions,
                ...c.definitions,
                (
                  id,
                  SelectI64(
                    condition,
                    (a.end as Return).value,
                    (c.end as Return).value,
                  ),
                ),
              ],
              Return(id),
              cold: b.cold,
            ),
          );
          continue;
        }
      }
      result.add(b);
    }
    return result.where((b) => !skip.contains(b.id));
  }

  // A dense chain of equality tests enumerates all but one combination
  // of the masked bits. Test one bit per level instead. Siblings then
  // run independently, with the same number of selects and no table.
  BasicBlock<WordOp> _balance(BasicBlock<WordOp> b) {
    final last = b.definitions.lastOrNull;
    if (last == null || last.$2 is! SelectI64) return b;
    final ops = {for (final (v, op) in b.definitions) v: op};
    final first = ops[(last.$2 as SelectI64).condition];
    if (first is! EqualI64) return b;
    final key = first.left;
    final masked = ops[key];
    if (masked is! AndI64) return b;
    final mask = ops[masked.right];
    if (mask is! ConstI64 || mask.bits <= 0) return b;
    final values = <int, ValueId>{};
    final replaced = <ValueId>{};
    var other = last.$1;
    while (true) {
      final select = ops[other];
      if (select is! SelectI64) break;
      final SelectI64(:condition, :ifTrue, :ifFalse) = select;
      final test = ops[condition];
      if (test is! EqualI64 || test.left != key) break;
      final k = ops[test.right];
      if (k is! ConstI64 ||
          k.bits & mask.bits != k.bits ||
          values.containsKey(k.bits)) {
        return b;
      }
      replaced.addAll([other, condition]);
      values[k.bits] = ifTrue;
      other = ifFalse;
    }
    if (values.length < 3) return b;
    var size = 1;
    for (var bits = mask.bits; bits != 0; bits &= bits - 1) {
      size *= 2;
      if (size > values.length + 1) return b;
    }
    if (size != values.length + 1) return b;
    // Keep shared temporaries. Each select created by the fold has
    // a single consumer and no place in the original use counts.
    if (_wordUses[key] != values.length ||
        replaced.any((v) => (_wordUses[v] ?? 1) != 1)) {
      return b;
    }
    replaced.add(key);
    final defs = [
      for (final d in b.definitions)
        if (!replaced.contains(d.$1)) d,
    ];
    ValueId emit(WordOp op) {
      final id = _fresh();
      defs.add((id, op));
      return id;
    }

    final zero = emit(ConstI64(0));
    ValueId choose(int bits, int base) {
      if (bits == 0) return values[base] ?? other;
      final bit = bits & -bits;
      final left = choose(bits ^ bit, base);
      final right = choose(bits ^ bit, base | bit);
      final test = emit(AndI64(masked.left, emit(ConstI64(bit))));
      final id = bits == mask.bits ? last.$1 : _fresh();
      defs.add((id, SelectI64(emit(EqualI64(test, zero)), left, right)));
      return id;
    }

    choose(mask.bits, 0);
    return BasicBlock(b.id, b.parameters, defs, b.end, cold: b.cold);
  }

  /// A decision whose result is carried to the next iteration can run in
  /// parallel with the arithmetic of this one. Fold only private arms with
  /// total word operations. A load, call, store or second entry ends the fold.
  Iterable<BasicBlock<WordOp>> _carriedChoices() {
    final joins = {
      for (final b in _blocks)
        if (b.parameters case [final p])
          if (b.end case Jump(:final edge)
              when edge.block.index < b.id.index &&
                  edge.arguments.contains(p) &&
                  !b.definitions.any((d) => operandsOf(d.$2).contains(p)))
            b.id,
    };
    if (joins.isEmpty) return _blocks;
    final parents = <BlockId, int>{};
    for (final b in _blocks) {
      for (final edge in b.end.edges) {
        parents[edge.block] = (parents[edge.block] ?? 0) + 1;
      }
    }
    final blocks = <BlockId, BasicBlock<WordOp>>{};
    final folded = <BlockId, _Fold>{};
    final absorbed = <BlockId>{};
    Edge? arm(Edge edge) {
      if (joins.contains(edge.block)) return edge;
      final b = blocks[edge.block];
      if (b == null ||
          b.parameters.isNotEmpty ||
          parents[b.id] != 1 ||
          b.definitions.any(
            (d) => switch (d.$2) {
              ConstI64() || CompareI64() || SelectI64() => false,
              _ => true,
            },
          )) {
        return null;
      }
      return switch (b.end) {
        Jump(edge: final target) when joins.contains(target.block) => target,
        _ => folded[b.id]?.to,
      };
    }

    // Visit inner arms before their unique predecessor.
    for (final b in _blocks.reversed) {
      blocks[b.id] = b;
      if (b.end case Branch(:final condition, :final yes, :final no)) {
        final a = arm(yes), c = arm(no);
        if (a == null || c == null || a.block != c.block) continue;
        final value = _fresh();
        if (a != yes) absorbed.add(yes.block);
        if (c != no) absorbed.add(no.block);
        folded[b.id] = (
          to: Edge(a.block, [value]),
          select: (
            value,
            SelectI64(condition, a.arguments.single, c.arguments.single),
          ),
        );
      }
    }
    return [
      for (final b in _blocks)
        if (!absorbed.contains(b.id))
          _balance(_flattenChoice(b, blocks, folded, absorbed)),
    ];
  }

  // Emit each private subtree once, with both inputs before their select.
  // An explicit stack also handles long, one-sided chains of comparisons.
  BasicBlock<WordOp> _flattenChoice(
    BasicBlock<WordOp> root,
    Map<BlockId, BasicBlock<WordOp>> blocks,
    Map<BlockId, _Fold> folded,
    Set<BlockId> absorbed,
  ) {
    final fold = folded[root.id];
    if (fold == null) return root;
    final defs = <(ValueId, WordOp)>[];
    final stack = [(root, false)];
    while (stack.isNotEmpty) {
      final (b, done) = stack.removeLast();
      if (done) {
        defs.add(folded[b.id]!.select);
        continue;
      }
      defs.addAll(b.definitions);
      if (!folded.containsKey(b.id)) continue;
      final branch = b.end as Branch;
      stack.add((b, true));
      for (final edge in [branch.no, branch.yes]) {
        if (absorbed.contains(edge.block)) {
          stack.add((blocks[edge.block]!, false));
        }
      }
    }
    return BasicBlock(
      root.id,
      root.parameters,
      defs,
      Jump(fold.to),
      cold: root.cold,
    );
  }
}
