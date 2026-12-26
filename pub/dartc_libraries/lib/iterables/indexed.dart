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
  @override
  Iterator<E> get iterator => _ReversedIterator<E>(_source);
}

/// Goes through a list or an [IndexedView] from its end and fails if its length
/// changes.
final class _ReversedIterator<E>(super.source)
    extends Walker<E>
    implements Iterator<E> {
  this {
    _left = _count;
  }

  final Iterable<E> _source = source;
  final int _count = source.length;
  int _left = 0;

  @override
  bool moveNext() {
    final (left, value) = priorIn<E>(
      known<Iterator<E>>(_walked),
      _length,
      _left,
    );
    if (left == 0) {
      rare();
      return _moveOther();
    }
    _value = value;
    _left = left - 1;
    return true;
  }

  /// The same for a source that is no list, and at the end of a list.
  bool _moveOther() {
    checkUnchanged(_source, _count);
    if (_left == 0) {
      _value = null;
      return false;
    }
    _value = _source.elementAt(--_left);
    return true;
  }

  @override
  E get current => value;
}

/// The elements of a list or an [IndexedView] from [_start] to [_end], or to
/// its end. If the source gets shorter, so may this.
final class IndexedRange<E>(
  final Iterable<E> _source,
  final int _start, [
  final int _end = _noEnd,
]) extends IndexedView<E> {
  /// The range from [start] to [end] without its first [count] elements.
  factory skip(
    Iterable<E> source,
    int count, [
    int start = 0,
    int end = _noEnd,
  ]) => IndexedRange(source, countedFrom(start, count), end);

  /// The first [count] elements of the range from [start] to [end].
  factory take(
    Iterable<E> source,
    int count, [
    int start = 0,
    int end = _noEnd,
  ]) {
    final last = countedFrom(start, count);
    return IndexedRange(source, start, last < end ? last : end);
  }

  @override
  int get length {
    final available = _source.length;
    final end = _end < available ? _end : available;
    return end > _start ? end - _start : 0;
  }

  @override
  E elementAt(int index) => _source.elementAt(
    _start + IndexError.check(index, length, indexable: this),
  );

  @override
  Iterator<E> get iterator => _RangeIterator(_source, _start, _end);

  @override
  Iterable<E> skip(int count) =>
      IndexedRange.skip(_source, count, _start, _end);
  @override
  Iterable<E> take(int count) =>
      IndexedRange.take(_source, count, _start, _end);
}

/// The end of a range that goes to the end of its source.
const _noEnd = 0x7FFFFFFFFFFFFFFF;

/// The position [count] places after [start], or the last one there can be.
int countedFrom(int start, int count) {
  final position = start + RangeError.checkNotNegative(count, 'count');
  return position < 0 ? _noEnd : position;
}

/// Ends early if the source gets shorter.
final class _RangeIterator<E>(
  final Iterable<E> _source,
  var int _next,
  final int _end,
) implements Iterator<E> {
  E? _current;

  @override
  bool moveNext() {
    final index = _next;
    if (index < _end && index < _source.length) {
      _next = index + 1;
      _current = _source.elementAt(index);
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
  Iterable<E> get values => IndexedRange(_list, 0);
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
