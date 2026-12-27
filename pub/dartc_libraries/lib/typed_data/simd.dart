part of 'views.dart';

/// Four 32-bit floating-point numbers, two in each half.
final class Float32x4._(final double _low, final double _high) {
  factory(double x, double y, double z, double w) =>
      Float32x4._(singlesOf((x, y)).$1, singlesOf((z, w)).$1);

  new _of(Halves lanes) : this._(lanes.$1, lanes.$2);

  factory splat(double value) {
    final (half, _) = singlesOf((value, value));
    return Float32x4._(half, half);
  }

  factory zero() => Float32x4._(0, 0);

  factory fromInt32x4Bits(Int32x4 bits) => Float32x4._(bits._low, bits._high);

  factory fromFloat64x2(Float64x2 xy) => Float32x4._of(singlesOf(xy._halves));

  static const int xxxx = 0x00;
  static const int xxxy = 0x40;
  static const int xxxz = 0x80;
  static const int xxxw = 0xC0;
  static const int xxyx = 0x10;
  static const int xxyy = 0x50;
  static const int xxyz = 0x90;
  static const int xxyw = 0xD0;
  static const int xxzx = 0x20;
  static const int xxzy = 0x60;
  static const int xxzz = 0xA0;
  static const int xxzw = 0xE0;
  static const int xxwx = 0x30;
  static const int xxwy = 0x70;
  static const int xxwz = 0xB0;
  static const int xxww = 0xF0;
  static const int xyxx = 0x04;
  static const int xyxy = 0x44;
  static const int xyxz = 0x84;
  static const int xyxw = 0xC4;
  static const int xyyx = 0x14;
  static const int xyyy = 0x54;
  static const int xyyz = 0x94;
  static const int xyyw = 0xD4;
  static const int xyzx = 0x24;
  static const int xyzy = 0x64;
  static const int xyzz = 0xA4;
  static const int xyzw = 0xE4;
  static const int xywx = 0x34;
  static const int xywy = 0x74;
  static const int xywz = 0xB4;
  static const int xyww = 0xF4;
  static const int xzxx = 0x08;
  static const int xzxy = 0x48;
  static const int xzxz = 0x88;
  static const int xzxw = 0xC8;
  static const int xzyx = 0x18;
  static const int xzyy = 0x58;
  static const int xzyz = 0x98;
  static const int xzyw = 0xD8;
  static const int xzzx = 0x28;
  static const int xzzy = 0x68;
  static const int xzzz = 0xA8;
  static const int xzzw = 0xE8;
  static const int xzwx = 0x38;
  static const int xzwy = 0x78;
  static const int xzwz = 0xB8;
  static const int xzww = 0xF8;
  static const int xwxx = 0x0C;
  static const int xwxy = 0x4C;
  static const int xwxz = 0x8C;
  static const int xwxw = 0xCC;
  static const int xwyx = 0x1C;
  static const int xwyy = 0x5C;
  static const int xwyz = 0x9C;
  static const int xwyw = 0xDC;
  static const int xwzx = 0x2C;
  static const int xwzy = 0x6C;
  static const int xwzz = 0xAC;
  static const int xwzw = 0xEC;
  static const int xwwx = 0x3C;
  static const int xwwy = 0x7C;
  static const int xwwz = 0xBC;
  static const int xwww = 0xFC;
  static const int yxxx = 0x01;
  static const int yxxy = 0x41;
  static const int yxxz = 0x81;
  static const int yxxw = 0xC1;
  static const int yxyx = 0x11;
  static const int yxyy = 0x51;
  static const int yxyz = 0x91;
  static const int yxyw = 0xD1;
  static const int yxzx = 0x21;
  static const int yxzy = 0x61;
  static const int yxzz = 0xA1;
  static const int yxzw = 0xE1;
  static const int yxwx = 0x31;
  static const int yxwy = 0x71;
  static const int yxwz = 0xB1;
  static const int yxww = 0xF1;
  static const int yyxx = 0x05;
  static const int yyxy = 0x45;
  static const int yyxz = 0x85;
  static const int yyxw = 0xC5;
  static const int yyyx = 0x15;
  static const int yyyy = 0x55;
  static const int yyyz = 0x95;
  static const int yyyw = 0xD5;
  static const int yyzx = 0x25;
  static const int yyzy = 0x65;
  static const int yyzz = 0xA5;
  static const int yyzw = 0xE5;
  static const int yywx = 0x35;
  static const int yywy = 0x75;
  static const int yywz = 0xB5;
  static const int yyww = 0xF5;
  static const int yzxx = 0x09;
  static const int yzxy = 0x49;
  static const int yzxz = 0x89;
  static const int yzxw = 0xC9;
  static const int yzyx = 0x19;
  static const int yzyy = 0x59;
  static const int yzyz = 0x99;
  static const int yzyw = 0xD9;
  static const int yzzx = 0x29;
  static const int yzzy = 0x69;
  static const int yzzz = 0xA9;
  static const int yzzw = 0xE9;
  static const int yzwx = 0x39;
  static const int yzwy = 0x79;
  static const int yzwz = 0xB9;
  static const int yzww = 0xF9;
  static const int ywxx = 0x0D;
  static const int ywxy = 0x4D;
  static const int ywxz = 0x8D;
  static const int ywxw = 0xCD;
  static const int ywyx = 0x1D;
  static const int ywyy = 0x5D;
  static const int ywyz = 0x9D;
  static const int ywyw = 0xDD;
  static const int ywzx = 0x2D;
  static const int ywzy = 0x6D;
  static const int ywzz = 0xAD;
  static const int ywzw = 0xED;
  static const int ywwx = 0x3D;
  static const int ywwy = 0x7D;
  static const int ywwz = 0xBD;
  static const int ywww = 0xFD;
  static const int zxxx = 0x02;
  static const int zxxy = 0x42;
  static const int zxxz = 0x82;
  static const int zxxw = 0xC2;
  static const int zxyx = 0x12;
  static const int zxyy = 0x52;
  static const int zxyz = 0x92;
  static const int zxyw = 0xD2;
  static const int zxzx = 0x22;
  static const int zxzy = 0x62;
  static const int zxzz = 0xA2;
  static const int zxzw = 0xE2;
  static const int zxwx = 0x32;
  static const int zxwy = 0x72;
  static const int zxwz = 0xB2;
  static const int zxww = 0xF2;
  static const int zyxx = 0x06;
  static const int zyxy = 0x46;
  static const int zyxz = 0x86;
  static const int zyxw = 0xC6;
  static const int zyyx = 0x16;
  static const int zyyy = 0x56;
  static const int zyyz = 0x96;
  static const int zyyw = 0xD6;
  static const int zyzx = 0x26;
  static const int zyzy = 0x66;
  static const int zyzz = 0xA6;
  static const int zyzw = 0xE6;
  static const int zywx = 0x36;
  static const int zywy = 0x76;
  static const int zywz = 0xB6;
  static const int zyww = 0xF6;
  static const int zzxx = 0x0A;
  static const int zzxy = 0x4A;
  static const int zzxz = 0x8A;
  static const int zzxw = 0xCA;
  static const int zzyx = 0x1A;
  static const int zzyy = 0x5A;
  static const int zzyz = 0x9A;
  static const int zzyw = 0xDA;
  static const int zzzx = 0x2A;
  static const int zzzy = 0x6A;
  static const int zzzz = 0xAA;
  static const int zzzw = 0xEA;
  static const int zzwx = 0x3A;
  static const int zzwy = 0x7A;
  static const int zzwz = 0xBA;
  static const int zzww = 0xFA;
  static const int zwxx = 0x0E;
  static const int zwxy = 0x4E;
  static const int zwxz = 0x8E;
  static const int zwxw = 0xCE;
  static const int zwyx = 0x1E;
  static const int zwyy = 0x5E;
  static const int zwyz = 0x9E;
  static const int zwyw = 0xDE;
  static const int zwzx = 0x2E;
  static const int zwzy = 0x6E;
  static const int zwzz = 0xAE;
  static const int zwzw = 0xEE;
  static const int zwwx = 0x3E;
  static const int zwwy = 0x7E;
  static const int zwwz = 0xBE;
  static const int zwww = 0xFE;
  static const int wxxx = 0x03;
  static const int wxxy = 0x43;
  static const int wxxz = 0x83;
  static const int wxxw = 0xC3;
  static const int wxyx = 0x13;
  static const int wxyy = 0x53;
  static const int wxyz = 0x93;
  static const int wxyw = 0xD3;
  static const int wxzx = 0x23;
  static const int wxzy = 0x63;
  static const int wxzz = 0xA3;
  static const int wxzw = 0xE3;
  static const int wxwx = 0x33;
  static const int wxwy = 0x73;
  static const int wxwz = 0xB3;
  static const int wxww = 0xF3;
  static const int wyxx = 0x07;
  static const int wyxy = 0x47;
  static const int wyxz = 0x87;
  static const int wyxw = 0xC7;
  static const int wyyx = 0x17;
  static const int wyyy = 0x57;
  static const int wyyz = 0x97;
  static const int wyyw = 0xD7;
  static const int wyzx = 0x27;
  static const int wyzy = 0x67;
  static const int wyzz = 0xA7;
  static const int wyzw = 0xE7;
  static const int wywx = 0x37;
  static const int wywy = 0x77;
  static const int wywz = 0xB7;
  static const int wyww = 0xF7;
  static const int wzxx = 0x0B;
  static const int wzxy = 0x4B;
  static const int wzxz = 0x8B;
  static const int wzxw = 0xCB;
  static const int wzyx = 0x1B;
  static const int wzyy = 0x5B;
  static const int wzyz = 0x9B;
  static const int wzyw = 0xDB;
  static const int wzzx = 0x2B;
  static const int wzzy = 0x6B;
  static const int wzzz = 0xAB;
  static const int wzzw = 0xEB;
  static const int wzwx = 0x3B;
  static const int wzwy = 0x7B;
  static const int wzwz = 0xBB;
  static const int wzww = 0xFB;
  static const int wwxx = 0x0F;
  static const int wwxy = 0x4F;
  static const int wwxz = 0x8F;
  static const int wwxw = 0xCF;
  static const int wwyx = 0x1F;
  static const int wwyy = 0x5F;
  static const int wwyz = 0x9F;
  static const int wwyw = 0xDF;
  static const int wwzx = 0x2F;
  static const int wwzy = 0x6F;
  static const int wwzz = 0xAF;
  static const int wwzw = 0xEF;
  static const int wwwx = 0x3F;
  static const int wwwy = 0x7F;
  static const int wwwz = 0xBF;
  static const int wwww = 0xFF;

  Halves get _halves => (_low, _high);

  double get x => lowDoubles(_halves).$1;

  double get y => lowDoubles(_halves).$2;

  double get z => highDoubles(_halves).$1;

  double get w => highDoubles(_halves).$2;

  Float32x4 operator +(Float32x4 other) =>
      Float32x4._of(addSingles(_halves, other._halves));

  Float32x4 operator -(Float32x4 other) =>
      Float32x4._of(subtractSingles(_halves, other._halves));

  Float32x4 operator *(Float32x4 other) =>
      Float32x4._of(multiplySingles(_halves, other._halves));

  Float32x4 operator /(Float32x4 other) =>
      Float32x4._of(divideSingles(_halves, other._halves));

  Float32x4 operator -() =>
      Float32x4._of(xorLanes(_halves, _repeated(-0x7fffffff80000000)));

  Int32x4 lessThan(Float32x4 other) =>
      Int32x4._of(lessSingles(_halves, other._halves));

  Int32x4 lessThanOrEqual(Float32x4 other) =>
      Int32x4._of(atMostSingles(_halves, other._halves));

  Int32x4 greaterThan(Float32x4 other) => other.lessThan(this);

  Int32x4 greaterThanOrEqual(Float32x4 other) => other.lessThanOrEqual(this);

  Int32x4 equal(Float32x4 other) =>
      Int32x4._of(equalSingles(_halves, other._halves));

  Int32x4 notEqual(Float32x4 other) => ~equal(other);

  Float32x4 scale(double scale) => this * Float32x4.splat(scale);

  Float32x4 abs() =>
      Float32x4._of(andLanes(_halves, _repeated(0x7fffffff7fffffff)));

  Float32x4 clamp(Float32x4 lowerLimit, Float32x4 upperLimit) =>
      min(upperLimit).max(lowerLimit);

  int get signMask => _signs(_low, _high);

  Float32x4 shuffle(int mask) => shuffleMix(this, mask);

  Float32x4 shuffleMix(Float32x4 other, int mask) {
    RangeError.checkValueInInterval(mask, 0, 255, 'mask');
    return Float32x4._of(shuffleLanes(_halves, other._halves, mask));
  }

  Float32x4 withX(double x) => Float32x4._(_first(_low, singleBits(x)), _high);

  Float32x4 withY(double y) => Float32x4._(_second(_low, singleBits(y)), _high);

  Float32x4 withZ(double z) => Float32x4._(_low, _first(_high, singleBits(z)));

  Float32x4 withW(double w) => Float32x4._(_low, _second(_high, singleBits(w)));

  Float32x4 min(Float32x4 other) => lessThan(other).select(this, other);

  Float32x4 max(Float32x4 other) => greaterThan(other).select(this, other);

  Float32x4 sqrt() => Float32x4._of(rootSingles(_halves));

  Float32x4 reciprocal() => Float32x4.splat(1) / this;

  Float32x4 reciprocalSqrt() => reciprocal().sqrt();

  /// The lanes are all that there is of the object. A field keeps no more.
  @override
  bool operator ==(Object other) =>
      other is Float32x4 &&
      identical(_low, other._low) &&
      identical(_high, other._high);

  @override
  int get hashCode => _hashOf(_low, _high);

  @override
  String toString() => '[$x, $y, $z, $w]';
}

int _hashOf(double low, double high) {
  final bits = doubleBits(low) * 31 + doubleBits(high);
  return bits ^ bits >>> 32;
}

/// The same [bits] in both halves.
Halves _repeated(int bits) => (doubleFromBits(bits), doubleFromBits(bits));

/// [half] with the low part of [bits] as its first lane of 32 bits.
double _first(double half, int bits) =>
    doubleFromBits(doubleBits(half) & -0x100000000 | bits & 0xffffffff);

/// [half] with the low part of [bits] as its second lane of 32 bits.
double _second(double half, int bits) =>
    doubleFromBits(doubleBits(half) & 0xffffffff | bits << 32);

/// The sign bits of four lanes, that of the first one lowest.
int _signs(double low, double high) {
  final a = doubleBits(low), b = doubleBits(high);
  return a >>> 31 & 1 | a >>> 62 & 2 | b >>> 29 & 4 | b >>> 60 & 8;
}

/// Two 64-bit floating-point numbers.
final class Float64x2._(final double x, final double y) {
  factory(double x, double y) = Float64x2._;

  new _of(Halves lanes) : this._(lanes.$1, lanes.$2);

  factory splat(double v) => Float64x2._(v, v);

  factory zero() => Float64x2._(0, 0);

  factory fromFloat32x4(Float32x4 v) => Float64x2._of(lowDoubles(v._halves));

  Halves get _halves => (x, y);

  Float64x2 operator +(Float64x2 other) =>
      Float64x2._of(addDoubles(_halves, other._halves));

  Float64x2 operator -(Float64x2 other) =>
      Float64x2._of(subtractDoubles(_halves, other._halves));

  Float64x2 operator *(Float64x2 other) =>
      Float64x2._of(multiplyDoubles(_halves, other._halves));

  Float64x2 operator /(Float64x2 other) =>
      Float64x2._of(divideDoubles(_halves, other._halves));

  Float64x2 operator -() =>
      Float64x2._of(xorLanes(_halves, _repeated(1 << 63)));

  Float64x2 scale(double s) => this * Float64x2.splat(s);

  Float64x2 abs() =>
      Float64x2._of(andLanes(_halves, _repeated(0x7fffffffffffffff)));

  Float64x2 clamp(Float64x2 lowerLimit, Float64x2 upperLimit) =>
      min(upperLimit).max(lowerLimit);

  int get signMask => doubleBits(x) >>> 63 | doubleBits(y) >>> 63 << 1;

  Float64x2 withX(double x) => Float64x2._(x, y);

  Float64x2 withY(double y) => Float64x2._(x, y);

  Float64x2 min(Float64x2 other) => Float64x2._of(
    chooseBits(lessDoubles(_halves, other._halves), _halves, other._halves),
  );

  Float64x2 max(Float64x2 other) => Float64x2._of(
    chooseBits(lessDoubles(other._halves, _halves), _halves, other._halves),
  );

  Float64x2 sqrt() => Float64x2._of(rootDoubles(_halves));

  /// The lanes are all that there is of the object. A field keeps no more.
  @override
  bool operator ==(Object other) =>
      other is Float64x2 && identical(x, other.x) && identical(y, other.y);

  @override
  int get hashCode => _hashOf(x, y);

  @override
  String toString() => '[$x, $y]';
}
