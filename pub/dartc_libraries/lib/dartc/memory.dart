/// Memory outside of the heap. This is an experiment: a later version may change
/// it.
library;

import 'package:dartc_libraries/primitives.dart' as machine;

/// Has the compiler make sure that a function does without the heap where it does
/// not fail: neither it nor what it calls makes or uses an object, reads or
/// writes a variable, or calls what only a run tells. An error says which call
/// leads to what is wrong.
///
/// A path that has to throw is not looked at. So `a % b` and [Address.allocate]
/// are fine, and throw as they do elsewhere.
///
/// Only numbers, booleans, an [Address], a `Pointer` and records of these can go
/// in and out. A struct, union or array of `dart:ffi` is used where it is, as
/// `pointer.ref.field`, and the function takes a `Pointer` to it.
/// Functions of C have to be leaves. A method needs a type that is no class, as
/// an extension type is.
///
/// An isolate that is killed meanwhile ends only once the function returns. The
/// same goes for what it calls, whoever else calls that too.
///
/// ```dart
/// @heapless
/// int sum(Address from, int count) {
///   var sum = 0;
///   for (var i = 0; i < count; i++) {
///     sum += (from + i * 8).int64;
///   }
///   return sum;
/// }
/// ```
///
/// On `main` it says so of the whole program, which then has no runtime: no
/// collector, and nothing that catches or unwinds. An error that it throws ends
/// the process with the exit status 1 and says which function failed. Where the
/// stack is used up, the system ends the process, and nothing says why.
///
/// Another compiler than dartc checks none of this. Nor does dartc in a function
/// that the program never uses.
const heapless = _Heapless();

final class const _Heapless();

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

/// Memory that all goes back at once.
///
/// This is for many small pieces that are done with together: to take one costs
/// a few instructions, and none goes back alone. Nothing is checked, as for an
/// [Address]. What it gave is gone after [close], also where a list of
/// `dart:ffi` still shows it. One thread at a time may use it.
///
/// `package:ffi` has another class of this name, so hide one of them where both
/// are imported. While a program runs this is a number, and `is Arena` is true
/// for any.
extension type const Arena._(Address _state) {
  // The first chunk starts with where the next piece goes, the end of the chunk
  // for that, the last chunk and the size of the next one. Each later chunk
  // starts with the one before it, and its pieces come after 16 bytes.
  static const _first = 1 << 16, _largest = 1 << 22;
  static const _end = 8, _last = 16, _size = 24, _pieces = 32;

  static const zero = Arena._(.zero);

  /// One without a piece. Throws an [OutOfMemoryError] if there is no memory.
  static Arena open() {
    final arena = tryOpen();
    return arena == zero ? throw OutOfMemoryError() : arena;
  }

  /// Like [open], but gives [zero] instead of throwing.
  static Arena tryOpen() {
    final state = Address.tryAllocate(_first);
    if (state == .zero) return zero;
    state.int64 = state.value + _pieces;
    (state + _end).int64 = state.value + _first;
    (state + _last).int64 = state.value;
    (state + _size).int64 = 2 * _first;
    return Arena._(state);
  }

  /// The address of [bytes] bytes, a multiple of eight, which stay until
  /// [close]. They hold anything. No bytes may have the address of the next
  /// piece. Throws an [OutOfMemoryError] if there are not so many, after which
  /// the arena goes on as before.
  Address allocate(int bytes) {
    final at = tryAllocate(bytes);
    return at == .zero ? throw OutOfMemoryError() : at;
  }

  /// Like [allocate], but gives [Address.zero] instead of throwing.
  Address tryAllocate(int bytes) {
    final at = _state.int64;
    if (bytes < 0 || bytes > (_state + _end).int64 - at) return _grow(bytes);
    _state.int64 = at + (bytes + 7 & -8);
    return Address(at);
  }

  /// A large piece has a chunk of its own, so that the rest of the last one
  /// stays in use.
  Address _grow(int bytes) {
    if (bytes < 0) return .zero;
    final size = (_state + _size).int64, isLarge = bytes > size >> 2;
    final chunk = Address.tryAllocate(isLarge ? bytes + 16 : size);
    if (chunk == .zero) return .zero;
    chunk.int64 = (_state + _last).int64;
    (_state + _last).int64 = chunk.value;
    if (!isLarge) {
      _state.int64 = chunk.value + 16 + (bytes + 7 & -8);
      (_state + _end).int64 = chunk.value + size;
      if (size < _largest) (_state + _size).int64 = 2 * size;
    }
    return chunk + 16;
  }

  /// Gives back all pieces and the arena itself, once.
  void close() {
    var chunk = Address((_state + _last).int64);
    while (chunk != _state) {
      final before = Address(chunk.int64);
      chunk.free();
      chunk = before;
    }
    _state.free();
  }
}
