/// The blocks reachable from [entry], each before its successors except along
/// edges that go back to a loop.
List<B> reversePostorder<B>(B entry, Iterable<B> Function(B block) successors) {
  final order = <B>[], visited = {entry};
  final stack = [(entry, successors(entry).iterator)];
  while (stack.isNotEmpty) {
    final (block, next) = stack.last;
    if (!next.moveNext()) {
      order.add(block);
      stack.removeLast();
    } else if (visited.add(next.current)) {
      stack.add((next.current, successors(next.current).iterator));
    }
  }
  return order.reversed.toList();
}

/// Which blocks every path to a block passes through.
final class Dominators<B extends Object>(
  final B entry,
  Iterable<B> Function(B block) successors,
) {
  /// The reachable blocks in reverse postorder.
  final List<B> order = reversePostorder(entry, successors);
  late final _rank = Map<B, int>.identity()
    ..addEntries(order.indexed.map((e) => MapEntry(e.$2, e.$1)));

  /// The rank of the parent of each block by rank, which is less than its own.
  late final List<int> _parent;

  this {
    final parent = _parent = List.filled(order.length, -1);
    final predecessors = [for (final _ in order) <int>[]];
    var repeats = false;
    for (final (rank, block) in order.indexed) {
      for (final next in successors(block)) {
        final to = _rank[next]!;
        predecessors[to].add(rank);
        repeats |= to <= rank;
      }
    }
    parent[0] = 0;
    bool changed;
    do {
      changed = false;
      for (var rank = 1; rank < parent.length; rank++) {
        var found = -1;
        for (var other in predecessors[rank]) {
          if (parent[other] < 0) continue;
          if (found < 0) found = other;
          while (found != other) {
            if (found > other) {
              found = parent[found];
            } else {
              other = parent[other];
            }
          }
        }
        if (parent[rank] == found) continue;
        parent[rank] = found;
        changed = true;
      }
      // One pass settles what has no edge that goes back.
    } while (repeats && changed);
  }

  /// The last block that every path from the entry to [block] passes through
  /// before it, or itself if it is the entry.
  B parentOf(B block) => order[_parent[_rank[block]!]];

  /// Whether every path from the entry to [below] passes through [above].
  bool dominates(B above, B below) {
    final top = _rank[above];
    if (top == null) return false;
    var rank = _rank[below]!;
    while (rank > top) {
      rank = _parent[rank];
    }
    return rank == top;
  }
}
