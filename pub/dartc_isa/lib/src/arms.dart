part of '../allocation.dart';

/// Puts short ways that only compute behind the next block that falls through
/// to nothing, where they stand between a block that reads memory and what all
/// of them lead to. The way that reads is the usual one, as it is for the class
/// of a value that is seldom null or a small number. It then falls through.
/// What leads back to the test of a loop stays before that, since the block
/// that reads enters the loop and is no other way through it.
List<BasicBlock<WordOp>> _armsAside(
  List<BasicBlock<WordOp>> blocks, {
  BlockId? fixed,
}) {
  BlockId? join(BasicBlock<WordOp> b) => switch (b.end) {
    Jump(:final edge) => edge.block,
    _ => null,
  };
  bool isArm(BasicBlock<WordOp> b) =>
      b.definitions.where((d) => d.$2 is! ConstI64).length <= 2 &&
      b.definitions.every((d) => d.$2.effects.reads.isEmpty);
  late final loops = Dominators.of(NumberedBlocks(blocks)).loops;
  // From the end, so that what goes aside does not stand in between.
  List<BasicBlock<WordOp>>? result;
  for (var i = blocks.length - 3; i > 0; i--) {
    final order = result ?? blocks, usual = order[i];
    final to = join(usual);
    if (to == null || usual.cold || isArm(usual)) continue;
    var after = i + 1;
    while (after < order.length &&
        order[after].id != fixed &&
        !order[after].cold &&
        join(order[after]) == to &&
        isArm(order[after])) {
      after++;
    }
    if (after == i + 1 || after == order.length || order[after].id != to) {
      continue;
    }
    if (loops.containsKey(to)) {
      continue;
    }
    final place = _gap(order, after, fixed);
    if (place == null) continue;
    result = [
      ...order.take(i + 1),
      ...order.getRange(after, place),
      ...order.getRange(i + 1, after),
      ...order.skip(place),
    ];
  }
  return result ?? blocks;
}

/// The first place from [start] on that nothing falls into, near enough for a
/// short jump.
int? _gap(List<BasicBlock<WordOp>> blocks, int start, BlockId? fixed) {
  var room = 24;
  for (var i = start; i < blocks.length; i++) {
    final b = blocks[i];
    room -= b.definitions.length + 1;
    if (room < 0 || b.id == fixed || b.cold) return null;
    if (i + 1 == blocks.length) return i + 1;
    if (!b.end.edges.any((e) => e.block == blocks[i + 1].id)) return i + 1;
  }
  return null;
}

extension on RegisterAllocation {
  /// A block that only makes the moves of [edge].
  BasicBlock<WordOp> _moving(Edge edge, {bool cold = false}) {
    final id = BlockId(_nextBlock++);
    blockParameters[id] = const [];
    return BasicBlock(id, const [], const [], Jump(edge), cold: cold);
  }

  /// [block] where [edge] leads to [other] instead.
  BasicBlock<WordOp> _led(
    BasicBlock<WordOp> block,
    Edge edge,
    BasicBlock<WordOp> other,
  ) => block.changed(
    end: block.end.mapEdges((e) => identical(e, edge) ? Edge(other.id) : e),
  );

  /// The way from [b] that only moves values, past blocks nearby that read
  /// memory. Its moves otherwise stand before those, and the way that reads, the
  /// usual one, takes a jump over them on every trip of a loop.
  Edge? _skip(BasicBlock<WordOp> b, Map<BlockId, BasicBlock<WordOp>> after) {
    final next = after[b.id], end = b.end;
    if (next == null || end is! Branch || b.cold || !_leads(b, next)) {
      return null;
    }
    final skip = end.yes.block == next.id ? end.no : end.yes;
    if (!_moves(skip) ||
        !next.definitions.any((d) => d.$2.effects.reads.isNotEmpty)) {
      return null;
    }
    var join = after[next.id];
    for (var i = 0; i < 3 && join != null; i++) {
      if (join.id == skip.block) return skip;
      join = after[join.id];
    }
    return null;
  }
}
