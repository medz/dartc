part of 'ffi.dart';

/// An array inside a struct or union.
final class Array<T extends NativeType>._(
  super._bytes,
  super._offset,
  final int _length,
  final int _limit,
  final int _stride,
  final _Rows? _inner,
) extends _Compound {
  /// [_length] elements from an offset on, of which the program may use those
  /// before [_limit]: more if only it knows the length. If they are arrays, [_inner] tells of
  /// their elements, and they take [_stride] bytes each.
  this;

  const factory(
    int dimension1, [
    int dimension2,
    int dimension3,
    int dimension4,
    int dimension5,
  ]) = _ArraySize<T>;

  const factory multi(List<int> dimensions) = _ArraySize<T>.multi;

  const factory variable([
    int dimension2,
    int dimension3,
    int dimension4,
    int dimension5,
  ]) = _ArraySize<T>.variable;

  const factory variableWithVariableDimension([
    int dimension1,
    int dimension2,
    int dimension3,
    int dimension4,
    int dimension5,
  ]) = _ArraySize<T>.variableWithVariableDimension;

  const factory variableMulti(List<int> dimensions, {int variableDimension}) =
      _ArraySize<T>.variableMulti;
}

extension _Elements<T extends NativeType> on Array<T> {
  /// Where the element [index] of [size] bytes starts in [_bytes].
  int _at(int index, int size) {
    if (index < 0 || index >= _limit) {
      throw IndexError.withLength(index, _length, indexable: this);
    }
    return _offset + index * size;
  }
}

/// How many elements the arrays in an array have. The compiler creates these.
final class const _Rows(final int length, final _Rows? inner);

/// The annotation that gives an array its dimensions.
final class _ArraySize<T extends NativeType> implements Array<T> {
  const new(
    this.dimension1, [
    this.dimension2,
    this.dimension3,
    this.dimension4,
    this.dimension5,
  ]) : dimensions = null,
       variableDimension = null;

  const new multi(this.dimensions)
    : dimension1 = null,
      dimension2 = null,
      dimension3 = null,
      dimension4 = null,
      dimension5 = null,
      variableDimension = null;

  const new variable([
    this.dimension2,
    this.dimension3,
    this.dimension4,
    this.dimension5,
  ]) : dimension1 = 0,
       dimensions = null,
       variableDimension = 0;

  const new variableWithVariableDimension([
    int dimension1 = 0,
    this.dimension2,
    this.dimension3,
    this.dimension4,
    this.dimension5,
  ]) : dimension1 = dimension1,
       dimensions = null,
       variableDimension = dimension1;

  const new variableMulti(this.dimensions, {this.variableDimension = 0})
    : dimension1 = null,
      dimension2 = null,
      dimension3 = null,
      dimension4 = null,
      dimension5 = null;

  final int? dimension1;
  final int? dimension2;
  final int? dimension3;
  final int? dimension4;
  final int? dimension5;
  final List<int>? dimensions;

  /// The first dimension of an array whose length only the program knows.
  final int? variableDimension;

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('An annotation is no array');
}

/// The elements of an array that no typed data holds.
final class _ArrayElements<E>(
  @override final int length,
  final E Function(int index) _read,
  final void Function(int index, E value) _write,
) extends ListBase<E> implements List<E> {
  @override
  set length(int length) =>
      throw UnsupportedError('Cannot change the length of a fixed-length list');

  @override
  E operator [](int index) => _read(index);

  @override
  void operator []=(int index, E value) => _write(index, value);
}

extension PointerArray<T extends NativeType> on Array<Pointer<T>> {
  Pointer<T> operator [](int index) => ._(_bytes.getInt64(_at(index, 8)));
  void operator []=(int index, Pointer<T> value) =>
      _bytes.set64(_at(index, 8), value.address);

  List<Pointer<T>> get elements =>
      _ArrayElements(_length, (i) => this[i], (i, value) => this[i] = value);
}

extension ArrayArray<T extends NativeType> on Array<Array<T>> {
  Array<T> operator [](int index) {
    final rows = _inner!;
    return ._(
      _bytes,
      _at(index, _stride),
      rows.length,
      rows.length,
      _stride ~/ rows.length,
      rows.inner,
    );
  }

  void operator []=(int index, Array<T> value) =>
      _bytes.copy(_at(index, _stride), value._bytes, value._offset, _stride);

  List<Array<T>> get elements =>
      _ArrayElements(_length, (i) => this[i], (i, value) => this[i] = value);
}

extension AbiSpecificIntegerArray<T extends AbiSpecificInteger> on Array<T> {
  int operator [](int index) {
    final at = _at(index, _sizeOf<T>());
    return switch (_sizeOf<T>()) {
      1 => _isSigned<T>() ? _bytes.getInt8(at) : _bytes.getUint8(at),
      2 => _isSigned<T>() ? _bytes.getInt16(at) : _bytes.getUint16(at),
      4 => _isSigned<T>() ? _bytes.getInt32(at) : _bytes.getUint32(at),
      _ => _bytes.getInt64(at),
    };
  }

  void operator []=(int index, int value) {
    final at = _at(index, _sizeOf<T>());
    switch (_sizeOf<T>()) {
      case 1:
        _bytes.set8(at, value);
      case 2:
        _bytes.set16(at, value);
      case 4:
        _bytes.set32(at, value);
      default:
        _bytes.set64(at, value);
    }
  }

  List<int> get elements =>
      _ArrayElements(_length, (i) => this[i], (i, value) => this[i] = value);
}
