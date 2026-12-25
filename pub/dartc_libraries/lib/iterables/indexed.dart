part of 'iterables.dart';

/// An iterable that finds an element by its position. A subclass gives
/// [length] and [elementAt], and the length may change as its source does.
abstract base class const IndexedView<E>()
    extends Iterable<E>
    implements Sized<E> {
  @override
  int get length;
  @override
  E elementAt(int index);

  @override
  Iterator<E> get iterator => IndexedIterator(this);
  @override
  bool get isEmpty => length == 0;
  @override
  E get first => isEmpty ? throw noElement() : elementAt(0);
  @override
  E get last => isEmpty ? throw noElement() : elementAt(length - 1);
  @override
  E get single => switch (length) {
    1 => elementAt(0),
    0 => throw noElement(),
    _ => throw tooMany(),
  };
  @override
  Iterable<T> map<T>(T Function(E element) toElement) =>
      IndexedMap(this, toElement);
  @override
  Iterable<E> skip(int count) => IndexedRange.skip(this, count);
  @override
  Iterable<E> take(int count) => IndexedRange.take(this, count);
  @override
  E lastWhere(bool Function(E element) test, {E Function()? orElse}) =>
      lastWhereOf(this, test, orElse);
}

/// Searches [source] from its end.
E lastWhereOf<E>(
  Iterable<E> source,
  bool Function(E element) test,
  E Function()? orElse,
) {
  final length = source.length;
  for (var i = length - 1; i >= 0; i--) {
    final element = source.elementAt(i);
    if (test(element)) return element;
    checkUnchanged(source, length);
  }
  return orElse == null ? throw noElement() : orElse();
}

/// Throws if the length of [source] is no longer [length].
void checkUnchanged(Iterable<Object?> source, int length) {
  if (source.length != length) throwChanged(source);
}

/// Fails because [source] changed while something went through it.
Never throwChanged(Object source) => throw ConcurrentModificationError(source);

/// Goes through a list or an [IndexedView] and fails if its length changes.
final class IndexedIterator<E>(final Iterable<E> _source)
    implements Iterator<E> {
  final int _length = _source.length;
  int _next = 0;
  E? _current;

  @override
  bool moveNext() {
    checkUnchanged(_source, _length);
    if (_next == _length) {
      _current = null;
      return false;
    }
    _current = _source.elementAt(_next++);
    return true;
  }

  @override
  E get current => _current as E;
}

/// The mapped elements of a list or an [IndexedView].
final class IndexedMap<S, T>(
  final Iterable<S> _source,
  final T Function(S element) _convert,
) extends IndexedView<T> {
  @override
  int get length => _source.length;
  @override
  T elementAt(int index) => _convert(_source.elementAt(index));
}

/// The elements of a list or an [IndexedView] from the last to the first.
final class ReversedView<E>(final Iterable<E> _source) extends IndexedView<E> {
  @override
  int get length => _source.length;
  @override
  E elementAt(int index) {
    final length = _source.length;
    return _source.elementAt(
      length - 1 - IndexError.check(index, length, indexable: this),
    );
  }

  @override
  bool contains(Object? element) => _source.contains(element);
}

/// The elements of a list or an [IndexedView] from [_start] to [_end], or to
/// its end. If the source gets shorter, so may this.
final class IndexedRange<E>(
  final Iterable<E> _source,
  final int _start,
  final int? _end,
) extends IndexedView<E> {
  factory skip(Iterable<E> source, int count) =>
      IndexedRange(source, RangeError.checkNotNegative(count, 'count'), null);
  factory take(Iterable<E> source, int count) =>
      IndexedRange(source, 0, RangeError.checkNotNegative(count, 'count'));

  @override
  int get length {
    final available = _source.length;
    final end = _end;
    final last = end == null || end > available ? available : end;
    return last > _start ? last - _start : 0;
  }

  @override
  E elementAt(int index) => _source.elementAt(
    _start + IndexError.check(index, length, indexable: this),
  );

  @override
  Iterator<E> get iterator => _RangeIterator(_source, _start, _end);

  @override
  Iterable<E> skip(int count) => IndexedRange(
    _source,
    _start + RangeError.checkNotNegative(count, 'count'),
    _end,
  );

  @override
  Iterable<E> take(int count) {
    final last = _start + RangeError.checkNotNegative(count, 'count');
    final end = _end;
    return end != null && end <= last
        ? this
        : IndexedRange(_source, _start, last);
  }
}

/// Ends early if the source gets shorter.
final class _RangeIterator<E>(
  final Iterable<E> _source,
  var int _next,
  final int? _end,
) implements Iterator<E> {
  E? _current;

  @override
  bool moveNext() {
    final end = _end;
    if (_next < _source.length && (end == null || _next < end)) {
      _current = _source.elementAt(_next++);
      return true;
    }
    _current = null;
    return false;
  }

  @override
  E get current => _current as E;
}

/// The elements that a function gives for the positions below [length].
final class GeneratedView<E>(
  @override final int length,
  final E Function(int index) _generate,
) extends IndexedView<E> {
  @override
  E elementAt(int index) =>
      _generate(IndexError.check(index, length, indexable: this));
}

/// The positions that a list has.
final class _Positions(final List<Object?> _list) extends IndexedView<int> {
  @override
  int get length => _list.length;
  @override
  int elementAt(int index) => IndexError.check(index, length, indexable: this);
}

/// The positions of a list as the keys of a map.
final class ListAsMap<E>(final List<E> _list)
    extends UnmodifiableMapBase<int, E>
    implements Map<int, E> {
  @override
  int get length => _list.length;
  @override
  Iterable<int> get keys => _Positions(_list);
  @override
  Iterable<E> get values => IndexedRange(_list, 0, null);
  @override
  bool containsKey(Object? key) => key is int && key >= 0 && key < length;
  @override
  E? operator [](Object? key) =>
      key is int && containsKey(key) ? _list[key] : null;
  @override
  void forEach(void Function(int key, E value) action) {
    final length = this.length;
    for (var i = 0; i < length; i++) {
      action(i, _list[i]);
      checkUnchanged(_list, length);
    }
  }
}
