part of '../dartc_lowering.dart';

extension on _Lowering {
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
        _ => null,
      };
    }

    // Visit inner arms before their unique predecessor.
    for (final b in _blocks.reversed) {
      blocks[b.id] = b;
      if (b.end case Branch(:final condition, :final yes, :final no)) {
        final a = arm(yes), c = arm(no);
        if (a == null || c == null || a.block != c.block) continue;
        final value = _fresh();
        blocks[b.id] = BasicBlock(
          b.id,
          b.parameters,
          [
            ...b.definitions,
            if (a != yes) ...blocks.remove(yes.block)!.definitions,
            if (c != no) ...blocks.remove(no.block)!.definitions,
            (
              value,
              SelectI64(condition, a.arguments.single, c.arguments.single),
            ),
          ],
          Jump(Edge(a.block, [value])),
          cold: b.cold,
        );
      }
    }
    return _blocks.map((b) => blocks[b.id]).nonNulls;
  }
}
