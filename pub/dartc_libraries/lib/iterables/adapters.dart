part of 'iterables.dart';

final class const EmptyIterable<E>() extends Iterable<E> implements Sized<E> {
  @override
  Iterator<E> get iterator => EmptyIterator<E>();
  @override
  int get length => 0;
  @override
  bool get isEmpty => true;
}

final class const EmptyIterator<E>() implements Iterator<E> {
  @override
  bool moveNext() => false;
  @override
  E get current => throw noElement();
}

final class IteratorIterable<E>(final Iterator<E> Function() _create)
    extends Iterable<E> {
  @override
  Iterator<E> get iterator => _create();
}

final class MappedIterable<S, T>(
  final Iterable<S> _source,
  final T Function(S element) _convert,
) extends Iterable<T> {
  @override
  Iterator<T> get iterator => _MappedIterator(_source.iterator, _convert);
  @override
  int get length => _source.length;
  @override
  bool get isEmpty => _source.isEmpty;
  @override
  T get first => _convert(_source.first);
  @override
  T get last => _convert(_source.last);
  @override
  T get single => _convert(_source.single);
  @override
  T elementAt(int index) => _convert(_source.elementAt(index));
}

final class _MappedIterator<S, T>(
  final Iterator<S> _source,
  final T Function(S element) _convert,
) implements Iterator<T> {
  T? _current;

  @override
  bool moveNext() {
    if (!_source.moveNext()) {
      _current = null;
      return false;
    }
    _current = _convert(_source.current);
    return true;
  }

  @override
  T get current => _current as T;
}

final class WhereIterable<E>(
  final Iterable<E> _source,
  final bool Function(E element) _test,
) extends Iterable<E> {
  @override
  Iterator<E> get iterator => _WhereIterator(_source.iterator, _test);
}

final class _WhereIterator<E>(
  final Iterator<E> _source,
  final bool Function(E element) _test,
) implements Iterator<E> {
  @override
  bool moveNext() {
    while (_source.moveNext()) {
      if (_test(_source.current)) return true;
    }
    return false;
  }

  @override
  E get current => _source.current;
}

final class WhereTypeIterable<T>(final Iterable<Object?> _source)
    extends Iterable<T> {
  @override
  Iterator<T> get iterator => _WhereTypeIterator(_source.iterator);
}

final class _WhereTypeIterator<T>(final Iterator<Object?> _source)
    implements Iterator<T> {
  @override
  bool moveNext() {
    while (_source.moveNext()) {
      if (_source.current is T) return true;
    }
    return false;
  }

  @override
  T get current => _source.current as T;
}

final class ExpandIterable<S, T>(
  final Iterable<S> _source,
  final Iterable<T> Function(S element) _expand,
) extends Iterable<T> {
  @override
  Iterator<T> get iterator => _ExpandIterator(_source.iterator, _expand);
}

final class _ExpandIterator<S, T>(
  final Iterator<S> _source,
  final Iterable<T> Function(S element) _expand,
) implements Iterator<T> {
  Iterator<T> _part = EmptyIterator<T>();

  @override
  bool moveNext() {
    while (!_part.moveNext()) {
      if (!_source.moveNext()) return false;
      _part = _expand(_source.current).iterator;
    }
    return true;
  }

  @override
  T get current => _part.current;
}

final class FollowedByIterable<E>(
  final Iterable<E> _first,
  final Iterable<E> _second,
) extends Iterable<E> {
  @override
  Iterator<E> get iterator => _FollowedByIterator(_first.iterator, _second);
  @override
  int get length => _first.length + _second.length;
  @override
  bool get isEmpty => _first.isEmpty && _second.isEmpty;
  @override
  bool contains(Object? element) =>
      _first.contains(element) || _second.contains(element);
  @override
  E get last => _second.isEmpty ? _first.last : _second.last;
}

final class _FollowedByIterator<E>(
  var Iterator<E> _source,
  var Iterable<E>? _next,
) implements Iterator<E> {
  @override
  bool moveNext() {
    if (_source.moveNext()) return true;
    final next = _next;
    if (next == null) return false;
    _next = null;
    _source = next.iterator;
    return _source.moveNext();
  }

  @override
  E get current => _source.current;
}

final class TakeIterable<E>(final Iterable<E> _source, final int _count)
    extends Iterable<E> {
  @override
  Iterator<E> get iterator => _TakeIterator(_source.iterator, _count);
  @override
  Iterable<E> take(int count) {
    RangeError.checkNotNegative(count, 'count');
    return count < _count ? TakeIterable(_source, count) : this;
  }
}

final class _TakeIterator<E>(final Iterator<E> _source, var int _left)
    implements Iterator<E> {
  @override
  bool moveNext() {
    if (_left > 0 && _source.moveNext()) {
      _left--;
      return true;
    }
    _left = -1;
    return false;
  }

  @override
  E get current => _left < 0 ? throw noElement() : _source.current;
}

final class TakeWhileIterable<E>(
  final Iterable<E> _source,
  final bool Function(E element) _test,
) extends Iterable<E> {
  @override
  Iterator<E> get iterator => _TakeWhileIterator(_source.iterator, _test);
}

final class _TakeWhileIterator<E>(
  final Iterator<E> _source,
  final bool Function(E element) _test,
) implements Iterator<E> {
  bool _isDone = false;

  @override
  bool moveNext() {
    if (_isDone) return false;
    if (_source.moveNext() && _test(_source.current)) return true;
    _isDone = true;
    return false;
  }

  @override
  E get current => _isDone ? throw noElement() : _source.current;
}

final class SkipIterable<E>(final Iterable<E> _source, final int _count)
    extends Iterable<E> {
  @override
  Iterator<E> get iterator => _SkipIterator(_source.iterator, _count);
  @override
  Iterable<E> skip(int count) => SkipIterable(
    _source,
    _count + RangeError.checkNotNegative(count, 'count'),
  );
}

final class _SkipIterator<E>(final Iterator<E> _source, var int _left)
    implements Iterator<E> {
  @override
  bool moveNext() {
    for (; _left > 0; _left--) {
      if (!_source.moveNext()) return false;
    }
    return _source.moveNext();
  }

  @override
  E get current => _source.current;
}

final class SkipWhileIterable<E>(
  final Iterable<E> _source,
  final bool Function(E element) _test,
) extends Iterable<E> {
  @override
  Iterator<E> get iterator => _SkipWhileIterator(_source.iterator, _test);
}

final class _SkipWhileIterator<E>(
  final Iterator<E> _source,
  final bool Function(E element) _test,
) implements Iterator<E> {
  bool _isSkipping = true;

  @override
  bool moveNext() {
    if (!_isSkipping) return _source.moveNext();
    _isSkipping = false;
    while (_source.moveNext()) {
      if (!_test(_source.current)) return true;
    }
    return false;
  }

  @override
  E get current => _source.current;
}

/// Pairs each element with its position.
final class IndexedIterable<E>(final Iterable<E> _source)
    extends Iterable<(int, E)> {
  @override
  Iterator<(int, E)> get iterator => _IndexedIterator(_source.iterator);
  @override
  int get length => _source.length;
  @override
  bool get isEmpty => _source.isEmpty;
  @override
  (int, E) elementAt(int index) => (index, _source.elementAt(index));
}

final class _IndexedIterator<E>(final Iterator<E> _source)
    implements Iterator<(int, E)> {
  int _index = -1;

  @override
  bool moveNext() {
    _index++;
    return _source.moveNext();
  }

  @override
  (int, E) get current => (_index, _source.current);
}
