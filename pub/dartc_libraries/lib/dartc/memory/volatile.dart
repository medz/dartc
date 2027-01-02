part of '../memory.dart';

/// Memory where each read and write does something, as in the registers of a
/// device. The program does each one that it says, with just these bytes and in
/// its order, as with `volatile` in C. The address is a multiple of the bytes.
///
/// ```dart
/// while (status.volatile & 1 == 0) {}
/// data.volatile = byte;
/// ```
///
/// It is not for what threads share, for which there is [AtomicInt64].
extension VolatileUint8 on Pointer<Uint8> {
  int get volatile => machine.loadShared(address, 1);
  set volatile(int number) => machine.storeShared(address, number, 1);
}

/// As [VolatileUint8].
extension VolatileUint16 on Pointer<Uint16> {
  int get volatile => machine.loadShared(address, 2);
  set volatile(int number) => machine.storeShared(address, number, 2);
}

/// As [VolatileUint8].
extension VolatileUint32 on Pointer<Uint32> {
  int get volatile => machine.loadShared(address, 4);
  set volatile(int number) => machine.storeShared(address, number, 4);
}

/// As [VolatileUint8].
extension VolatileUint64 on Pointer<Uint64> {
  int get volatile => machine.loadShared(address);
  set volatile(int number) => machine.storeShared(address, number);
}

/// As [VolatileUint8].
extension VolatileInt8 on Pointer<Int8> {
  int get volatile => machine.loadShared(address, 1).toSigned(8);
  set volatile(int number) => machine.storeShared(address, number, 1);
}

/// As [VolatileUint8].
extension VolatileInt16 on Pointer<Int16> {
  int get volatile => machine.loadShared(address, 2).toSigned(16);
  set volatile(int number) => machine.storeShared(address, number, 2);
}

/// As [VolatileUint8].
extension VolatileInt32 on Pointer<Int32> {
  int get volatile => machine.loadShared(address, 4).toSigned(32);
  set volatile(int number) => machine.storeShared(address, number, 4);
}

/// As [VolatileUint8].
extension VolatileInt64 on Pointer<Int64> {
  int get volatile => machine.loadShared(address);
  set volatile(int number) => machine.storeShared(address, number);
}
