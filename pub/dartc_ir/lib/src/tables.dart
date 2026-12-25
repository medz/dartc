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
}

void _put<T extends Object>(List<T?> items, int at, T item) {
  while (items.length <= at) {
    items.add(null);
  }
  items[at] = item;
}

BlockTable<BasicBlock<O>> tableOf<O extends Operation>(
  List<BasicBlock<O>> blocks,
) {
  var limit = 0;
  for (final b in blocks) {
    if (b.id.index >= limit) limit = b.id.index + 1;
  }
  final table = BlockTable<BasicBlock<O>>(limit);
  for (final b in blocks) {
    table[b.id] = b;
  }
  return table;
}
