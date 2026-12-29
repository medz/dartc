part of 'core.dart';

/// Elements in order, found by their index. Every list that the language or a
/// constructor here creates is a [_List].
abstract interface class List<E> implements Iterable<E> {
  factory List.filled(int length, E fill, {bool growable = false}) {
    final slots = Storage<E>(RangeError.checkNotNegative(length, 'length'));
    if (fill != null) {
      for (var i = 0; i < length; i++) {
        slots[i] = fill;
      }
    }
    return _List<E>._sized(slots, length, growable);
  }

  factory List.empty({bool growable = false}) =>
      _List<E>._sized(Storage<E>.empty(), 0, growable);

  factory List.from(Iterable<Object?> elements, {bool growable = true}) =>
      elements is Iterable<E>
      ? List<E>.of(elements, growable: growable)
      : List<E>.of(CastIterable<E>(elements), growable: growable);

  factory List.of(Iterable<E> elements, {bool growable = true}) {
    if (elements is _List<E>) {
      final length = elements._length;
      final slots = Storage<E>.of(elements._slots, 0, length);
      return _List<E>._sized(slots, length, growable);
    }
    final list = _GrowableList<E>(Storage<E>.empty(), 0)..addAll(elements);
    return growable ? list : _FixedList<E>(list._slots, list._length);
  }

  factory List.generate(
    int length,
    E Function(int index) generator, {
    bool growable = true,
  }) {
    final slots = Storage<E>(RangeError.checkNotNegative(length, 'length'));
    for (var i = 0; i < length; i++) {
      slots[i] = generator(i);
    }
    return _List<E>._sized(slots, length, growable);
  }

  factory List.unmodifiable(Iterable elements) =>
      _UnmodifiableList<E>._over(List<E>.from(elements, growable: false));

  factory List.unmodifiableOf(Iterable<E> elements) =>
      _UnmodifiableList<E>._over(List<E>.of(elements, growable: false));

  static List<T> castFrom<S, T>(List<S> source) => CastList<S, T>(source);

  static void copyRange<T>(
    List<T> target,
    int at,
    List<T> source, [
    int? start,
    int? end,
  ]) {
    final from = start ?? 0;
    final to = RangeError.checkValidRange(from, end, source.length);
    if (at < 0 || at + (to - from) > target.length) {
      throw ArgumentError.value(target, 'target', 'No room at $at');
    }
    final takes = target is _List<T>
        ? target._takes(source)
        : target is TypedData && source is TypedData;
    if (takes) return target.setRange(at, at + (to - from), source, from);
    // Only the elements have to be of the type that the target has for them.
    if (from < at) {
      for (var i = to - from - 1; i >= 0; i--) {
        target[at + i] = source[from + i];
      }
    } else {
      for (var i = 0; i < to - from; i++) {
        target[at + i] = source[from + i];
      }
    }
  }

  static void writeIterable<T>(List<T> target, int at, Iterable<T> source) {
    RangeError.checkValueInInterval(at, 0, target.length, 'at');
    var index = at;
    for (final element in source) {
      IndexError.check(index, target.length, indexable: target);
      target[index++] = element;
    }
  }

  List<R> cast<R>();
  E operator [](int index);
  void operator []=(int index, E value);
  void set first(E value);
  void set last(E value);
  int get length;
  set length(int newLength);
  void add(E value);
  void addAll(Iterable<E> iterable);
  Iterable<E> get reversed;
  void sort([int Function(E a, E b)? compare]);
  void shuffle([Random? random]);
  int indexOf(E element, [int start = 0]);
  int indexWhere(bool Function(E element) test, [int start = 0]);
  int lastIndexWhere(bool Function(E element) test, [int? start]);
  int lastIndexOf(E element, [int? start]);
  void clear();
  void insert(int index, E element);
  void insertAll(int index, Iterable<E> iterable);
  void setAll(int index, Iterable<E> iterable);
  bool remove(Object? value);
  E removeAt(int index);
  E removeLast();
  void removeWhere(bool Function(E element) test);
  void retainWhere(bool Function(E element) test);
  List<E> operator +(List<E> other);
  List<E> sublist(int start, [int? end]);
  Iterable<E> getRange(int start, int end);
  void setRange(int start, int end, Iterable<E> iterable, [int skipCount = 0]);
  void removeRange(int start, int end);
  void fillRange(int start, int end, [E? fillValue]);
  void replaceRange(int start, int end, Iterable<E> replacements);
  Map<int, E> asMap();
  bool operator ==(Object other);
}

/// What a constant [table] holds at [index], which is inside it.
E _entryOf<E>(List<E> table, int index) => (table as _List<E>)._slots[index];

/// A list over one storage, of which it uses the first [_length] slots. Reads
/// are the same for every subclass, so a call to one needs no dispatch.
abstract final class _List<E> extends ListBase<E> implements List<E> {
  Storage<E> _slots;
  int _length;

  _List(this._slots, this._length);

  factory _List._sized(Storage<E> slots, int length, bool isGrowable) =>
      isGrowable
      ? _GrowableList<E>(slots, length)
      : _FixedList<E>(slots, length);

  int get length => _length;

  /// Whether [other] holds nothing that this could not.
  bool _takes(List<Object?> other) => other is List<E>;

  E operator [](int index) {
    if (!isIndex(index, _length)) throw _outOfRange(index);
    return _slots[index];
  }

  bool get isEmpty => _length == 0;

  bool get isNotEmpty => _length != 0;

  E get last => _length == 0 ? throw noElement() : _slots[_length - 1];

  void forEach(void Function(E element) action) {
    final length = _length;
    for (var i = 0; i < length; i++) {
      action(_slots[i]);
      if (_length != length) throwChanged(this);
    }
  }

  // What ListBase would read with two calls for each element.
  @override
  bool contains(Object? element) {
    if (holdsObjects<E>()) return _placeOf(element, 0, mayChange: false) >= 0;
    final length = _length;
    for (var i = 0; i < length; i++) {
      if (_slots[i] == element) return true;
      if (_length != length) throwChanged(this);
    }
    return false;
  }

  @override
  bool every(bool Function(E element) test) {
    final length = _length;
    for (var i = 0; i < length; i++) {
      if (!test(_slots[i])) return false;
      if (_length != length) throwChanged(this);
    }
    return true;
  }

  @override
  int indexOf(Object? element, [int start = 0]) {
    var i = start < 0 ? 0 : start;
    if (holdsObjects<E>()) return _placeOf(element, i, mayChange: true);
    for (; i < _length; i++) {
      if (_slots[i] == element) return i;
    }
    return -1;
  }

  /// The first place from [i] on where [element] is among objects, or -1. An
  /// equality that changes the length is an error unless the list [mayChange].
  int _placeOf(Object? element, int i, {required bool mayChange}) {
    final length = _length;
    if (element is String) {
      final bytes = textBytes(element);
      for (; i < _length; i++) {
        final own = _slots[i];
        if (own is String
            ? textBytes(own) == bytes && own == element
            : own == element) {
          return i;
        }
        if (!mayChange && _length != length) throwChanged(this);
      }
      return -1;
    }
    for (; i < _length; i++) {
      var own = _slots[i];
      // Most objects have the equality of Object, and the next one is mostly of
      // the same class. Nothing has to be called to compare those.
      final kind = classOf(own);
      if (comparesByIdentity(kind)) {
        do {
          if (areSame(own, element)) return i;
          if (++i >= _length) return -1;
          own = _slots[i];
        } while (classOf(own) == kind);
      }
      if (own == element) return i;
      if (!mayChange && _length != length) throwChanged(this);
    }
    return -1;
  }

  @override
  int indexWhere(bool Function(E element) test, [int start = 0]) {
    for (var i = start < 0 ? 0 : start; i < _length; i++) {
      if (test(_slots[i])) return i;
    }
    return -1;
  }

  /// The element at an [index] that is in range, as only the list itself knows
  /// how it holds one.
  E _at(int index) => _slots[index];

  void operator []=(int index, E value) {
    if (!isIndex(index, _length)) throw _outOfRange(index);
    _slots[index] = value;
  }

  IndexError _outOfRange(int index) =>
      IndexError.withLength(index, _length, indexable: this, name: 'index');

  E elementAt(int index) => this[index];

  Iterator<E> get iterator => _ListIterator<E>(this);

  /// Elements that are in a [_List] move as a block.
  void setRange(int start, int end, Iterable<E> iterable, [int skipCount = 0]) {
    RangeError.checkValidRange(start, end, _length);
    RangeError.checkNotNegative(skipCount, 'skipCount');
    final count = end - start;
    if (count == 0) return;
    if (iterable is! List<E>) {
      final rest = List<E>.of(iterable.skip(skipCount));
      return setRange(start, end, rest);
    }
    if (iterable.length - skipCount < count)
      throw StateError('Too few elements');
    if (iterable is _List<E>) {
      return _slots.copy(start, iterable._slots, skipCount, count);
    }
    // A view of this list can overlap with the range too.
    final step = skipCount < start ? -1 : 1;
    var i = step < 0 ? count - 1 : 0;
    for (var left = count; left > 0; left--, i += step) {
      this[start + i] = iterable[skipCount + i];
    }
  }

  List<E> sublist(int start, [int? end]) {
    final count = RangeError.checkValidRange(start, end, _length) - start;
    return _GrowableList<E>(Storage<E>.of(_slots, start, count), count);
  }

  List<E> operator +(List<E> other) =>
      _GrowableList<E>(Storage<E>(_length + other.length), 0)
        ..addAll(this)
        ..addAll(other);

  void sort([int Function(E a, E b)? compare]) {
    if (compare != null) return sortSlots(_slots, _length, compare);
    sortNaturally(_slots, _length);
  }
}

/// What `[]` creates. It grows by doubling, so an append takes constant time
/// on average.
final class _GrowableList<E> extends _List<E> {
  _GrowableList(super._slots, super._length);

  set length(int newLength) {
    RangeError.checkNotNegative(newLength, 'length');
    if (newLength > _length) {
      // Fails if the new elements cannot be null.
      null as E;
      _reserve(newLength);
    } else {
      _slots.clear(newLength, _length);
    }
    _length = newLength;
  }

  void _reserve(int capacity) {
    final old = _slots.length;
    if (capacity <= old) return;
    final doubled = 2 * old + 2;
    final room = capacity > doubled ? capacity : doubled;
    // An empty storage has nothing to move or to give back.
    _slots = old == 0
        ? Storage<E>(room)
        : _slots.grow(room, _length, unfinishedSorts == 0);
  }

  void add(E value) {
    final length = _length;
    if (length == _slots.length) {
      rare();
      _reserve(length + 1);
    }
    _slots[length] = value;
    _length = length + 1;
  }

  void addAll(Iterable<E> iterable) {
    if (iterable is _List<E>) {
      final start = _length;
      final count = iterable._length;
      _reserve(start + count);
      _slots.copy(start, iterable._slots, 0, count);
      _length = start + count;
      return;
    }
    if (isSized(iterable)) _reserve(_length + iterable.length);
    for (final element in iterable) {
      final length = _length;
      add(element);
      // An iterable over this list may see the change before it ends.
      if (_length != length + 1) throw ConcurrentModificationError(this);
    }
  }

  void insert(int index, E element) {
    RangeError.checkValueInInterval(index, 0, _length, 'index');
    _open(index, 1);
    _slots[index] = element;
  }

  void insertAll(int index, Iterable<E> iterable) =>
      replaceRange(index, index, iterable);

  /// Moves the elements from [index] on by [count] slots.
  void _open(int index, int count) {
    _reserve(_length + count);
    _slots.copy(index + count, _slots, index, _length - index);
    _length += count;
  }

  /// Moves the elements from [end] on to [start].
  void _close(int start, int end) {
    final length = _length - (end - start);
    _slots.copy(start, _slots, end, _length - end);
    _slots.clear(length, _length);
    _length = length;
  }

  void replaceRange(int start, int end, Iterable<E> newContents) {
    RangeError.checkValidRange(start, end, _length);
    // The new elements may come from this list, so they are read first.
    final added = newContents is _List<E> && !identical(newContents, this)
        ? newContents
        : List<E>.of(newContents) as _List<E>;
    final count = added._length;
    final after = start + count;
    if (after > end) _open(end, after - end);
    if (after < end) _close(after, end);
    _slots.copy(start, added._slots, 0, count);
  }

  E removeAt(int index) {
    final element = this[index];
    _close(index, index + 1);
    return element;
  }

  E removeLast() {
    final last = _length - 1;
    if (last < 0) throw _outOfRange(last);
    final element = _slots[last];
    _slots.clear(last, last + 1);
    _length = last;
    return element;
  }

  void removeRange(int start, int end) {
    RangeError.checkValidRange(start, end, _length);
    if (start < end) _close(start, end);
  }

  void clear() {
    _slots.clear(0, _length);
    _length = 0;
  }
}

final class _FixedList<E> extends _List<E> with FixedLength<E> {
  _FixedList(super._slots, super._length);
}

/// A constant list, or one that [List.unmodifiable] creates.
final class _UnmodifiableList<E> extends _List<E>
    with FixedLength<E>, UnmodifiableElements<E> {
  _UnmodifiableList(super._slots, super._length);

  /// The elements of [list], which nothing else has.
  factory _UnmodifiableList._over(List<E> list) {
    final own = known<_List<E>>(list);
    return _UnmodifiableList<E>(own._slots, own._length);
  }
}

/// What a list literal begins with in code that all types share, where only a
/// call tells the class of the list.
List<E> _emptyList<E>() => [];

/// How much room a list literal makes for [elements] before it adds them.
int _countOf(Iterable<Object?> elements) =>
    elements is _List<Object?> ? elements._length : 0;

/// Makes room in [list] for one more element for each of [elements].
void _makeRoom<E>(_GrowableList<E> list, Iterable<Object?> elements) =>
    list._reserve(list._length + _countOf(elements));

/// What a loop over [elements] goes through: an iterator and -1, or a list in
/// its place and the length.
(Iterator<E>, int) _startWalk<E>(Iterable<E> elements) => elements is _List<E>
    ? (known<Iterator<E>>(elements), elements._length)
    : (elements.iterator, -1);

/// The index after [index] in a loop over [list], which had [length] elements at
/// its start, or zero at the end.
int _indexAfter(_List<Object?> list, int length, int index) {
  if (list._length != length) throwChanged(list);
  return index < length ? index + 1 : 0;
}

/// The element of [list] at an [index] that is in range.
E _slotOf<E>(_List<E> list, int index) {
  if (isOwn<_List<E>>(list)) return own<_List<E>>(list)._slots[index];
  rare();
  return list._at(index);
}

/// The next element of a list after the first [index] ones, and how many there
/// are with it, or zero where [_restOf] tells what is next.
(int, E?) _nextIn<E>(Iterator<E> walked, int length, int index) {
  if (index < length) {
    final list = known<_List<E>>(walked);
    if (list._length == length) return (index + 1, _slotOf<E>(list, index));
  }
  return (0, null);
}

/// The element of a list that has [left] ones with it, and [left], or zero where
/// it is no list, has another length or none is left.
(int, E?) _priorIn<E>(Iterator<E> walked, int length, int left) {
  if (left > 0 && left <= length) {
    final list = known<_List<E>>(walked);
    if (list._length == length) return (left, _slotOf<E>(list, left - 1));
  }
  return (0, null);
}

/// The next element of a loop after the first [index] ones, and how many there
/// are with it, or zero at the end. An iterator does not count them.
(int, E?) _nextOf<E>(Iterator<E> walked, int length, int index) {
  if (index < length) {
    final list = known<_List<E>>(walked);
    if (list._length == length) {
      final next = index + 1;
      // As [_slotOf]. A call of that needs a frame here, for every element.
      if (isOwn<_List<E>>(list)) {
        return (next, own<_List<E>>(list)._slots[index]);
      }
      rare();
      return (next, list._at(index));
    }
  }
  return _restOf<E>(walked, length);
}

/// As [_nextOf], but an iterator counts its elements too.
(int, E?) _nextCounted<E>(Iterator<E> walked, int length, int index) {
  final (more, value) = _nextOf<E>(walked, length, index);
  return (_countAfter(index, more), value);
}

/// One more than [index], or zero if [more] is.
int _countAfter(int index, int more) => more == 0 ? 0 : index + 1;

/// What [_nextOf] gives for an iterator, or past the end of a list whose length
/// was [length].
(int, E?) _restOf<E>(Iterator<E> walked, int length) {
  if (length < 0) return walked.moveNext() ? (1, walked.current) : (0, null);
  final list = known<_List<E>>(walked);
  if (list._length != length) throwChanged(list);
  return (0, null);
}

/// Goes through a list and fails if its length changes.
final class _ListIterator<E>(final _List<E> _list) implements Iterator<E> {
  final int _length = _list._length;
  int _next = 0;
  E? _current;

  bool moveNext() {
    final length = _length;
    if (_list._length != length) throwChanged(_list);
    final index = _next;
    if (index == length) {
      _current = null;
      return false;
    }
    _next = index + 1;
    _current = own<_List<E>>(_list)._slots[index];
    return true;
  }

  E get current => _current as E;
}
