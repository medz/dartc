import 'dart:_heap/objects.dart'
    show lengthOf, loadReference, newArray, storeReference;

/// Throws for an [index] that is negative or not below [length].
Never _throwOutside(int index, int length, String name) =>
    throw RangeError.range(index, 0, length - 1, name);

@patch
class _Array<E> {
  @patch
  E operator [](int index) {
    if (index < 0 || index >= lengthOf(this)) {
      _throwOutside(index, lengthOf(this), 'length');
    }
    return unsafeCast<E>(loadReference(this, index));
  }

  @patch
  int get length => lengthOf(this);

  @patch
  _List _sliceInternal(int start, int count, bool needsTypeArgument) {
    final result = needsTypeArgument ? _List<E>(count) : _List(count);
    for (var i = 0; i < count; i++) {
      storeReference(result, i, loadReference(this, start + i));
    }
    return result;
  }

  void _set(int index, Object? value) {
    if (index < 0 || index >= lengthOf(this)) {
      _throwOutside(index, lengthOf(this), 'index');
    }
    storeReference(this, index, value);
  }
}

@patch
@pragma('dartc:elements', 'references')
@pragma('dartc:role', 'list')
class _List<E> {
  static const _maxLength = 576460752303423487;

  @patch
  factory _List(length) {
    final int count = length;
    if (count < 0) throw RangeError.range(count, 0, _maxLength, 'length');
    if (count > _maxLength) throw const OutOfMemoryError();
    return newArray<_List<E>>(count);
  }

  @patch
  void operator []=(int index, E value) => _set(index, value);

  @patch
  void _setIndexed(int index, E value) => _set(index, value);
}

@patch
@pragma('dartc:elements', 'references')
@pragma('dartc:role', 'constantList')
class _ImmutableList<E> {
  @patch
  factory _ImmutableList._from(List from, int offset, int length) {
    final result = newArray<_ImmutableList<E>>(length);
    for (var i = 0; i < length; i++) {
      storeReference(result, i, from[offset + i]);
    }
    return result;
  }
}

@patch
@pragma('dartc:role', 'growableList')
class _GrowableList<T> {
  _List _data;
  int _length = 0;

  _GrowableList._of(this._data);

  @patch
  factory _GrowableList._withData(_List data) => _GrowableList<T>._of(data);

  @patch
  int get _capacity => lengthOf(_data);

  @patch
  int get length => _length;

  @patch
  void _setLength(int new_length) {
    _length = new_length;
  }

  @patch
  void _setData(_List array) {
    _data = array;
  }

  @patch
  T operator [](int index) {
    if (index < 0 || index >= _length) _throwOutside(index, _length, 'length');
    return unsafeCast<T>(loadReference(_data, index));
  }

  /// The data has room for the new element once it has grown.
  @patch
  void add(T value) {
    final length = _length;
    if (length == lengthOf(_data)) _growToNextCapacity();
    _length = length + 1;
    storeReference(_data, length, value);
  }

  @patch
  void _setIndexed(int index, Object? value) {
    if (index < 0 || index >= _length) {
      _throwOutside(index, _length, 'index');
    }
    storeReference(_data, index, value);
  }

  static final _List _noElements = _List(0);

  @patch
  static _List get _emptyList => _noElements;
}

/// A growable list backed by [data], or an empty one if no elements were given.
List<T> _listOf<T>(_List? data) {
  if (data == null) return _GrowableList<T>.empty();
  return _GrowableList<T>._withData(data).._setLength(data.length);
}

/// Adds [value], which is of the right type.
void _addElement(_GrowableList list, Object? value) {
  final length = list.length;
  if (length == list._capacity) list._growToNextCapacity();
  list._setLength(length + 1);
  storeReference(list._data, length, value);
}

void _addAllToList(List list, Iterable values) {
  list.addAll(values);
}

Map<K, V> _newMap<K, V>() => LinkedHashMap<K, V>();
Set<E> _newSet<E>() => LinkedHashSet<E>();

void _addToMap(Map map, Object? key, Object? value) {
  map[key] = value;
}

void _addToSet(Set set, Object? value) {
  set.add(value);
}

void _addAllToMap(Map map, Map values) {
  map.addAll(values);
}

void _addAllToSet(Set set, Iterable values) {
  set.addAll(values);
}

Iterable<MapEntry> _entriesOf(Map map) => map.entries;
Object? _keyOf(MapEntry entry) => entry.key;
Object? _valueOf(MapEntry entry) => entry.value;
