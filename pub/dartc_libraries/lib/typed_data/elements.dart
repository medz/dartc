part of 'typed_data.dart';

/// A list of fixed-size elements over bytes.
abstract final class TypedDataList<E>() implements TypedData, List<E> {}

/// The list operations of a view whose elements have type [E] and whose own
/// type is [L].
///
/// Each list applies this mixin, so that its loops read and write its own
/// elements directly.
base mixin _Elements<E, L extends TypedDataList<E>> on _View, ListBase<E>
    implements TypedDataList<E> {
  /// The element at [index], which is in range.
  E _get(int index);

  void _put(int index, E value);

  /// A list of this type over [bytes].
  L _over(Bytes bytes, int offset, int length, int writable);

  /// Whether the bytes of the elements of [source] are what this list would
  /// store for them.
  bool _sameBytes(Object source);

  @override
  E operator [](int index) {
    if (index < 0 || index >= length) _badIndex(index, length, this);
    return _get(index);
  }

  @override
  void operator []=(int index, E value) {
    if (index < 0 || index >= _writable) _badWrite(index, this);
    _put(index, value);
  }

  L asUnmodifiableView() => _over(_bytes, offsetInBytes, length, -1);

  @override
  L sublist(int start, [int? end]) {
    final count = RangeError.checkValidRange(start, end, length) - start;
    final size = elementSizeInBytes;
    final copied = Bytes(count * size);
    copied.copy(0, _bytes, offsetInBytes + start * size, count * size);
    return _over(copied, 0, count, count);
  }

  @override
  bool get isEmpty => length == 0;

  @override
  bool get isNotEmpty => length != 0;

  @override
  Iterator<E> get iterator => _ElementIterator(this);

  @override
  void forEach(void Function(E element) action) {
    for (var i = 0; i < length; i++) {
      action(_get(i));
    }
  }

  @override
  bool contains(Object? element) {
    for (var i = 0; i < length; i++) {
      if (_get(i) == element) return true;
    }
    return false;
  }

  @override
  int indexOf(Object? element, [int start = 0]) {
    for (var i = start < 0 ? 0 : start; i < length; i++) {
      if (_get(i) == element) return i;
    }
    return -1;
  }

  @override
  int lastIndexOf(Object? element, [int? start]) {
    final last = start == null || start >= length ? length - 1 : start;
    for (var i = last; i >= 0; i--) {
      if (_get(i) == element) return i;
    }
    return -1;
  }

  @override
  void setRange(int start, int end, Iterable<E> iterable, [int skipCount = 0]) {
    if (_readOnly) _unmodifiable();
    final count = RangeError.checkValidRange(start, end, length) - start;
    RangeError.checkNotNegative(skipCount, 'skipCount');
    if (iterable is! List<E>) {
      _setIterated(start, count, iterable.skip(skipCount).iterator);
      return;
    }
    if (count > iterable.length - skipCount) _tooFew();
    if (_sameBytes(iterable)) {
      final source = iterable as _View;
      final size = elementSizeInBytes;
      _bytes.copy(
        offsetInBytes + start * size,
        source._bytes,
        source.offsetInBytes + skipCount * size,
        count * size,
      );
      return;
    }
    for (var i = 0; i < count; i++) {
      _put(start + i, iterable[skipCount + i]);
    }
  }

  void _setIterated(int start, int count, Iterator<E> source) {
    for (var i = 0; i < count; i++) {
      if (!source.moveNext()) _tooFew();
      _put(start + i, source.current);
    }
  }

  @override
  void setAll(int index, Iterable<E> iterable) {
    if (iterable is List<E>) {
      setRange(index, index + iterable.length, iterable);
      return;
    }
    RangeError.checkValueInInterval(index, 0, length, 'index');
    for (final value in iterable) {
      this[index++] = value;
    }
  }

  /// Writes the value into at most one page and copies that page from then on.
  @override
  void fillRange(int start, int end, [E? fillValue]) {
    if (_readOnly) _unmodifiable();
    RangeError.checkValidRange(start, end, length);
    final value = fillValue as E;
    final size = elementSizeInBytes;
    final first = math.min(end, start + 32);
    for (var i = start; i < first; i++) {
      _put(i, value);
    }
    final from = offsetInBytes + start * size;
    final bytes = (end - start) * size;
    var done = (first - start) * size;
    while (done < bytes) {
      final block = math.min(math.min(done, 4096), bytes - done);
      _bytes.copy(from + done, _bytes, from, block);
      done += block;
    }
  }

  @override
  int get length => _length;

  @override
  set length(int newLength) => _fixedLength();

  @override
  void add(E value) => _fixedLength();

  @override
  void addAll(Iterable<E> iterable) => _fixedLength();

  @override
  void insert(int index, E element) => _fixedLength();

  @override
  void insertAll(int index, Iterable<E> iterable) => _fixedLength();

  @override
  bool remove(Object? value) => _fixedLength();

  @override
  E removeAt(int index) => _fixedLength();

  @override
  E removeLast() => _fixedLength();

  @override
  void removeRange(int start, int end) => _fixedLength();

  @override
  void removeWhere(bool Function(E element) test) => _fixedLength();

  @override
  void retainWhere(bool Function(E element) test) => _fixedLength();

  @override
  void replaceRange(int start, int end, Iterable<E> replacements) =>
      _fixedLength();

  @override
  void clear() => _fixedLength();
}

Never _tooFew() => throw StateError('Too few elements');

final class _ElementIterator<E>(final _Elements<E, TypedDataList<E>> _list)
    implements Iterator<E> {
  var _next = 0;

  @override
  E get current => _list[_next - 1];

  @override
  bool moveNext() {
    if (_next >= _list.length) return false;
    _next++;
    return true;
  }
}
