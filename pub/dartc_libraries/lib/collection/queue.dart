part of 'collection.dart';

abstract interface class Queue<E> implements Iterable<E> {
  factory() = ListQueue<E>;
  factory from(Iterable elements) = ListQueue<E>.from;
  factory of(Iterable<E> elements) = ListQueue<E>.of;
  static Queue<T> castFrom<S, T>(Queue<S> source) =>
      _CastQueue<T>(source, (value) => value as S);
  @override
  Queue<R> cast<R>();
  E removeFirst();
  E removeLast();
  void addFirst(E value);
  void addLast(E value);
  void add(E value);
  bool remove(Object? value);
  void addAll(Iterable<E> iterable);
  void removeWhere(bool Function(E element) test);
  void retainWhere(bool Function(E element) test);
  void clear();
}

final class _CastQueue<T>(
  final Queue<Object?> _source,
  final Object? Function(Object? value) _checked,
) extends Iterable<T> implements Queue<T> {
  @override
  Iterator<T> get iterator => CastIterator<T>(_source.iterator);
  @override
  int get length => _source.length;
  @override
  bool get isEmpty => _source.isEmpty;
  @override
  bool contains(Object? element) => _source.contains(element);
  @override
  T get last => _source.last as T;
  @override
  void add(T value) => _source.add(_checked(value));
  @override
  void addFirst(T value) => _source.addFirst(_checked(value));
  @override
  void addLast(T value) => _source.addLast(_checked(value));
  @override
  void addAll(Iterable<T> iterable) => iterable.forEach(add);
  @override
  T removeFirst() => _source.removeFirst() as T;
  @override
  T removeLast() => _source.removeLast() as T;
  @override
  bool remove(Object? value) => _source.remove(value);
  @override
  void removeWhere(bool Function(T element) test) =>
      _source.removeWhere((element) => test(element as T));
  @override
  void retainWhere(bool Function(T element) test) =>
      _source.retainWhere((element) => test(element as T));
  @override
  void clear() => _source.clear();
  @override
  Queue<R> cast<R>() => _CastQueue<R>(_source, _checked);
}

/// A ring of slots whose number is a power of two.
final class ListQueue<E>([int? initialCapacity])
    extends IndexedView<E>
    implements Queue<E> {
  Storage<E> _slots;
  int _first = 0;
  int _length = 0;

  this
    : _slots = Storage<E>(
        initialCapacity == null || initialCapacity <= 8
            ? 8
            : 1 << (initialCapacity - 1).bitLength,
      );
  factory from(Iterable<dynamic> elements) {
    final queue = ListQueue<E>(isSized(elements) ? elements.length : null);
    for (final element in elements) {
      queue.addLast(element as E);
    }
    return queue;
  }
  factory of(Iterable<E> elements) => ListQueue<E>()..addAll(elements);

  int _slotOf(int index) => _first + index & _slots.length - 1;

  @override
  int get length => _length;
  @override
  E elementAt(int index) =>
      _slots[_slotOf(IndexError.check(index, _length, indexable: this))];

  /// Copies the elements in order to the start of [to].
  void _copyTo(Storage<E> to) {
    final toEnd = _slots.length - _first;
    if (_length <= toEnd) {
      to.copy(0, _slots, _first, _length);
    } else {
      to
        ..copy(0, _slots, _first, toEnd)
        ..copy(toEnd, _slots, 0, _length - toEnd);
    }
  }

  void _grow() {
    final slots = Storage<E>(2 * _slots.length);
    _copyTo(slots);
    _slots.release();
    _slots = slots;
    _first = 0;
  }

  @override
  void add(E value) => addLast(value);

  @override
  void addLast(E value) {
    if (_length == _slots.length) _grow();
    _slots[_slotOf(_length)] = value;
    _length++;
  }

  @override
  void addFirst(E value) {
    if (_length == _slots.length) _grow();
    _first = _slotOf(-1);
    _slots[_first] = value;
    _length++;
  }

  @override
  void addAll(Iterable<E> iterable) {
    // A queue that is added to itself has a length that grows.
    final elements = identical(iterable, this)
        ? iterable.toList(growable: false)
        : iterable;
    for (final element in elements) {
      addLast(element);
    }
  }

  E _take(int slot) {
    final element = _slots[slot];
    _slots.clear(slot, slot + 1);
    _length--;
    return element;
  }

  @override
  E removeFirst() {
    if (_length == 0) throw noElement();
    final slot = _first;
    _first = _slotOf(1);
    return _take(slot);
  }

  @override
  E removeLast() {
    if (_length == 0) throw noElement();
    return _take(_slotOf(_length - 1));
  }

  @override
  bool remove(Object? value) {
    for (var i = 0; i < _length; i++) {
      if (_slots[_slotOf(i)] == value) {
        _close(i, i + 1);
        return true;
      }
    }
    return false;
  }

  @override
  void removeWhere(bool Function(E element) test) =>
      retainWhere((element) => !test(element));

  @override
  void retainWhere(bool Function(E element) test) {
    final length = _length;
    var kept = 0;
    var next = 0;
    try {
      while (next < length) {
        final element = _slots[_slotOf(next)];
        final isKept = test(element);
        checkUnchanged(this, length);
        if (isKept) _slots[_slotOf(kept++)] = element;
        next++;
      }
    } finally {
      // A test that throws leaves what it did not decide.
      if (_length == length) _close(kept, next);
    }
  }

  /// Moves the elements from [end] on to [start].
  void _close(int start, int end) {
    final length = _length - (end - start);
    for (var i = start; i < length; i++) {
      _slots[_slotOf(i)] = _slots[_slotOf(i + end - start)];
    }
    while (_length > length) {
      _take(_slotOf(_length - 1));
    }
  }

  @override
  void clear() {
    _slots.clear(0, _slots.length);
    _first = 0;
    _length = 0;
  }

  @override
  Queue<R> cast<R>() => Queue.castFrom<E, R>(this);
  @override
  String toString() => Iterable.iterableToFullString(this, '{', '}');
}

/// A chain of entries, each of which holds one element.
final class DoubleLinkedQueue<E>() extends Iterable<E> implements Queue<E> {
  DoubleLinkedQueueEntry<E>? _first;
  DoubleLinkedQueueEntry<E>? _last;
  int _length = 0;

  /// Tells an iterator that the chain changed.
  int _changes = 0;

  factory from(Iterable<dynamic> elements) {
    final queue = DoubleLinkedQueue<E>();
    for (final element in elements) {
      queue.addLast(element as E);
    }
    return queue;
  }
  factory of(Iterable<E> elements) => DoubleLinkedQueue<E>()..addAll(elements);

  @override
  int get length => _length;
  @override
  bool get isEmpty => _length == 0;
  @override
  Iterator<E> get iterator => _EntryIterator<E>(this);

  @override
  void add(E value) => addLast(value);
  @override
  void addLast(E value) => _insert(_last, value, null);
  @override
  void addFirst(E value) => _insert(null, value, _first);
  @override
  void addAll(Iterable<E> iterable) {
    final elements = identical(iterable, this)
        ? iterable.toList(growable: false)
        : iterable;
    for (final element in elements) {
      addLast(element);
    }
  }

  void _insert(
    DoubleLinkedQueueEntry<E>? previous,
    E element,
    DoubleLinkedQueueEntry<E>? next,
  ) {
    final entry = DoubleLinkedQueueEntry<E>(element).._queue = this;
    entry._link(previous, next);
    if (previous == null) _first = entry;
    if (next == null) _last = entry;
    _length++;
    _changes++;
  }

  void _remove(DoubleLinkedQueueEntry<E> entry) {
    if (identical(entry, _first)) _first = entry._next;
    if (identical(entry, _last)) _last = entry._previous;
    _length--;
    _changes++;
  }

  @override
  E removeLast() => (_last ?? (throw noElement())).remove();
  @override
  E removeFirst() => (_first ?? (throw noElement())).remove();

  @override
  bool remove(Object? o) {
    for (var entry = _first; entry != null; entry = entry._next) {
      if (entry.element != o) continue;
      entry.remove();
      return true;
    }
    return false;
  }

  @override
  void removeWhere(bool Function(E element) test) {
    for (var entry = _first; entry != null;) {
      final isDoomed = test(entry.element);
      // An entry that the test removed no longer tells the next one.
      if (entry._queue == null) throw ConcurrentModificationError(this);
      final next = entry._next;
      if (isDoomed) entry.remove();
      entry = next;
    }
  }

  @override
  void retainWhere(bool Function(E element) test) =>
      removeWhere((element) => !test(element));

  @override
  void clear() {
    // An entry that a program holds is alone from now on.
    forEachEntry((entry) => entry.remove());
  }

  @override
  E get first => (_first ?? (throw noElement())).element;
  @override
  E get last => (_last ?? (throw noElement())).element;
  @override
  E get single => _length > 1 ? throw tooMany() : first;

  DoubleLinkedQueueEntry<E>? firstEntry() => _first;
  DoubleLinkedQueueEntry<E>? lastEntry() => _last;

  void forEachEntry(void Function(DoubleLinkedQueueEntry<E> element) action) {
    for (var entry = _first; entry != null;) {
      final next = entry._next;
      action(entry);
      entry = identical(entry._queue, this) ? entry._next : next;
    }
  }

  @override
  Queue<R> cast<R>() => Queue.castFrom<E, R>(this);
  @override
  String toString() => Iterable.iterableToFullString(this, '{', '}');
}

/// One element of a [DoubleLinkedQueue], through which it can be changed. An
/// entry that a program creates starts a chain without a queue.
class DoubleLinkedQueueEntry<E>(var E element) {
  DoubleLinkedQueue<E>? _queue;
  DoubleLinkedQueueEntry<E>? _previous;
  DoubleLinkedQueueEntry<E>? _next;

  void _link(
    DoubleLinkedQueueEntry<E>? previous,
    DoubleLinkedQueueEntry<E>? next,
  ) {
    _previous = previous;
    _next = next;
    previous?._next = this;
    next?._previous = this;
  }

  void append(E e) {
    final queue = _queue;
    if (queue != null) return queue._insert(this, e, _next);
    DoubleLinkedQueueEntry<E>(e)._link(this, _next);
  }

  void prepend(E e) {
    final queue = _queue;
    if (queue != null) return queue._insert(_previous, e, this);
    DoubleLinkedQueueEntry<E>(e)._link(_previous, this);
  }

  E remove() {
    _queue?._remove(this);
    _previous?._next = _next;
    _next?._previous = _previous;
    _queue = null;
    _previous = null;
    _next = null;
    return element;
  }

  DoubleLinkedQueueEntry<E>? previousEntry() => _previous;
  DoubleLinkedQueueEntry<E>? nextEntry() => _next;
}

final class _EntryIterator<E>(final DoubleLinkedQueue<E> _queue)
    implements Iterator<E> {
  final int _changes = _queue._changes;
  DoubleLinkedQueueEntry<E>? _next = _queue._first;
  E? _current;

  @override
  bool moveNext() {
    if (_queue._changes != _changes) throw ConcurrentModificationError(_queue);
    final entry = _next;
    _next = entry?._next;
    _current = entry?.element;
    return entry != null;
  }

  @override
  E get current => _current as E;
}
