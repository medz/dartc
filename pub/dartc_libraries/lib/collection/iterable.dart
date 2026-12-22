part of 'collection.dart';

typedef IterableMixin<E> = Iterable<E>;

typedef IterableBase<E> = Iterable<E>;

extension NullableIterableExtensions<T extends Object> on Iterable<T?> {
  external Iterable<T> get nonNulls;
}

extension IterableExtensions<T> on Iterable<T> {
  external Iterable<(int, T)> get indexed;
  external T? get firstOrNull;
  external T? get lastOrNull;
  external T? get singleOrNull;
  external T? elementAtOrNull(int index);
}
