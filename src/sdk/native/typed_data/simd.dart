import 'dart:_heap/objects.dart' show bitsFloat, floatBits, simd;

// Each SIMD object stores 128 payload bits in two consecutive words.
int _pair(int lo, int hi) => lo.toUnsigned(32) | hi << 32;

final _single = Float32List(1);

int _bitsOfSingle(double value) {
  storeFloat32(_single, 0, value);
  return loadInt32(_single, 0);
}

double _singleOfBits(int bits) {
  storeInt32(_single, 0, bits);
  return loadFloat32(_single, 0);
}

final _allBits = _Int32x4._packed(-1, -1);
final _noBits = _Int32x4._packed(0, 0);
final _singleSign = _Int32x4._packed(0x8000000080000000, 0x8000000080000000);
final _doubleSign = _Int32x4._packed(1 << 63, 1 << 63);

int _signOfSingle(int bits) => bits >> 31 & 1;

void _checkMask(int mask) {
  if (mask < 0 || mask > 255) throw RangeError.range(mask, 0, 255, 'mask');
}

@patch
class Float32x4 {
  @patch
  static _Float32x4 _Float32x4FromDoubles(
    double x,
    double y,
    double z,
    double w,
  ) => _Float32x4._(
    _bitsOfSingle(x),
    _bitsOfSingle(y),
    _bitsOfSingle(z),
    _bitsOfSingle(w),
  );

  @patch
  static _Float32x4 _Float32x4Splat(double v) {
    final bits = _bitsOfSingle(v);
    return _Float32x4._(bits, bits, bits, bits);
  }

  @patch
  factory Float32x4.zero() => _Float32x4._(0, 0, 0, 0);

  @patch
  factory Float32x4.fromInt32x4Bits(Int32x4 x) {
    final bits = x as _Int32x4;
    return _Float32x4._packed(bits._lo, bits._hi);
  }

  @patch
  factory Float32x4.fromFloat64x2(Float64x2 xy) =>
      _Float32x4._(_bitsOfSingle(xy.x), _bitsOfSingle(xy.y), 0, 0);
}

@patch
final class _Float32x4 {
  // Two signed, little-endian 64-bit words preserve all lane bit patterns.
  final int _lo, _hi;
  _Float32x4._packed(this._lo, this._hi);
  _Float32x4._(int x, int y, int z, int w)
    : _lo = _pair(x, y),
      _hi = _pair(z, w);
  int get _xBits => _lo.toSigned(32);
  int get _yBits => _lo >> 32;
  int get _zBits => _hi.toSigned(32);
  int get _wBits => _hi >> 32;

  @patch
  Float32x4 operator +(Float32x4 other) =>
      simd<_Float32x4>('addF32', this, other);
  @patch
  Float32x4 operator -() => simd<_Float32x4>('xorI32', this, _singleSign);
  @patch
  Float32x4 operator -(Float32x4 other) =>
      simd<_Float32x4>('subF32', this, other);
  @patch
  Float32x4 operator *(Float32x4 other) =>
      simd<_Float32x4>('mulF32', this, other);
  @patch
  Float32x4 operator /(Float32x4 other) =>
      simd<_Float32x4>('divF32', this, other);
  @patch
  Int32x4 lessThan(Float32x4 other) => simd<_Int32x4>('ltF32', this, other);
  @patch
  Int32x4 lessThanOrEqual(Float32x4 other) =>
      simd<_Int32x4>('leF32', this, other);
  @patch
  Int32x4 greaterThan(Float32x4 other) => simd<_Int32x4>('ltF32', other, this);
  @patch
  Int32x4 greaterThanOrEqual(Float32x4 other) =>
      simd<_Int32x4>('leF32', other, this);
  @patch
  Int32x4 equal(Float32x4 other) => simd<_Int32x4>('eqF32', this, other);
  @patch
  Int32x4 notEqual(Float32x4 other) => simd<_Int32x4>('neF32', this, other);
  @patch
  Float32x4 scale(double scale) {
    return this * Float32x4.splat(scale);
  }

  @patch
  Float32x4 abs() => simd<_Float32x4>('andI32', this, ~_singleSign);
  @patch
  Float32x4 clamp(Float32x4 lowerLimit, Float32x4 upperLimit) =>
      max(lowerLimit).min(upperLimit);
  @patch
  double get x => _singleOfBits(_xBits);
  @patch
  double get y => _singleOfBits(_yBits);
  @patch
  double get z => _singleOfBits(_zBits);
  @patch
  double get w => _singleOfBits(_wBits);
  @patch
  int get signMask =>
      _signOfSingle(_xBits) |
      _signOfSingle(_yBits) << 1 |
      _signOfSingle(_zBits) << 2 |
      _signOfSingle(_wBits) << 3;

  int _laneBits(int index) => switch (index) {
    0 => _xBits,
    1 => _yBits,
    2 => _zBits,
    _ => _wBits,
  };

  @patch
  Float32x4 shuffle(int mask) {
    _checkMask(mask);
    return _Float32x4._(
      _laneBits(mask & 3),
      _laneBits(mask >> 2 & 3),
      _laneBits(mask >> 4 & 3),
      _laneBits(mask >> 6 & 3),
    );
  }

  @patch
  Float32x4 shuffleMix(Float32x4 zw, int mask) {
    _checkMask(mask);
    final other = zw as _Float32x4;
    return _Float32x4._(
      _laneBits(mask & 3),
      _laneBits(mask >> 2 & 3),
      other._laneBits(mask >> 4 & 3),
      other._laneBits(mask >> 6 & 3),
    );
  }

  @patch
  Float32x4 _withX(double x) =>
      _Float32x4._(_bitsOfSingle(x), _yBits, _zBits, _wBits);
  @patch
  Float32x4 _withY(double y) =>
      _Float32x4._(_xBits, _bitsOfSingle(y), _zBits, _wBits);
  @patch
  Float32x4 _withZ(double z) =>
      _Float32x4._(_xBits, _yBits, _bitsOfSingle(z), _wBits);
  @patch
  Float32x4 _withW(double w) =>
      _Float32x4._(_xBits, _yBits, _zBits, _bitsOfSingle(w));
  @patch
  Float32x4 min(Float32x4 other) => simd<_Float32x4>('minF32', this, other);
  @patch
  Float32x4 max(Float32x4 other) => simd<_Float32x4>('maxF32', this, other);
  @patch
  Float32x4 sqrt() => simd<_Float32x4>('sqrtF32', this, this);
  @patch
  Float32x4 reciprocal() => Float32x4.splat(1) / this;
  @patch
  Float32x4 reciprocalSqrt() => sqrt().reciprocal();
}

@patch
class Int32x4 {
  @patch
  factory Int32x4(int x, int y, int z, int w) => _Int32x4._(x, y, z, w);

  @patch
  factory Int32x4.fromFloat32x4Bits(Float32x4 x) {
    final value = x as _Float32x4;
    return _Int32x4._packed(value._lo, value._hi);
  }
}

@patch
final class _Int32x4 {
  final int _lo, _hi;
  _Int32x4._packed(this._lo, this._hi);
  _Int32x4._(int x, int y, int z, int w) : _lo = _pair(x, y), _hi = _pair(z, w);

  @patch
  int get x => _lo.toSigned(32);
  @patch
  int get y => _lo >> 32;
  @patch
  int get z => _hi.toSigned(32);
  @patch
  int get w => _hi >> 32;

  @patch
  Int32x4 operator +(Int32x4 other) => simd<_Int32x4>('addI32', this, other);
  @patch
  Int32x4 operator -(Int32x4 other) => simd<_Int32x4>('subI32', this, other);
  @patch
  Int32x4 operator &(Int32x4 other) => simd<_Int32x4>('andI32', this, other);
  @patch
  Int32x4 operator |(Int32x4 other) => simd<_Int32x4>('orI32', this, other);
  @patch
  Int32x4 operator ^(Int32x4 other) => simd<_Int32x4>('xorI32', this, other);
  @patch
  Int32x4 equal(Int32x4 other) => simd<_Int32x4>('eqI32', this, other);
  @patch
  Int32x4 greaterThan(Int32x4 other) => simd<_Int32x4>('gtI32', this, other);
  @patch
  Int32x4 lessThan(Int32x4 other) => simd<_Int32x4>('gtI32', other, this);

  @patch
  Int32x4 operator ~() => simd<_Int32x4>('xorI32', this, _allBits);
  @patch
  Int32x4 andNot(Int32x4 other) => this & ~other;
  @patch
  Int32x4 operator -() => _noBits - this;
  @patch
  Int32x4 operator <<(int amount) =>
      simd<_Int32x4>('shlI32', this, _Int32x4._packed(amount & 31, 0));
  @patch
  Int32x4 operator >>(int amount) =>
      simd<_Int32x4>('sarI32', this, _Int32x4._packed(amount & 31, 0));
  @patch
  Int32x4 operator >>>(int amount) =>
      simd<_Int32x4>('shrI32', this, _Int32x4._packed(amount & 31, 0));
  @patch
  Int32x4 notEqual(Int32x4 other) => ~equal(other);
  @patch
  Int32x4 lessThanOrEqual(Int32x4 other) => ~greaterThan(other);
  @patch
  Int32x4 greaterThanOrEqual(Int32x4 other) => ~lessThan(other);
  @patch
  Int32x4 abs() {
    final sign = this >> 31;
    return (this ^ sign) - sign;
  }

  @patch
  Int32x4 min(Int32x4 other) => this ^ ((this ^ other) & greaterThan(other));
  @patch
  Int32x4 max(Int32x4 other) => this ^ ((this ^ other) & lessThan(other));

  @patch
  Float32x4 select(Float32x4 trueValue, Float32x4 falseValue) {
    final whenTrue = trueValue as _Float32x4;
    final whenFalse = falseValue as _Float32x4;
    return _Float32x4._packed(
      (whenTrue._lo & _lo) | (whenFalse._lo & ~_lo),
      (whenTrue._hi & _hi) | (whenFalse._hi & ~_hi),
    );
  }
}

@patch
class Float64x2 {
  @patch
  static _Float64x2 _Float64x2FromDoubles(double x, double y) =>
      _Float64x2._(x, y);

  @patch
  static _Float64x2 _Float64x2Splat(double v) => _Float64x2._(v, v);

  @patch
  factory Float64x2.zero() => _Float64x2._(0.0, 0.0);

  @patch
  factory Float64x2.fromFloat32x4(Float32x4 v) => _Float64x2._(v.x, v.y);
}

@patch
final class _Float64x2 {
  final int _lo, _hi;
  _Float64x2._packed(this._lo, this._hi);
  _Float64x2._(double x, double y) : _lo = floatBits(x), _hi = floatBits(y);
  double get _x => bitsFloat(_lo);
  double get _y => bitsFloat(_hi);

  @patch
  Float64x2 operator +(Float64x2 other) =>
      simd<_Float64x2>('addF64', this, other);
  @patch
  Float64x2 operator -() => simd<_Float64x2>('xorI32', this, _doubleSign);
  @patch
  Float64x2 operator -(Float64x2 other) =>
      simd<_Float64x2>('subF64', this, other);
  @patch
  Float64x2 operator *(Float64x2 other) =>
      simd<_Float64x2>('mulF64', this, other);
  @patch
  Float64x2 operator /(Float64x2 other) =>
      simd<_Float64x2>('divF64', this, other);
  @patch
  Float64x2 scale(double s) => this * Float64x2.splat(s);
  @patch
  Float64x2 abs() => simd<_Float64x2>('andI32', this, ~_doubleSign);
  @patch
  Float64x2 clamp(Float64x2 lowerLimit, Float64x2 upperLimit) =>
      max(lowerLimit).min(upperLimit);
  @patch
  double get x => _x;
  @patch
  double get y => _y;
  @patch
  int get signMask => (_lo >>> 63) | (_hi >>> 63) << 1;
  @patch
  Float64x2 _withX(double x) => _Float64x2._(x, _y);
  @patch
  Float64x2 _withY(double y) => _Float64x2._(_x, y);
  @patch
  Float64x2 min(Float64x2 other) => simd<_Float64x2>('minF64', this, other);
  @patch
  Float64x2 max(Float64x2 other) => simd<_Float64x2>('maxF64', this, other);
  @patch
  Float64x2 sqrt() => simd<_Float64x2>('sqrtF64', this, this);
}

@patch
class Float32x4List {
  @patch
  factory Float32x4List(int length) {
    _checkLength(length, 16);
    return newArray<_Float32x4List>(length << 4);
  }
}

@patch
@pragma('dartc:elements', 'bytes')
class _Float32x4List {
  int get length => lengthOf(this) >> 4;

  @patch
  Float32x4 operator [](int index) {
    _checkRead(index, length);
    return _getFloat32x4(index << 4);
  }
}

@patch
class Int32x4List {
  @patch
  factory Int32x4List(int length) {
    _checkLength(length, 16);
    return newArray<_Int32x4List>(length << 4);
  }
}

@patch
@pragma('dartc:elements', 'bytes')
class _Int32x4List {
  int get length => lengthOf(this) >> 4;

  @patch
  Int32x4 operator [](int index) {
    _checkRead(index, length);
    return _getInt32x4(index << 4);
  }
}

@patch
class Float64x2List {
  @patch
  factory Float64x2List(int length) {
    _checkLength(length, 16);
    return newArray<_Float64x2List>(length << 4);
  }
}

@patch
@pragma('dartc:elements', 'bytes')
class _Float64x2List {
  int get length => lengthOf(this) >> 4;

  @patch
  Float64x2 operator [](int index) {
    _checkRead(index, length);
    return _getFloat64x2(index << 4);
  }
}

@patch
class _Float32x4ArrayView {
  @patch
  _Float32x4ArrayView._(_TypedList buffer, int offsetInBytes, int length)
    : super._view(buffer, offsetInBytes, length);

  @patch
  Float32x4 operator [](int index) {
    _checkRead(index, length);
    return _typedData._getFloat32x4(offsetInBytes + (index << 4));
  }
}

@patch
class _Int32x4ArrayView {
  @patch
  _Int32x4ArrayView._(_TypedList buffer, int offsetInBytes, int length)
    : super._view(buffer, offsetInBytes, length);

  @patch
  Int32x4 operator [](int index) {
    _checkRead(index, length);
    return _typedData._getInt32x4(offsetInBytes + (index << 4));
  }
}

@patch
class _Float64x2ArrayView {
  @patch
  _Float64x2ArrayView._(_TypedList buffer, int offsetInBytes, int length)
    : super._view(buffer, offsetInBytes, length);

  @patch
  Float64x2 operator [](int index) {
    _checkRead(index, length);
    return _typedData._getFloat64x2(offsetInBytes + (index << 4));
  }
}

@patch
class _UnmodifiableFloat32x4ArrayView {
  @patch
  _UnmodifiableFloat32x4ArrayView._(
    _TypedList buffer,
    int offsetInBytes,
    int length,
  ) : super._(buffer, offsetInBytes, length);
}

@patch
class _UnmodifiableInt32x4ArrayView {
  @patch
  _UnmodifiableInt32x4ArrayView._(
    _TypedList buffer,
    int offsetInBytes,
    int length,
  ) : super._(buffer, offsetInBytes, length);
}

@patch
class _UnmodifiableFloat64x2ArrayView {
  @patch
  _UnmodifiableFloat64x2ArrayView._(
    _TypedList buffer,
    int offsetInBytes,
    int length,
  ) : super._(buffer, offsetInBytes, length);
}

@patch
class _TypedList {
  @patch
  Float32x4 _getFloat32x4(int offsetInBytes) => _Float32x4._packed(
    _getInt64(offsetInBytes),
    _getInt64(offsetInBytes + 8),
  );
  @patch
  void _setFloat32x4(int offsetInBytes, Float32x4 value) {
    final lanes = value as _Float32x4;
    _setInt64(offsetInBytes, lanes._lo);
    _setInt64(offsetInBytes + 8, lanes._hi);
  }

  @patch
  Int32x4 _getInt32x4(int offsetInBytes) =>
      _Int32x4._packed(_getInt64(offsetInBytes), _getInt64(offsetInBytes + 8));
  @patch
  void _setInt32x4(int offsetInBytes, Int32x4 value) {
    final lanes = value as _Int32x4;
    _setInt64(offsetInBytes, lanes._lo);
    _setInt64(offsetInBytes + 8, lanes._hi);
  }

  @patch
  Float64x2 _getFloat64x2(int offsetInBytes) => _Float64x2._packed(
    _getInt64(offsetInBytes),
    _getInt64(offsetInBytes + 8),
  );
  @patch
  void _setFloat64x2(int offsetInBytes, Float64x2 value) {
    final lanes = value as _Float64x2;
    _setInt64(offsetInBytes, lanes._lo);
    _setInt64(offsetInBytes + 8, lanes._hi);
  }
}
