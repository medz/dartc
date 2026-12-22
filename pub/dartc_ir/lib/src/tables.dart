part of '../ssa.dart';

/// What belongs to some of the blocks of a function, by their numbers.
extension type BlockTable<T>._(List<T?> _items) {
  new(int limit) : this._(List.filled(limit, null));

  T? operator [](BlockId id) =>
      id.index < _items.length ? _items[id.index] : null;

  void operator []=(BlockId id, T item) => _items[id.index] = item;
}

/// What belongs to some of the values of a function, by their numbers.
extension type ValueTable<T extends Object>._(List<T?> _items) {
  new(int limit) : this._(List.filled(limit, null));

  T? operator [](ValueId? id) =>
      id != null && id.index < _items.length ? _items[id.index] : null;

  void operator []=(ValueId id, T item) => _items[id.index] = item;

  /// The items in the order of the numbers.
  Iterable<T> get values => _items.nonNulls;

  bool containsKey(ValueId id) => this[id] != null;
}
