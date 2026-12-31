/// Memory outside of the heap. This is an experiment: a later version may change
/// it.
library;

import 'package:dartc_libraries/primitives.dart' as machine;

/// The address of a byte of memory that no collector looks after.
///
/// Nothing is checked, as for a pointer of C. To use memory that was given back
/// or never was the program's can end the process or change other values, and no
/// `catch` gets hold of that.
///
/// What this reads and writes has the byte order of the machine. An address needs
/// no alignment, but for the four operations that several threads can use on one
/// word at the same time: [loadAcquireInt64], [storeReleaseInt64],
/// [compareExchangeInt64] and [fetchAddInt64]. Theirs is a multiple of eight.
/// Another thread may see others half done, late, in another order or never.
extension type const Address(int value) {
  static const zero = Address(0);

  /// The address of [bytes] bytes, a multiple of 16, which stay until [free].
  /// They hold anything. Throws an [OutOfMemoryError] if there are not so many.
  static Address allocate(int bytes) {
    final at = tryAllocate(bytes);
    return at == zero ? throw OutOfMemoryError() : at;
  }

  /// Like [allocate], but gives [zero] instead of throwing.
  static Address tryAllocate(int bytes) =>
      Address(machine.allocateMemory(bytes));

  /// Gives back what [allocate] or [tryAllocate] gave, once and from any thread.
  /// Does nothing for [zero]. Memory of `dart:ffi` goes back only there, and
  /// this only here.
  void free() => machine.freeMemory(value);

  Address operator +(int bytes) => Address(value + bytes);
  Address operator -(int bytes) => Address(value - bytes);

  /// How many bytes [other] lies above this.
  int distanceTo(Address other) => other.value - value;

  bool operator <(Address other) => value < other.value;
  bool operator <=(Address other) => value <= other.value;
  bool operator >(Address other) => value > other.value;
  bool operator >=(Address other) => value >= other.value;

  /// Numbers of a width that start here. Writing takes the low bits.
  int get int8 => machine.loadInt8(value);
  set int8(int number) => machine.store8(value, number);
  int get uint8 => machine.loadUint8(value);
  set uint8(int number) => machine.store8(value, number);
  int get int16 => machine.loadInt16(value);
  set int16(int number) => machine.store16(value, number);
  int get uint16 => machine.loadUint16(value);
  set uint16(int number) => machine.store16(value, number);
  int get int32 => machine.loadInt32(value);
  set int32(int number) => machine.store32(value, number);
  int get uint32 => machine.loadUint32(value);
  set uint32(int number) => machine.store32(value, number);
  int get int64 => machine.loadInt64(value);
  set int64(int number) => machine.store64(value, number);
  double get float32 => machine.loadFloat32(value);
  set float32(double number) => machine.storeFloat32(value, number);
  double get float64 => machine.loadFloat64(value);
  set float64(double number) => machine.storeFloat64(value, number);

  /// Copies [bytes] bytes to here, as if all were read before one is written.
  /// The number is not negative.
  void copyFrom(Address from, int bytes) =>
      machine.moveBytes(value, from.value, bytes);

  /// Writes the low bits of [byte] to each of [bytes] bytes, which is not
  /// negative.
  void fill(int bytes, [int byte = 0]) => machine.fillBytes(value, byte, bytes);

  /// The word here. If a thread wrote that with [storeReleaseInt64],
  /// [compareExchangeInt64] or [fetchAddInt64], all that it wrote before is
  /// visible from now on.
  int loadAcquireInt64() => machine.loadShared(value);

  /// Writes a word for [loadAcquireInt64]. That of another word may still come
  /// before this in the same thread. Where that matters, as where two threads
  /// each write one word and then look at that of the other, write with
  /// [compareExchangeInt64] or [fetchAddInt64].
  void storeReleaseInt64(int number) => machine.storeShared(value, number);

  /// Writes [number] if the word here is [expected], in one step, and gives what
  /// it was. All threads see all these steps in one order, in which a later
  /// [loadAcquireInt64] stays after this. Without a write this only reads.
  int compareExchangeInt64(int expected, int number) =>
      machine.compareExchange(value, expected, number);

  /// Adds [number] to the word here in one step, as [compareExchangeInt64], and
  /// gives what it was.
  int fetchAddInt64(int number) {
    var old = machine.loadShared(value);
    while (true) {
      final found = machine.compareExchange(value, old, old + number);
      if (found == old) return old;
      old = found;
    }
  }
}
