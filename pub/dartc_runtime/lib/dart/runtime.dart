/// The functions of the runtime that are written in Dart. The build of dartc
/// compiles them for each target, and dartc puts the code into programs.
///
/// They run between two instructions of a program, so none may throw or make an
/// object by itself. A collection keeps in its place only what a reference in a
/// frame names, so an address in an object holds until the next call that
/// collects. The build checks all of that.
library;

import 'dart:math' show sqrt;

import 'package:dartc_ir/tags.dart';
import 'package:dartc_libraries/primitives.dart';

import '../src/heap_words.dart';
import '../src/isolate_words.dart';
import '../src/pool_words.dart';

part 'barrier.dart';
part 'capacity.dart';
part 'chunks.dart';
part 'frames.dart';
part 'handlers.dart';
part 'isolates.dart';
part 'libraries.dart';
part 'marking.dart';
part 'nursery.dart';
part 'overflow.dart';
part 'program_threads.dart';
part 'refill.dart';
part 'settling.dart';
part 'spans.dart';
part 'threads.dart';
part 'tracing.dart';

/// Whether this asks the kernel, or the C library for the threads of that.
bool get _isLinux => !isDarwin && !isWindows;

/// The address of the first element of [array].
external int payloadOf(HeapObject array);

/// The address of [count] words in the frame of the function.
external int stackWords(int count);

/// [value], which is not negative, divided by [by], which is not zero.
external int quotient(int value, int by);

/// Calls the code at [address], which neither throws nor makes an object.
external int callWith(int address, int argument);

external HeapObject allocateUnset(int count, int tag);
external HeapObject allocateReferences(int count, int tag);

/// The addresses of the state of the heap and of what tells for each tag the
/// layout of its objects.
external int heapState();
external int heapLayouts();

extension type const _Heap(int _at) {
  int operator [](int place) => loadInt64(_at + place);
  void operator []=(int place, int value) => store64(_at + place, value);

  int get start => loadInt64(_at + heapStart);
  int get end => loadInt64(_at + heapEnd);
  int get largest => loadInt64(_at + heapLargest);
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

/// A String, by its address.
extension type const _Text(int _at) {
  new of(HeapObject text) : this(payloadOf(text) - elementsPlace);

  int get tag => loadUint32(_at);
  int get size => loadInt64(_at + countPlace);
  set size(int bytes) => store64(_at + countPlace, bytes);
  int get units => _at + elementsPlace;
}

/// The text of [count] Strings, whose addresses are in the words at [parts].
/// The caller keeps them alive. There is one, and the result is wide if any
/// is.
HeapObject joinStrings(int parts, int count) {
  final end = parts + count * 8;
  var at = parts, units = 0, shift = 0;
  do {
    final part = _Text(loadInt64(at)), wide = part.tag - narrowTag;
    units += part.size >>> (wide & 63);
    shift |= wide;
    at += 8;
  } while (at != end);
  final size = units << (shift & 63);
  final text = allocateUnset(size, narrowTag + shift);
  if (shift != 0) {
    var to = 0;
    at = parts;
    do {
      to += copyString(_Text.of(text)._at, to, loadInt64(at));
      at += 8;
    } while (at != end);
  } else {
    _joinNarrow(parts, end, payloadOf(text) + size);
  }
  // The first part of narrow ones can have covered it.
  _Text.of(text).size = size;
  return text;
}

/// A part of more bytes than this is copied by a call, which then takes less
/// time than a loop over its words.
const _called = 64;

/// Copies narrow Strings, whose addresses are in the table from [parts] to
/// [end], from the last one to the first, so that they end at [to].
///
/// A word that ends with a part covers up to eight units. What it has before
/// them is there to be read, as each String has a header, and the part before
/// writes over it, or whoever made the text over its size. The words before
/// that one are copied from the first on.
void _joinNarrow(int parts, int end, int to) {
  var at = end, last = to;
  do {
    at -= 8;
    final part = _Text(loadInt64(at)), size = part.size, start = last - size;
    if (size > 8) {
      if (size > _called) {
        moveBytes(start, part.units, size);
        last = start;
        continue;
      }
      var from = part.units, next = start;
      do {
        store64(next, loadInt64(from));
        from += 8;
        next += 8;
      } while (next < last - 8);
    }
    store64(last - 8, loadInt64(part.units + size - 8));
    last = start;
  } while (at != parts);
}

/// Copies all of [part] into [text], which is being built, from byte [at] on.
/// Only a narrow String can go into a wide one with a different width. Gives
/// how many bytes it wrote.
int copyString(int text, int at, int part) {
  final from = _Text(part), size = from.size, source = from.units;
  final to = _Text(text).units + at;
  if (from.tag != _Text(text).tag) {
    for (var i = 0; i < size; i++) {
      final unit = loadUint8(source + i);
      store16(to + 2 * i, unit);
    }
    return 2 * size;
  }
  // Two accesses, which may overlap, cover each size from their width to twice
  // it.
  if (size > 16) {
    moveBytes(to, source, size);
  } else if (size >= 8) {
    final first = loadInt64(source), last = loadInt64(source + size - 8);
    store64(to, first);
    store64(to + size - 8, last);
  } else if (size >= 4) {
    final first = loadUint32(source), last = loadUint32(source + size - 4);
    store32(to, first);
    store32(to + size - 4, last);
  } else if (size > 0) {
    // Three bytes also have one in the middle.
    final middle = size >>> 1, between = loadUint8(source + middle);
    final first = loadUint8(source), last = loadUint8(source + size - 1);
    store8(to + middle, between);
    store8(to, first);
    store8(to + size - 1, last);
  }
  return size;
}
