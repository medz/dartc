/// What `dartc:memory` takes from the machine, by way of the C library.
library;

import 'dart:ffi';

/// Windows has these in a library that every process of it can load.
final _c = switch (Abi.current()) {
  Abi.windowsX64 || Abi.windowsArm64 => DynamicLibrary.open('ucrtbase.dll'),
  _ => DynamicLibrary.process(),
};

final allocateMemory = _c
    .lookupFunction<IntPtr Function(Size), int Function(int)>('malloc');
final freeMemory = _c.lookupFunction<Void Function(IntPtr), void Function(int)>(
  'free',
);
final moveBytes = _c
    .lookupFunction<
      Void Function(IntPtr, IntPtr, Size),
      void Function(int, int, int)
    >('memmove');
final fillBytes = _c
    .lookupFunction<
      Void Function(IntPtr, Int, Size),
      void Function(int, int, int)
    >('memset');

int loadInt8(int at) => Pointer<Int8>.fromAddress(at).value;
int loadUint8(int at) => Pointer<Uint8>.fromAddress(at).value;
int loadInt16(int at) => Pointer<Int16>.fromAddress(at).value;
int loadUint16(int at) => Pointer<Uint16>.fromAddress(at).value;
int loadInt32(int at) => Pointer<Int32>.fromAddress(at).value;
int loadUint32(int at) => Pointer<Uint32>.fromAddress(at).value;
int loadInt64(int at) => Pointer<Int64>.fromAddress(at).value;
double loadFloat32(int at) => Pointer<Float>.fromAddress(at).value;
double loadFloat64(int at) => Pointer<Double>.fromAddress(at).value;

void store8(int at, int to) => Pointer<Int8>.fromAddress(at).value = to;
void store16(int at, int to) => Pointer<Int16>.fromAddress(at).value = to;
void store32(int at, int to) => Pointer<Int32>.fromAddress(at).value = to;
void store64(int at, int to) => Pointer<Int64>.fromAddress(at).value = to;
void storeFloat32(int at, double to) =>
    Pointer<Float>.fromAddress(at).value = to;
void storeFloat64(int at, double to) =>
    Pointer<Double>.fromAddress(at).value = to;

int loadShared(int at) => _onlyDartc();
void storeShared(int at, int to) => _onlyDartc();
int compareExchange(int at, int expected, int to) => _onlyDartc();
void waitForWord(int at, int expected) => _onlyDartc();
void wakeWord(int at, int count) => _onlyDartc();
void joinThread(int thread) => _onlyDartc();

Never _onlyDartc() =>
    throw UnsupportedError('Only dartc has memory that threads share.');
