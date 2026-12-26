part of 'collection.dart';

typedef IterableMixin<E> = Iterable<E>;

typedef IterableBase<E> = Iterable<E>;

extension NullableIterableExtensions<T extends Object> on Iterable<T?> {
  Iterable<T> get nonNulls => WhereTypeIterable<T>(this);
}

extension IterableExtensions<T> on Iterable<T> {
  Iterable<(int, T)> get indexed => IndexedIterable<T>(this);

  T? get firstOrNull {
    final rest = iterator;
    return rest.moveNext() ? rest.current : null;
  }

  T? get lastOrNull {
    if (this is! Searched) return isEmpty ? null : last;
    T? found;
    for (final element in this) {
      found = element;
    }
    return found;
  }

  T? get singleOrNull {
    final rest = iterator;
    if (!rest.moveNext()) return null;
    final element = rest.current;
    return rest.moveNext() ? null : element;
  }

  T? elementAtOrNull(int index) {
    RangeError.checkNotNegative(index, 'index');
    if (isSized(this)) return index < length ? elementAt(index) : null;
    return skip(index).firstOrNull;
  }
}
