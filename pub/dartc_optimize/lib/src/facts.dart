part of '../dartc_optimize.dart';

/// Where control stands in a block. An edge out of it also knows how the test
/// at the end of the block came out.
enum _Stage() {
  start,
  end,
  yes,
  no,
}

extension type const _Point._(int _word) {
  new(BlockId block, _Stage stage) : this._(block.index << 2 | stage.index);

  BlockId get block => BlockId(_word >> 2);
  int get stage => _word & 3;

  /// Whether what holds at this point, but not on one edge only, also holds in
  /// the blocks that this one dominates.
  bool get lasts => stage < 2;
}

/// What is known about one value, each fact from a point on.
final class _Facts<T>(final Dominators<MirOp> _tree) {
  final _from = <_Point>[], _facts = <T>[];

  void add(_Point from, T fact) {
    _from.add(from);
    _facts.add(fact);
  }

  late final _blocks = _byBlock();

  /// The facts by block, in an order where all that a block dominates follows
  /// it at once.
  List<_BlockFacts> _byBlock() {
    final byBlock = <BlockId, _BlockFacts>{};
    for (final (i, from) in _from.indexed) {
      final block = from.block;
      if (!_tree.reaches(block)) continue;
      (byBlock[block] ??= _BlockFacts(
        block,
        _tree.position(block),
      )).facts.add(i);
    }
    final blocks = byBlock.values.toList()
      ..sort((a, b) => a.position - b.position);
    _BlockFacts? last;
    for (final b in blocks) {
      last = b..above = _over(b.block, last);
    }
    return blocks;
  }

  /// [from] or the last one above it that dominates [block].
  _BlockFacts? _over(BlockId block, _BlockFacts? from) {
    while (from != null && !_tree.dominates(from.block, block)) {
      from = from.above;
    }
    return from;
  }

  /// The facts that hold at [at], in the order in which they came. Control
  /// never is in a block that nothing leads to.
  Iterable<T> at(_Point at) {
    if (!_tree.reaches(at.block)) return const [];
    final blocks = _blocks, position = _tree.position(at.block);
    var low = 0, high = blocks.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (blocks[middle].position <= position) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    final found = <int>[];
    for (
      var b = low == 0 ? null : _over(at.block, blocks[low - 1]);
      b != null;
      b = b.above
    ) {
      for (final fact in b.facts) {
        final from = _from[fact];
        if (from == at ||
            from.lasts && (from.block != at.block || from.stage < at.stage)) {
          found.add(fact);
        }
      }
    }
    return (found..sort()).map((i) => _facts[i]);
  }
}

/// The facts from points in one block, by their numbers.
final class _BlockFacts(final BlockId block, final int position) {
  final facts = <int>[];

  /// The last block with facts that dominates this one.
  _BlockFacts? above;
}
