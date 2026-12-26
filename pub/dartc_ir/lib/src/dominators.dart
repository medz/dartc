part of '../ssa.dart';

/// The dominator tree of the blocks reachable from the first one.
final class Dominators<O extends Operation>(Iterable<BasicBlock<O>> body) {
  /// The reached blocks. Only a loop's back edge leads to an earlier one.
  late final List<BlockId> order;

  /// The place in [order] of each block by its number, or -1.
  late final Int32List _places;

  /// By place, where the blocks with an edge to each block end in [_sources],
  /// which has their places, and the place of its parent.
  late final Int32List _bounds, _sources;
  late final Int32List _parents;

  this {
    var limit = 0;
    for (final b in body) {
      if (b.id.index >= limit) limit = b.id.index + 1;
    }
    final blocks = List<BasicBlock<O>?>.filled(limit, null);
    for (final b in body) {
      blocks[b.id.index] = b;
    }
    order = _reached(body.first, blocks);
    _places = Int32List(limit)..fillRange(0, limit, -1);
    for (final (i, id) in order.indexed) {
      _places[id.index] = i;
    }
    _findPredecessors(body);
    _findParents();
  }

  void _findPredecessors(Iterable<BasicBlock<O>> body) {
    final reached = [
      for (final b in body)
        if (_places[b.id.index] >= 0) b,
    ];
    // Filling moves each bound from the start of its part to the end.
    _bounds = Int32List(order.length);
    for (final b in reached) {
      for (final edge in b.end.edges) {
        _bounds[_places[edge.block.index]]++;
      }
    }
    var start = 0;
    for (final (i, count) in _bounds.indexed) {
      _bounds[i] = start;
      start += count;
    }
    _sources = Int32List(start);
    for (final b in reached) {
      for (final edge in b.end.edges) {
        _sources[_bounds[_places[edge.block.index]]++] = _places[b.id.index];
      }
    }
  }

  /// The places of the blocks with an edge to the block at [place].
  Int32List _entering(int place) => .sublistView(
    _sources,
    place == 0 ? 0 : _bounds[place - 1],
    _bounds[place],
  );

  /// A depth-first walk gives the blocks in reverse postorder.
  static List<BlockId> _reached<O extends Operation>(
    BasicBlock<O> first,
    List<BasicBlock<O>?> blocks,
  ) {
    // How often the walk looked at each block for its next edge. It looks at a
    // block as soon as it gets there.
    final taken = Int32List(blocks.length);
    final postorder = <BlockId>[];
    final pending = [first];
    while (pending.isNotEmpty) {
      final block = pending.last, edges = block.end.edges;
      final i = taken[block.id.index]++;
      if (i == edges.length) {
        postorder.add(block.id);
        pending.removeLast();
      } else {
        final next = edges[i].block.index;
        if (taken[next] == 0) pending.add(blocks[next]!);
      }
    }
    return postorder.reversed.toList();
  }

  void _findParents() {
    _parents = Int32List(order.length)..fillRange(1, order.length, -1);
    late final walked = Int32List(order.length);
    var walk = 0;
    // Reverse postorder gives a known predecessor before every other block. Only
    // one that is not known yet can move a parent that was found.
    for (var again = true, first = true; again; first = false) {
      again = false;
      var start = _bounds.first;
      for (var block = 1; block < order.length; block++) {
        final end = _bounds[block], many = end - start > 4;
        var parent = -1;
        walk++;
        for (var i = start; i < end; i++) {
          var p = _sources[i];
          if (_parents[p] < 0) {
            again = true;
            continue;
          }
          if (parent < 0) {
            parent = p;
            continue;
          }
          if (many) {
            // From where an earlier walk was, the way leads to the parent.
            while (p > parent && walked[p] != walk) {
              walked[p] = walk;
              p = _parents[p];
            }
            if (p >= parent) continue;
          }
          parent = _common(parent, p);
        }
        start = end;
        if (_parents[block] != parent) {
          _parents[block] = parent;
          again |= !first;
        }
      }
    }
  }

  int _common(int a, int b) {
    while (a != b) {
      if (a > b) {
        a = _parents[a];
      } else {
        b = _parents[b];
      }
    }
    return a;
  }

  /// The last block that every path to [a] and every path to [b] passes.
  BlockId common(BlockId a, BlockId b) =>
      order[_common(_places[a.index], _places[b.index])];

  /// The block that every path to [block] passes last before it.
  BlockId parent(BlockId block) => order[_parents[_places[block.index]]];

  /// The blocks with an edge to [block], once for each edge.
  Iterable<BlockId> predecessors(BlockId block) =>
      _entering(_places[block.index]).map((place) => order[place]);

  /// The blocks of each loop by its header, which every way in passes.
  late final Map<BlockId, Set<BlockId>> loops = {
    for (var i = 0; i < order.length; i++)
      if (_returns(i) case final pending?) order[i]: _loop(order[i], pending),
  };

  /// The blocks of the loop at [header] in the order of [order].
  Iterable<BlockId> inOrder(BlockId header) => ([
    for (final id in loops[header]!) _places[id.index],
  ]..sort()).map((place) => order[place]);

  /// The loops that [block] is in, from the outermost one.
  List<Set<BlockId>> around(BlockId block) =>
      _around[_places[block.index]] ?? const [];

  late final _around = () {
    final around = List<List<Set<BlockId>>?>.filled(order.length, null);
    for (final loop in loops.values) {
      for (final id in loop) {
        (around[_places[id.index]] ??= []).add(loop);
      }
    }
    return around;
  }();

  /// The blocks that lead back to the one at [header], or null if none does.
  List<int>? _returns(int header) {
    List<int>? found;
    for (
      var i = header == 0 ? 0 : _bounds[header - 1];
      i < _bounds[header];
      i++
    ) {
      final p = _sources[i];
      if (p >= header && _dominates(header, p)) (found ??= []).add(p);
    }
    return found;
  }

  /// Whether every cycle is one of [loops], so that each has one way in.
  bool get isReducible => order.indexed.every(
    (block) =>
        _entering(block.$1)
            .every((p) => p < block.$1 || _dominates(block.$1, p)),
  );

  Set<BlockId> _loop(BlockId header, List<int> pending) {
    final blocks = {header};
    while (pending.isNotEmpty) {
      final place = pending.removeLast();
      if (blocks.add(order[place])) pending.addAll(_entering(place));
    }
    return blocks;
  }

  /// The position of a reached block in an order where all that it dominates
  /// follows it at once.
  int position(BlockId block) => _positions[_places[block.index]];

  /// The blocks that [block] dominates, itself first.
  Iterable<BlockId> dominated(BlockId block) {
    final place = _places[block.index], at = _positions[place];
    return _byPosition.sublist(at, at + _counts[place]);
  }

  late final List<BlockId> _byPosition = () {
    final blocks = order.toList();
    for (var i = 0; i < blocks.length; i++) {
      blocks[_positions[i]] = order[i];
    }
    return blocks;
  }();

  bool reaches(BlockId block) => _places[block.index] >= 0;

  bool dominates(BlockId ancestor, BlockId block) =>
      _dominates(_places[ancestor.index], _places[block.index]);

  bool _dominates(int ancestor, int block) {
    final distance = _positions[block] - _positions[ancestor];
    return distance >= 0 && distance < _counts[ancestor];
  }

  /// How many blocks each one dominates, with itself.
  late final Int32List _counts = () {
    final counts = Int32List(order.length)..fillRange(0, order.length, 1);
    for (var i = order.length - 1; i > 0; i--) {
      counts[_parents[i]] += counts[i];
    }
    return counts;
  }();

  late final Int32List _positions = () {
    final positions = Int32List(order.length), free = Int32List(order.length);
    for (var i = 1; i < order.length; i++) {
      final parent = _parents[i];
      positions[i] = positions[parent] + 1 + free[parent];
      free[parent] += _counts[i];
    }
    return positions;
  }();
}

/// Makes every block that all paths reach through a cold one cold too.
List<BasicBlock<O>> coolDominated<O extends Operation>(
  List<BasicBlock<O>> blocks,
) {
  final cold = {
    for (final b in blocks)
      if (b.cold) b.id,
  };
  if (cold.isEmpty) return blocks;
  final tree = Dominators(blocks);
  // The parent of a block comes before it.
  for (final id in tree.order) {
    if (cold.contains(tree.parent(id))) cold.add(id);
  }
  return [
    for (final b in blocks)
      b.cold || !cold.contains(b.id) ? b : b.changed(cold: true),
  ];
}
