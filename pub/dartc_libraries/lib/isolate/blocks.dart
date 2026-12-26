part of 'internal.dart';

/// Tells of the bytes of a large array in the last message of an isolate. They
/// are not among the copies but have memory of C of their own, so that their
/// pages can move there and from there to an array of the receiver. This has the
/// class of an array. Its elements are the address of that memory, where the
/// bytes start there, their count and at last the array.
abstract final class _Block() {
  /// The least size of the array. Few bytes are copied faster.
  static const _least = 1 << 18;

  static const _memory = _elementsStart;
  static const _start = _elementsStart + 8;
  static const _count = _elementsStart + 16;
  static const _array = _elementsStart + 24;
  static const _bytes = 32;

  static int arrayOf(int block) => loadInt64(block + _array);

  /// Sets the one at [block] for the [array], with room for its bytes.
  static void make(int block, int array) {
    final count = loadInt64(array + _countStart);
    final memory = needMemory(count + pageBytes);
    store64(block + _memory, memory);
    store64(block + _start, _placeAs(memory, array + _elementsStart));
    store64(block + _count, count);
    store64(block + _array, array);
  }

  /// Takes the bytes from the array. Nobody uses them there again.
  static void fill(int block) => takeMemory(
    loadInt64(block + _start),
    arrayOf(block) + _elementsStart,
    loadInt64(block + _count),
  );

  /// A new array that [open] can fill.
  static Object? arrayFor(int block) {
    final count = loadInt64(block + _count);
    final room = addressOf(Bytes.unset(count + pageBytes));
    final first = _placeAs(room, loadInt64(block + _start));
    final array = first - _elementsStart;
    // The array can be anywhere in memory that nothing else refers to.
    final tag = loadUint32(room - _elementsStart);
    store64(array, tag);
    store64(array + _wordBytes, 0);
    store64(array + _countStart, count);
    // What follows the bytes in the last word is zero.
    store64(first + _aligned(count) - _wordBytes, 0);
    return valueOf(array);
  }

  /// Gives the bytes to the [array].
  static void open(int block, int array) {
    final count = loadInt64(block + _count);
    takeMemory(array + _elementsStart, loadInt64(block + _start), count);
    freeMemory(loadInt64(block + _memory));
    store64(block + _array, array);
  }

  /// The first address from [address] on that is as far from the start of a page
  /// as [other].
  static int _placeAs(int address, int other) =>
      address + (other - address & pageBytes - 1);
}
