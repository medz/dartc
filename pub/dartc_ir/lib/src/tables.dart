part of '../ssa.dart';

/// What belongs to some of the blocks of a function, by their numbers. It
/// grows with the largest number that it has.
extension type BlockTable<T extends Object>._(List<T?> _items) {
  new([int limit = 0]) : this._(List.filled(limit, null, growable: true));

  T? operator [](BlockId id) =>
      id.index < _items.length ? _items[id.index] : null;

  void operator []=(BlockId id, T item) => _put(_items, id.index, item);

  /// The numbers of all that it has are below this.
  int get limit => _items.length;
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

  void addAll(Iterable<ValueId> ids) => ids.forEach(add);
}

void _put<T extends Object>(List<T?> items, int at, T item) {
  if (at >= items.length) items.length = at + 1;
  items[at] = item;
}

/// [blocks] by their numbers, which nothing may change. It is the list itself
/// if each has the number of its place.
BlockTable<BasicBlock<O>> tableOf<O extends Operation>(
  List<BasicBlock<O>> blocks,
) {
  var limit = 0, inPlace = true;
  for (var i = 0; i < blocks.length; i++) {
    final index = blocks[i].id.index;
    if (index != i) inPlace = false;
    if (index >= limit) limit = index + 1;
  }
  if (inPlace) return ._(blocks);
  final table = BlockTable<BasicBlock<O>>(limit);
  for (final b in blocks) {
    table[b.id] = b;
  }
  return table;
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
