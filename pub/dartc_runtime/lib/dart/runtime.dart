/// The functions of the runtime that are written in Dart. The build of dartc
/// compiles them for each target, and dartc puts the code into programs.
///
/// They run between two instructions of a program, so none may throw or make an
/// object by itself. A collection keeps in its place only what a reference in a
/// frame names, so an address in an object holds until the next call that
/// collects. The build checks all of that.
library;

import 'package:dartc_libraries/primitives.dart';

import '../src/heap_words.dart';

/// The address of the first element of [array].
external int payloadOf(HeapObject array);

/// Moves [count] bytes between addresses that do not overlap.
external void moveBytes(int to, int from, int count);
external void fillBytes(int at, int byte, int count);

external HeapObject allocateUnset(int count, int tag);
external HeapObject allocateReferences(int count, int tag);

/// The addresses of the state of the heap and of what tells for each tag the
/// layout of its objects.
external int heapState();
external int heapLayouts();

extension type const _Heap(int _at) {
  int get start => loadInt64(_at + heapStart);
  int get cursor => loadInt64(_at + heapCursor);
  set cursor(int to) => store64(_at + heapCursor, to);
  int get limit => loadInt64(_at + heapLimit);
  int get old => loadInt64(_at + heapOld);
  set old(int bytes) => store64(_at + heapOld, bytes);
  int get untraced => loadInt64(_at + heapUntraced);
  set untraced(int bytes) => store64(_at + heapUntraced, bytes);
}

/// An array, by its address.
extension type const _Array._(int _at) {
  new(HeapObject array) : this._(payloadOf(array) - elementsPlace);

  int get tag => loadUint32(_at);

  /// Whether a collection found it.
  bool get isMarked => loadUint8(_at + markPlace) != 0;
  int get count => loadInt64(_at + countPlace);
  set count(int to) => store64(_at + countPlace, to);

  /// Where it ends with [count] elements of 1 << [shift] bytes.
  int endOf(int count, int shift) =>
      _at + ((count << (shift & 63)) + elementsPlace + 7 & -8);
}

/// Gives [array], which has a [tag], or a new one a larger [count]. A count
/// shifted by [shift] gives bytes, of which it keeps the first [used]. If that
/// is not zero, there are references, and those beyond the kept ones are null.
/// If it [releases] an array that does not grow where it is, nobody reads that
/// after this.
///
/// What was allocated last grows where it is, as far as the grant has room. The
/// marks of an array that a collection found do not cover what it would add, so
/// such a one moves.
HeapObject growStorage(
  HeapObject array,
  int tag,
  int count,
  int used,
  int shift,
  bool releases,
) {
  final old = _Array(array);
  if (!old.isMarked) {
    final heap = _Heap(heapState());
    final from = old.count, added = count - from;
    final end = old.endOf(from, shift);
    if (end == heap.cursor && heap.limit - end >> (shift & 63) >= added) {
      final after = old.endOf(count, shift);
      heap.cursor = after;
      old.count = count;
      if (shift != 0) fillBytes(end, 0, after - end);
      return array;
    }
  }
  final other = shift == 0
      ? allocateUnset(count, tag)
      : allocateReferences(count, tag);
  moveBytes(payloadOf(other), payloadOf(array), used);
  if (releases) releaseStorage(array);
  return other;
}

/// The objects of the heap have up to 1 << [_heapBits] bytes.
const _heapBits = int.fromEnvironment('heap.bits');

/// The highest [marks] of a word, moved so that they end with that of the byte
/// [at] from the start of the heap.
int _endingAt(int marks, int at) => marks << (~(at >> granuleBits) & 63);

/// Gives back what [object], an array, holds before a collection finds that it
/// is dead. Its header stays, for a stale root may still name it, and says that
/// there are no elements.
///
/// Only a marked array takes part in anything: the next collection passes over
/// a fresh one, and one outside the arena has no color. The marks go from the
/// second word of them on, which leaves the header its own. No other granule
/// gets a mark: that would shorten a wide span, which has been handed out by
/// its bounds, to a narrow one, which the search by marks takes for unused.
/// And threads that trace together take the first mark of an object for a sign
/// that another of them has it.
///
/// A part of the array may still be on the work stack, whose entry then finds
/// no end. Until it is taken nothing live may get this storage, whose mark would
/// pass for that end. It does not: what such an array leaves is wide, and wide
/// spans are only gathered at the end of a collection.
void releaseStorage(HeapObject object) {
  final array = _Array(object);
  if (!array.isMarked) return;
  final table = heapLayouts();
  final layout = table + loadUint32(table + array.tag * 4);
  final stride = loadUint32(layout + 8 + loadUint32(layout + 4) * 4);
  final bytes = stride * array.count;
  array.count = 0;
  final heap = _Heap(heapState());
  heap.old -= bytes;
  final others = stride == 8 ? 0 : bytes;
  heap.untraced -= others;

  final start = heap.start;
  final first = array._at - start, last = first + bytes + elementsPlace - 1;
  // Each word of marks is for 64 granules.
  final next = (first >>> granuleBits + 6) + 1;
  final to = last >>> granuleBits + 6;
  if (to < next) return;
  final marks = start + marksEnd(_heapBits) - 8;
  final near = marks - next * 8, far = marks - to * 8;
  // Only marks below that of the last byte are those of others.
  store64(far, loadInt64(far) & _endingAt(1, last) - 1);
  // The next word stood for all between, where parts can be remembered. The
  // collector finds then that those have no end.
  for (var at = far; at < near;) {
    at += 8;
    store64(at, 0);
  }
  // The header may reach two granules into the word.
  store64(near, loadInt64(near) | _endingAt(3 << 62, first));
}
