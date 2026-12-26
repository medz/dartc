part of 'collection.dart';

/// A [List] over `length`, `[]`, `[]=` and, if it can grow, `length=` and
/// `add`, which a subclass gives. The `add` here needs a nullable [E].
abstract mixin class const ListBase<E>() implements List<E> {
  /// Handles a list that holds itself.
  static String listToString(List<Object?> list) => listText(list);

  @override
  Iterator<E> get iterator => IndexedIterator<E>(this);
  @override
  E elementAt(int index) => this[index];
  @override
  bool get isEmpty => length == 0;
  @override
  bool get isNotEmpty => length != 0;

  @override
  E get first => isEmpty ? throw noElement() : this[0];
  @override
  set first(E value) {
    if (isEmpty) throw noElement();
    this[0] = value;
  }

  @override
  E get last => isEmpty ? throw noElement() : this[length - 1];
  @override
  set last(E value) {
    if (isEmpty) throw noElement();
    this[length - 1] = value;
  }

  @override
  E get single => switch (length) {
    1 => this[0],
    0 => throw noElement(),
    _ => throw tooMany(),
  };

  /// Whether [visit] returned true for an element. It is called in order until
  /// then, and must not change the length.
  bool _anyElement(bool Function(E element) visit) {
    final length = this.length;
    for (var i = 0; i < length; i++) {
      if (visit(this[i])) return true;
      if (this.length != length) throwChanged(this);
    }
    return false;
  }

  @override
  void forEach(void Function(E element) action) {
    final length = this.length;
    for (var i = 0; i < length; i++) {
      action(this[i]);
      if (this.length != length) throwChanged(this);
    }
  }

  @override
  bool contains(Object? element) => _anyElement((own) => own == element);
  @override
  bool any(bool Function(E element) test) => _anyElement(test);
  @override
  bool every(bool Function(E element) test) =>
      !_anyElement((element) => !test(element));

  @override
  E firstWhere(bool Function(E element) test, {E Function()? orElse}) {
    final length = this.length;
    for (var i = 0; i < length; i++) {
      final element = this[i];
      if (test(element)) return element;
      if (this.length != length) throwChanged(this);
    }
    return orElse == null ? throw noElement() : orElse();
  }

  @override
  E lastWhere(bool Function(E element) test, {E Function()? orElse}) =>
      lastWhereOf(this, test, orElse);

  @override
  E singleWhere(bool Function(E element) test, {E Function()? orElse}) =>
      where(test).singleWhere((_) => true, orElse: orElse);

  @override
  E reduce(E Function(E previousValue, E element) combine) {
    final length = this.length;
    if (length == 0) throw noElement();
    var value = this[0];
    for (var i = 1; i < length; i++) {
      value = combine(value, this[i]);
      if (this.length != length) throwChanged(this);
    }
    return value;
  }

  @override
  T fold<T>(T initialValue, T Function(T previousValue, E element) combine) {
    final length = this.length;
    var value = initialValue;
    for (var i = 0; i < length; i++) {
      value = combine(value, this[i]);
      if (this.length != length) throwChanged(this);
    }
    return value;
  }

  @override
  String join([String separator = '']) {
    final length = this.length;
    if (length == 0) return '';
    final out = StringBuffer(this[0].toString());
    for (var i = 1; i < length; i++) {
      if (this.length != length) throwChanged(this);
      out
        ..write(separator)
        ..write(this[i]);
    }
    return out.toString();
  }

  @override
  Iterable<E> followedBy(Iterable<E> other) =>
      FollowedByIterable<E>(this, other);
  @override
  Iterable<E> where(bool Function(E element) test) =>
      WhereIterable<E>(this, test);
  @override
  Iterable<T> whereType<T>() => WhereTypeIterable<T>(this);
  @override
  Iterable<T> map<T>(T Function(E element) f) => MappedIterable<E, T>(this, f);
  @override
  Iterable<T> expand<T>(Iterable<T> Function(E element) f) =>
      ExpandIterable<E, T>(this, f);
  @override
  Iterable<E> skip(int count) => IndexedRange<E>.skip(this, count);
  @override
  Iterable<E> skipWhile(bool Function(E element) test) =>
      SkipWhileIterable<E>(this, test);
  @override
  Iterable<E> take(int count) => IndexedRange<E>.take(this, count);
  @override
  Iterable<E> takeWhile(bool Function(E element) test) =>
      TakeWhileIterable<E>(this, test);
  @override
  Iterable<E> get reversed => ReversedView<E>(this);
  @override
  Iterable<E> getRange(int start, int end) {
    RangeError.checkValidRange(start, end, length);
    return IndexedRange<E>(this, start, end);
  }

  @override
  List<R> cast<R>() => CastList<E, R>(this);
  @override
  Map<int, E> asMap() => ListAsMap<E>(this);
  @override
  List<E> toList({bool growable = true}) =>
      List<E>.of(this, growable: growable);
  @override
  Set<E> toSet() => Set<E>.of(this);

  @override
  List<E> operator +(List<E> other) => List<E>.of(this)..addAll(other);

  @override
  List<E> sublist(int start, [int? end]) =>
      List<E>.of(getRange(start, end ?? length));

  @override
  int indexOf(Object? element, [int start = 0]) =>
      indexWhere((own) => own == element, start);

  @override
  int indexWhere(bool Function(E element) test, [int start = 0]) {
    for (var i = start < 0 ? 0 : start; i < length; i++) {
      if (test(this[i])) return i;
    }
    return -1;
  }

  @override
  int lastIndexOf(Object? element, [int? start]) =>
      lastIndexWhere((own) => own == element, start);

  @override
  int lastIndexWhere(bool Function(E element) test, [int? start]) {
    final last = length - 1;
    for (var i = start == null || start > last ? last : start; i >= 0; i--) {
      if (test(this[i])) return i;
    }
    return -1;
  }

  @override
  void add(E element) {
    final at = length;
    length = at + 1;
    this[at] = element;
  }

  @override
  void addAll(Iterable<E> iterable) {
    var length = this.length;
    for (final element in iterable) {
      add(element);
      if (this.length != ++length) throwChanged(this);
    }
  }

  @override
  bool remove(Object? element) {
    final index = indexOf(element);
    if (index < 0) return false;
    _close(index, index + 1);
    return true;
  }

  @override
  E removeAt(int index) {
    final element = this[index];
    _close(index, index + 1);
    return element;
  }

  @override
  E removeLast() {
    if (isEmpty) throw noElement();
    final element = this[length - 1];
    length--;
    return element;
  }

  @override
  void removeRange(int start, int end) {
    RangeError.checkValidRange(start, end, length);
    if (start < end) _close(start, end);
  }

  /// Moves the elements from [end] on to [start].
  void _close(int start, int end) {
    final length = this.length;
    for (var i = end; i < length; i++) {
      this[start + i - end] = this[i];
    }
    this.length = length - (end - start);
  }

  @override
  void removeWhere(bool Function(E element) test) =>
      retainWhere((element) => !test(element));

  @override
  void retainWhere(bool Function(E element) test) {
    final length = this.length;
    var kept = 0;
    for (var i = 0; i < length; i++) {
      final element = this[i];
      final isKept = test(element);
      if (this.length != length) throwChanged(this);
      if (!isKept) continue;
      if (kept < i) this[kept] = element;
      kept++;
    }
    if (kept < length) this.length = kept;
  }

  @override
  void clear() => length = 0;

  @override
  void insert(int index, E element) {
    RangeError.checkValueInInterval(index, 0, length, 'index');
    // The last element has a value of [E], which `length=` may not have.
    add(element);
    for (var i = length - 1; i > index; i--) {
      this[i] = this[i - 1];
    }
    this[index] = element;
  }

  @override
  void insertAll(int index, Iterable<E> iterable) =>
      replaceRange(index, index, iterable);

  @override
  void replaceRange(int start, int end, Iterable<E> newContents) {
    RangeError.checkValidRange(start, end, length);
    final rest = List<E>.of(getRange(end, length));
    final added = List<E>.of(newContents);
    length = start;
    addAll(added);
    addAll(rest);
  }

  @override
  void setAll(int index, Iterable<E> iterable) {
    final source = iterable is List<E>
        ? iterable
        : iterable.toList(growable: false);
    setRange(index, index + source.length, source);
  }

  @override
  void setRange(int start, int end, Iterable<E> iterable, [int skipCount = 0]) {
    final count = RangeError.checkValidRange(start, end, length) - start;
    RangeError.checkNotNegative(skipCount, 'skipCount');
    if (count == 0) return;
    final source = iterable is List<E>
        ? iterable
        : List<E>.of(iterable.skip(skipCount), growable: false);
    final from = identical(source, iterable) ? skipCount : 0;
    if (source.length - from < count) throw StateError('Too few elements');
    // [source] can be this list, so an element is read before it is replaced.
    final step = from < start ? -1 : 1;
    var i = step < 0 ? count - 1 : 0;
    for (var left = count; left > 0; left--, i += step) {
      this[start + i] = source[from + i];
    }
  }

  @override
  void fillRange(int start, int end, [E? fill]) {
    RangeError.checkValidRange(start, end, length);
    if (start == end) return;
    final value = fill as E;
    for (var i = start; i < end; i++) {
      this[i] = value;
    }
  }

  @override
  void sort([int Function(E a, E b)? compare]) {
    final sorted = List<E>.of(this, growable: false)..sort(compare);
    for (var i = 0; i < sorted.length; i++) {
      this[i] = sorted[i];
    }
  }

  @override
  void shuffle([Random? random]) {
    final source = random ?? Random();
    for (var left = length; left > 1; left--) {
      final chosen = source.nextInt(left);
      final element = this[left - 1];
      this[left - 1] = this[chosen];
      this[chosen] = element;
    }
  }

  @override
  String toString() => listToString(this);
}

typedef ListMixin<E> = ListBase<E>;
