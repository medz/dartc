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
  Iterator<T> get iterator => _MappedIterator<S, T>(_source, _convert);
  @override
  int get length => _source.length;
  @override
  bool get isEmpty => _source.isEmpty;
  @override
  T get last => _convert(_source.last);
  @override
  T elementAt(int index) => _convert(_source.elementAt(index));

  /// Does not convert the elements that are left out.
  @override
  Iterable<T> skip(int count) => MappedIterable(_source.skip(count), _convert);
}

final class _MappedIterator<S, T>(
  super.source,
  final T Function(S element) _convert,
) extends Walker<S> implements Iterator<T> {
  T? _current;

  @override
  bool moveNext() {
    if (!advance()) {
      _current = null;
      return false;
    }
    _current = _convert(found);
    return true;
  }

  @override
  T get current => _current as T;
}

final class WhereIterable<E>(
  final Iterable<E> _source,
  final bool Function(E element) _test,
) extends Iterable<E> implements Searched {
  @override
  Iterator<E> get iterator => _WhereIterator(_source, _test);
}

final class _WhereIterator<E>(
  super.source,
  final bool Function(E element) _test,
) extends Walker<E> implements Iterator<E> {
  @override
  bool moveNext() {
    while (advance()) {
      if (_test(found)) return true;
    }
    return false;
  }

  @override
  E get current => value;
}

final class WhereTypeIterable<T>(final Iterable<Object?> _source)
    extends Iterable<T>
    implements Searched {
  @override
  Iterator<T> get iterator => _WhereTypeIterator(_source);
}

final class _WhereTypeIterator<T>(super.source)
    extends Walker<Object?>
    implements Iterator<T> {
  @override
  bool moveNext() {
    while (advance()) {
      if (found is T) return true;
    }
    return false;
  }

  @override
  T get current => _value as T;
}

final class ExpandIterable<S, T>(
  final Iterable<S> _source,
  final Iterable<T> Function(S element) _expand,
) extends Iterable<T> implements Searched {
  @override
  Iterator<T> get iterator => _ExpandIterator(_source, _expand);
}

final class _ExpandIterator<S, T>(
  super.source,
  final Iterable<T> Function(S element) _expand,
) extends Walker<S> implements Iterator<T> {
  Iterator<T> _part = EmptyIterator<T>();

  @override
  bool moveNext() {
    while (!_part.moveNext()) {
      if (!advance()) return false;
      _part = _expand(found).iterator;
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
  Iterator<E> get iterator => _FollowedByIterator(_first, _second);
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

final class _FollowedByIterator<E>(super.source, var Iterable<E>? _next)
    extends Walker<E>
    implements Iterator<E> {
  @override
  bool moveNext() {
    if (advance()) return true;
    final next = _next;
    if (next == null) return false;
    _next = null;
    walk(next);
    return advance();
  }

  @override
  E get current => value;
}

final class TakeIterable<E>(final Iterable<E> _source, final int _count)
    extends Iterable<E> {
  @override
  Iterator<E> get iterator => _TakeIterator(_source, _count);
  @override
  Iterable<E> take(int count) {
    RangeError.checkNotNegative(count, 'count');
    return count < _count ? TakeIterable(_source, count) : this;
  }
}

final class _TakeIterator<E>(super.source, var int _left)
    extends Walker<E>
    implements Iterator<E> {
  @override
  bool moveNext() {
    if (_left > 0 && advance()) {
      _left--;
      return true;
    }
    _left = -1;
    return false;
  }

  @override
  E get current => _left < 0 ? throw noElement() : value;
}

final class TakeWhileIterable<E>(
  final Iterable<E> _source,
  final bool Function(E element) _test,
) extends Iterable<E> {
  @override
  Iterator<E> get iterator => _TakeWhileIterator(_source, _test);
}

final class _TakeWhileIterator<E>(
  super.source,
  final bool Function(E element) _test,
) extends Walker<E> implements Iterator<E> {
  bool _isDone = false;

  @override
  bool moveNext() {
    if (_isDone) return false;
    if (advance() && _test(found)) return true;
    _isDone = true;
    return false;
  }

  @override
  E get current => _isDone ? throw noElement() : value;
}

final class SkipIterable<E>(final Iterable<E> _source, final int _count)
    extends Iterable<E> {
  @override
  Iterator<E> get iterator => _SkipIterator(_source, _count);
  @override
  Iterable<E> skip(int count) =>
      SkipIterable(_source, countedFrom(_count, count));
}

final class _SkipIterator<E>(super.source, var int _left)
    extends Walker<E>
    implements Iterator<E> {
  @override
  bool moveNext() {
    final left = _left;
    if (left > 0) {
      _left = 0;
      pass(left);
    }
    return advance();
  }

  @override
  E get current => value;
}

final class SkipWhileIterable<E>(
  final Iterable<E> _source,
  final bool Function(E element) _test,
) extends Iterable<E> implements Searched {
  @override
  Iterator<E> get iterator => _SkipWhileIterator(_source, _test);
}

final class _SkipWhileIterator<E>(
  super.source,
  final bool Function(E element) _test,
) extends Walker<E> implements Iterator<E> {
  bool _isSkipping = true;

  @override
  bool moveNext() {
    if (!_isSkipping) return advance();
    _isSkipping = false;
    while (advance()) {
      if (!_test(found)) return true;
    }
    return false;
  }

  @override
  E get current => value;
}

/// Pairs each element with its position.
final class IndexedIterable<E>(final Iterable<E> _source)
    extends Iterable<(int, E)> {
  @override
  Iterator<(int, E)> get iterator => _IndexedIterator(_source);
  @override
  int get length => _source.length;
  @override
  bool get isEmpty => _source.isEmpty;
  @override
  (int, E) elementAt(int index) => (index, _source.elementAt(index));
}

final class _IndexedIterator<E>(super.source)
    extends Walker<E>
    implements Iterator<(int, E)> {
  int _index = -1;

  @override
  bool moveNext() {
    _index++;
    return advance();
  }

  @override
  (int, E) get current => (_index, value);
}
