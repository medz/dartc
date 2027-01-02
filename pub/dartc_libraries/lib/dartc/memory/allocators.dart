part of '../memory.dart';

/// The memory of the process, as `malloc` and `free` of C give and take it:
///
/// ```dart
/// final nodes = memory<Node>(100);
/// memory.free(nodes);
/// ```
///
/// It holds anything at first. Any thread can give it back, once. Memory of
/// another allocator goes back only there.
const memory = _Memory();

final class const _Memory() implements Allocator {
  /// The start of [byteCount] bytes, a multiple of 16. Throws an [ArgumentError]
  /// if there are not so many, or if [alignment] is more than 16.
  @override
  Pointer<T> allocate<T extends NativeType>(int byteCount, {int? alignment}) =>
      _given(_take(byteCount, alignment));

  /// Memory for [count] values. Throws an [ArgumentError] if there is not so much.
  Pointer<T> call<T extends SizedNativeType>([int count = 1]) =>
      _given(machine.allocateMemory(_bytesOf<T>(count)));

  /// Like [call], but gives [nullptr] instead of throwing.
  Pointer<T> tryAllocate<T extends SizedNativeType>([int count = 1]) =>
      .fromAddress(machine.allocateMemory(_bytesOf<T>(count)));

  /// Does nothing for [nullptr].
  @override
  void free(Pointer pointer) => machine.freeMemory(pointer.address);

  static int _take(int bytes, int? alignment) =>
      (alignment ?? 1) > 16 ? 0 : machine.allocateMemory(bytes);
}

/// The bytes of [count] values, or a number that no allocator has so many of.
int _bytesOf<T extends SizedNativeType>(int count) =>
    count >>> 48 == 0 ? count * _widthOf<T>() : -1;

Pointer<T> _given<T extends NativeType>(int address) =>
    address == 0 ? _lacking() : .fromAddress(address);

Never _lacking() => throw ArgumentError('There is no such memory.');

/// Memory that all goes back at once.
///
/// This is for many small pieces that are done with together: to take one costs
/// a few instructions, and none goes back alone. What it gave is gone after
/// [close]. One thread at a time may use it.
///
/// ```dart
/// final arena = Arena.open();
/// final node = arena<Node>();
/// arena.close();
/// ```
///
/// `package:ffi` has another class of this name, so hide one of them where both
/// are imported. While a program runs this is a pointer, and `is Arena` is true
/// for any.
extension type const Arena._(Pointer<_Pieces> _state) {
  static const _first = 1 << 16, _largest = 1 << 22;

  /// One that takes more memory of the process as it needs it. Throws an
  /// [ArgumentError] if there is none.
  factory open() {
    final start = memory.allocate<Uint8>(_first);
    final arena = Arena.over(Slice(start, _first));
    arena._state.ref
      ..last = start.address
      ..size = 2 * _first;
    return arena;
  }

  /// One that has only the memory of [room], and keeps 40 bytes of it or less for
  /// itself. Throws an [ArgumentError] if these are not there.
  factory over(Slice<Uint8> room) {
    final start = room.start.address, state = start + 7 & -8;
    final pieces = state + sizeOf<_Pieces>(), end = start + room.length;
    if (pieces > end) _lacking();
    final arena = Arena._(.fromAddress(state));
    arena._state.ref
      ..next = pieces
      ..end = end
      ..last = 0
      ..size = 0;
    return arena;
  }

  /// Memory for [count] values, at a multiple of eight, which stays until
  /// [close]. It holds anything. No values may have the address of the next
  /// piece. Throws an [ArgumentError] if there is not so much, after which the
  /// arena goes on as before.
  Pointer<T> call<T extends SizedNativeType>([int count = 1]) =>
      _given(_take(_bytesOf<T>(count)));

  /// Like [call], but gives [nullptr] instead of throwing.
  Pointer<T> tryAllocate<T extends SizedNativeType>([int count = 1]) =>
      .fromAddress(_take(_bytesOf<T>(count)));

  /// This for what takes any allocator. It makes an object, and its `free` does
  /// nothing.
  Allocator get allocator => _ArenaAllocator(this);

  int _take(int bytes) {
    final at = _state.ref.next;
    if (bytes < 0 || bytes > _state.ref.end - at) return _grow(bytes);
    _state.ref.next = at + (bytes + 7 & -8);
    return at;
  }

  /// A large piece has a chunk of its own, so that the rest of the last one
  /// stays in use. Each chunk starts with the address of the one before it.
  int _grow(int bytes) {
    final size = _state.ref.size;
    if (bytes < 0 || size == 0) return 0;
    final isLarge = bytes > size >> 2;
    final chunk = machine.allocateMemory(isLarge ? bytes + 16 : size);
    if (chunk == 0) return 0;
    machine.store64(chunk, _state.ref.last);
    _state.ref.last = chunk;
    if (!isLarge) {
      _state.ref
        ..next = chunk + 16 + (bytes + 7 & -8)
        ..end = chunk + size;
      if (size < _largest) _state.ref.size = 2 * size;
    }
    return chunk + 16;
  }

  /// Gives back all pieces and the arena itself, once. That of [Arena.over] has
  /// nothing to give back.
  void close() {
    final first = _state.address;
    var chunk = _state.ref.last;
    if (chunk == 0) return;
    while (chunk != first) {
      final before = machine.loadInt64(chunk);
      machine.freeMemory(chunk);
      chunk = before;
    }
    machine.freeMemory(first);
  }
}

/// How an [Arena] starts.
// ignore: use_primary_constructors
final class _Pieces extends Struct {
  /// Where the next piece goes, and the end of the chunk for that.
  @Int64()
  external int next;
  @Int64()
  external int end;

  /// The last chunk, and the size of the next one. Both are zero if the arena
  /// has only what it got.
  @Int64()
  external int last;
  @Int64()
  external int size;
}

final class _ArenaAllocator(final Arena _arena) implements Allocator {
  @override
  Pointer<T> allocate<T extends NativeType>(int byteCount, {int? alignment}) =>
      _given((alignment ?? 1) > 8 ? 0 : _arena._take(byteCount));

  @override
  void free(Pointer pointer) {}
}
