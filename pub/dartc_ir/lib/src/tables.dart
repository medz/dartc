part of '../ssa.dart';

/// What belongs to some of the blocks of a function, by their numbers. It
/// grows with the largest number that it has.
extension type BlockTable<T extends Object>._(List<T?> _items) {
  new([int limit = 0]) : this._(List.filled(limit, null, growable: true));

  T? operator [](BlockId id) =>
      id.index < _items.length ? _items[id.index] : null;

  void operator []=(BlockId id, T item) => _put(_items, id.index, item);
}

/// What belongs to some of the values of a function, by their numbers. It
/// grows with the largest number that it has.
extension type ValueTable<T extends Object>._(List<T?> _items) {
  new([int limit = 0]) : this._(List.filled(limit, null, growable: true));

  T? operator [](ValueId? id) =>
      id != null && id.index < _items.length ? _items[id.index] : null;

  void operator []=(ValueId id, T item) => _put(_items, id.index, item);

  /// Takes out what belongs to [id].
  T? remove(ValueId id) {
    final item = this[id];
    if (item != null) _items[id.index] = null;
    return item;
  }

  /// The items in the order of the numbers.
  Iterable<T> get values => _items.nonNulls;

  bool containsKey(ValueId id) => this[id] != null;

  /// The values that something belongs to, in the order of the numbers.
  Iterable<ValueId> get keys => [
    for (var i = 0; i < _items.length; i++)
      if (_items[i] != null) ValueId(i),
  ];

  ValueTable<T> copy() => ._([..._items]);
}

/// Counts that can change as instructions or values are added or replaced.
extension InputCounts on ValueTable<int> {
  void count(List<ValueId> inputs, [int change = 1]) {
    for (final v in inputs) {
      this[v] = (this[v] ?? 0) + change;
    }
  }
}

/// Reads of each value numbered below [limit], including every use on an
/// outgoing edge. A pass interested only in definitions can omit parameters
/// with higher numbers.
Int32List useCounts(List<BasicBlock<Operation>> blocks, int limit) {
  final counts = Int32List(limit);
  void read(List<ValueId> values) {
    for (final v in values) {
      if (v.index < limit) counts[v.index]++;
    }
  }

  for (final b in blocks) {
    for (final (_, op) in b.definitions) {
      read(op.inputs);
    }
    read(b.end.inputs);
  }
  return counts;
}

/// Some of the values of a function, by their numbers, which are below a limit.
final class ValueSet(int limit) {
  final _marks = Uint8List(limit);
  var _length = 0;

  int get length => _length;
  bool get isNotEmpty => _length != 0;

  bool contains(ValueId id) =>
      id.index < _marks.length && _marks[id.index] != 0;

  void add(ValueId id) {
    if (_marks[id.index] != 0) return;
    _marks[id.index] = 1;
    _length++;
  }

  void addAll(Iterable<ValueId> ids) {
    for (final id in ids) {
      add(id);
    }
  }
}

void _put<T extends Object>(List<T?> items, int at, T item) {
  if (at >= items.length) items.length = at + 1;
  items[at] = item;
}

/// The blocks of a function by their numbers.
final class NumberedBlocks<O extends Operation>(
  final List<BasicBlock<O>> _blocks,
) {
  /// The place in [_blocks] of the block with each number, counted from one.
  late final Int32List _places;

  this {
    var limit = 0;
    for (final b in _blocks) {
      if (b.id.index >= limit) limit = b.id.index + 1;
    }
    _places = Int32List(limit);
    for (var i = 0; i < _blocks.length; i++) {
      _places[_blocks[i].id.index] = i + 1;
    }
  }

  /// All numbers are below this.
  int get limit => _places.length;

  BasicBlock<O>? operator [](BlockId id) {
    final place = id.index < _places.length ? _places[id.index] : 0;
    return place == 0 ? null : _blocks[place - 1];
  }

  /// Whether an edge leads to a block that is not behind its own. Every loop has
  /// one.
  bool get leadBack {
    for (var i = 0; i < _blocks.length; i++) {
      for (final edge in _blocks[i].end.edges) {
        if (_places[edge.block.index] <= i + 1) return true;
      }
    }
    return false;
  }
}

/// The blocks with an edge to each block of a function, once for each edge.
final class Incoming<O extends Operation>(FunctionBody<O> body) {
  final List<BasicBlock<O>> _blocks = body.blocks;

  /// Where the ways into each block end in [_from], by its number.
  final _ends = Int32List(body.blockLimit);

  /// The places in [_blocks] that the edges come from.
  late final Int32List _from;

  this {
    for (final b in _blocks) {
      for (final edge in b.end.edges) {
        _ends[edge.block.index]++;
      }
    }
    // Filling moves each bound from the start of its part to the end.
    var start = 0;
    for (var i = 0; i < _ends.length; i++) {
      final count = _ends[i];
      _ends[i] = start;
      start += count;
    }
    _from = Int32List(start);
    for (var i = 0; i < _blocks.length; i++) {
      for (final edge in _blocks[i].end.edges) {
        _from[_ends[edge.block.index]++] = i;
      }
    }
  }

  int _start(BlockId id) => id.index == 0 ? 0 : _ends[id.index - 1];

  /// How many edges lead to [id].
  int count(BlockId id) => _ends[id.index] - _start(id);

  /// The blocks with an edge to [id], or null if there is none.
  List<BasicBlock<O>>? operator [](BlockId id) => count(id) == 0
      ? null
      : [for (var i = _start(id); i < _ends[id.index]; i++) _blocks[_from[i]]];
}
