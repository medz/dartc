part of 'ffi.dart';

extension Int8Pointer on Pointer<Int8> {
  int get value => loadInt8(address);
  set value(int value) => store8(address, value);
  int operator [](int index) => loadInt8(address + index);
  void operator []=(int index, int value) => store8(address + index, value);

  @Deprecated('Use operator + instead')
  Pointer<Int8> elementAt(int index) => this + index;
  Pointer<Int8> operator +(int offset) => ._(address + offset);
  Pointer<Int8> operator -(int offset) => ._(address - offset);

  Int8List asTypedList(
    int length, {
    Pointer<NativeFinalizerFunction>? finalizer,
    Pointer<Void>? token,
  }) => _externalBuffer(address, length * 1, finalizer, token).asInt8List();
}

extension Int16Pointer on Pointer<Int16> {
  int get value => loadInt16(address);
  set value(int value) => store16(address, value);
  int operator [](int index) => loadInt16(address + index * 2);
  void operator []=(int index, int value) =>
      store16(address + index * 2, value);

  @Deprecated('Use operator + instead')
  Pointer<Int16> elementAt(int index) => this + index;
  Pointer<Int16> operator +(int offset) => ._(address + offset * 2);
  Pointer<Int16> operator -(int offset) => ._(address - offset * 2);

  Int16List asTypedList(
    int length, {
    Pointer<NativeFinalizerFunction>? finalizer,
    Pointer<Void>? token,
  }) => _externalBuffer(address, length * 2, finalizer, token).asInt16List();
}

extension Int32Pointer on Pointer<Int32> {
  int get value => loadInt32(address);
  set value(int value) => store32(address, value);
  int operator [](int index) => loadInt32(address + index * 4);
  void operator []=(int index, int value) =>
      store32(address + index * 4, value);

  @Deprecated('Use operator + instead')
  Pointer<Int32> elementAt(int index) => this + index;
  Pointer<Int32> operator +(int offset) => ._(address + offset * 4);
  Pointer<Int32> operator -(int offset) => ._(address - offset * 4);

  Int32List asTypedList(
    int length, {
    Pointer<NativeFinalizerFunction>? finalizer,
    Pointer<Void>? token,
  }) => _externalBuffer(address, length * 4, finalizer, token).asInt32List();
}

extension Int64Pointer on Pointer<Int64> {
  int get value => loadInt64(address);
  set value(int value) => store64(address, value);
  int operator [](int index) => loadInt64(address + index * 8);
  void operator []=(int index, int value) =>
      store64(address + index * 8, value);

  @Deprecated('Use operator + instead')
  Pointer<Int64> elementAt(int index) => this + index;
  Pointer<Int64> operator +(int offset) => ._(address + offset * 8);
  Pointer<Int64> operator -(int offset) => ._(address - offset * 8);

  Int64List asTypedList(
    int length, {
    Pointer<NativeFinalizerFunction>? finalizer,
    Pointer<Void>? token,
  }) => _externalBuffer(address, length * 8, finalizer, token).asInt64List();
}

extension Uint8Pointer on Pointer<Uint8> {
  int get value => loadUint8(address);
  set value(int value) => store8(address, value);
  int operator [](int index) => loadUint8(address + index);
  void operator []=(int index, int value) => store8(address + index, value);

  @Deprecated('Use operator + instead')
  Pointer<Uint8> elementAt(int index) => this + index;
  Pointer<Uint8> operator +(int offset) => ._(address + offset);
  Pointer<Uint8> operator -(int offset) => ._(address - offset);

  Uint8List asTypedList(
    int length, {
    Pointer<NativeFinalizerFunction>? finalizer,
    Pointer<Void>? token,
  }) => _externalBuffer(address, length * 1, finalizer, token).asUint8List();
}

extension Uint16Pointer on Pointer<Uint16> {
  int get value => loadUint16(address);
  set value(int value) => store16(address, value);
  int operator [](int index) => loadUint16(address + index * 2);
  void operator []=(int index, int value) =>
      store16(address + index * 2, value);

  @Deprecated('Use operator + instead')
  Pointer<Uint16> elementAt(int index) => this + index;
  Pointer<Uint16> operator +(int offset) => ._(address + offset * 2);
  Pointer<Uint16> operator -(int offset) => ._(address - offset * 2);

  Uint16List asTypedList(
    int length, {
    Pointer<NativeFinalizerFunction>? finalizer,
    Pointer<Void>? token,
  }) => _externalBuffer(address, length * 2, finalizer, token).asUint16List();
}

extension Uint32Pointer on Pointer<Uint32> {
  int get value => loadUint32(address);
  set value(int value) => store32(address, value);
  int operator [](int index) => loadUint32(address + index * 4);
  void operator []=(int index, int value) =>
      store32(address + index * 4, value);

  @Deprecated('Use operator + instead')
  Pointer<Uint32> elementAt(int index) => this + index;
  Pointer<Uint32> operator +(int offset) => ._(address + offset * 4);
  Pointer<Uint32> operator -(int offset) => ._(address - offset * 4);

  Uint32List asTypedList(
    int length, {
    Pointer<NativeFinalizerFunction>? finalizer,
    Pointer<Void>? token,
  }) => _externalBuffer(address, length * 4, finalizer, token).asUint32List();
}

extension Uint64Pointer on Pointer<Uint64> {
  int get value => loadInt64(address);
  set value(int value) => store64(address, value);
  int operator [](int index) => loadInt64(address + index * 8);
  void operator []=(int index, int value) =>
      store64(address + index * 8, value);

  @Deprecated('Use operator + instead')
  Pointer<Uint64> elementAt(int index) => this + index;
  Pointer<Uint64> operator +(int offset) => ._(address + offset * 8);
  Pointer<Uint64> operator -(int offset) => ._(address - offset * 8);

  Uint64List asTypedList(
    int length, {
    Pointer<NativeFinalizerFunction>? finalizer,
    Pointer<Void>? token,
  }) => _externalBuffer(address, length * 8, finalizer, token).asUint64List();
}

extension FloatPointer on Pointer<Float> {
  double get value => loadFloat32(address);
  set value(double value) => storeFloat32(address, value);
  double operator [](int index) => loadFloat32(address + index * 4);
  void operator []=(int index, double value) =>
      storeFloat32(address + index * 4, value);

  @Deprecated('Use operator + instead')
  Pointer<Float> elementAt(int index) => this + index;
  Pointer<Float> operator +(int offset) => ._(address + offset * 4);
  Pointer<Float> operator -(int offset) => ._(address - offset * 4);

  Float32List asTypedList(
    int length, {
    Pointer<NativeFinalizerFunction>? finalizer,
    Pointer<Void>? token,
  }) => _externalBuffer(address, length * 4, finalizer, token).asFloat32List();
}

extension DoublePointer on Pointer<Double> {
  double get value => loadFloat64(address);
  set value(double value) => storeFloat64(address, value);
  double operator [](int index) => loadFloat64(address + index * 8);
  void operator []=(int index, double value) =>
      storeFloat64(address + index * 8, value);

  @Deprecated('Use operator + instead')
  Pointer<Double> elementAt(int index) => this + index;
  Pointer<Double> operator +(int offset) => ._(address + offset * 8);
  Pointer<Double> operator -(int offset) => ._(address - offset * 8);

  Float64List asTypedList(
    int length, {
    Pointer<NativeFinalizerFunction>? finalizer,
    Pointer<Void>? token,
  }) => _externalBuffer(address, length * 8, finalizer, token).asFloat64List();
}

extension BoolPointer on Pointer<Bool> {
  bool get value => loadUint8(address) != 0;
  set value(bool value) => store8(address, value ? 1 : 0);
  bool operator [](int index) => loadUint8(address + index) != 0;
  void operator []=(int index, bool value) =>
      store8(address + index, value ? 1 : 0);

  @Deprecated('Use operator + instead')
  Pointer<Bool> elementAt(int index) => this + index;
  Pointer<Bool> operator +(int offset) => ._(address + offset);
  Pointer<Bool> operator -(int offset) => ._(address - offset);
}
