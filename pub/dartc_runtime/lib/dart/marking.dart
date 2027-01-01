part of 'runtime.dart';

/// Marks all that the objects on the work stack of the heap with this [state]
/// lead to, until nothing is there.
///
/// An object there is newly marked, and then what it covers is marked and its
/// bytes are counted, or remembered, and then it leaves the list. At most so
/// many threads help, each of which needs so many [bytes] for its places.
void markAll(int state, int most, int bytes) {
  final heap = _Heap(state), start = heap.start;
  final bottom = start + marksEnd(_heapBits), low = _turned(heap.end - start);
  final color = heap[heapEpoch], header = color * 256 + 1;
  var top = heap[heapWorkTop];
  next:
  while (top != bottom) {
    var object = loadInt64(top - 8);
    if (object & 1 != 0) {
      // One element at a time. The stack then holds no more for a wide array than
      // for a narrow one, and an object is read while it is still near.
      final end = _endOfElements(top - 16, heap._at + heapScanned);
      var at = object - 1;
      do {
        if (at >= end) {
          top -= 16;
          continue next;
        }
        object = _found(at, start, bottom, low, color, header);
        at += 8;
      } while (object == 0);
      store64(top - 8, at + 1);
    } else {
      top -= 8;
    }
    scan:
    while (true) {
      // Marking arms what is new. Only a remembered owner can lack that.
      if (loadUint8(object + armedPlace) != 0 &&
          heap[heapAlone] < heap.old - heap.untraced) {
        store64(top, object);
        if (shareTrace(top + 8, most, bytes) != 0) {
          top = bottom;
          continue next;
        }
      }
      final layout = _layoutOf(object);
      final limit = layout + 8 + loadUint32(layout + 4) * 4;
      final stride = loadUint32(limit);
      var size = loadUint32(layout);
      if (loadUint8(object + hashPlace) != 0) size += 8;
      if (stride != 0) {
        final elements = stride * loadInt64(object + countPlace);
        size += elements;
        if (stride == 8) {
          final first = object + elementsPlace;
          store64(top, first + elements);
          store64(top + 8, first + 1);
          top += 16;
        } else if (loadUint8(object + armedPlace) != 0) {
          heap.untraced += elements;
        }
      }
      if (loadUint8(object + armedPlace) != 0) {
        heap.old += size;
        _cover(bottom, object - start, size);
      } else {
        store8(object + armedPlace, 1);
        heap[heapScanned] += size;
      }
      if (loadUint32(limit + 4) != 0) _awaitEnd(heap, object);
      var at = layout + 8;
      while (at < limit) {
        final place = object + loadUint32(at);
        at += 4;
        final child = _found(place, start, bottom, low, color, header);
        if (child == 0) continue;
        if (at == limit) {
          // The last one needs no place.
          object = child;
          continue scan;
        }
        store64(top, child);
        top += 8;
      }
      break;
    }
  }
  heap[heapWorkTop] = bottom;
}

/// Where the table of layouts describes the type of [object].
int _layoutOf(int object) {
  final table = heapLayouts();
  return table + loadUint32(table + loadUint32(object) * 4);
}

/// Puts [object], which has weak references, where the end of marking looks.
void _awaitEnd(_Heap heap, int object) {
  final place = heap[heapWaiting] - 8;
  store64(place, object);
  heap[heapWaiting] = place;
}

/// Marks what the reference at [slot] names, if that is in the heap and has no
/// mark, and gives its address, or else zero. If it is in a chunk it gets another
/// place, unless a root names it.
int _found(int slot, int start, int bottom, int low, int color, int header) {
  final object = loadInt64(slot), index = _turned(object - start);
  if (!isIndex(index, low)) return 0;
  // The marks lie closer together than the headers, and most are set.
  final marks = loadInt64(bottom - (index >>> 6) * 8 - 8);
  if (marks << (index & 63) < 0) return 0;
  if (loadUint8(object + markPlace) == color) return 0;
  final nooks = nooksPlace(_heapBits) - marksEnd(_heapBits);
  final pins = loadUint32(bottom + (index >>> 12) * 4 + nooks);
  final place = pins != 0 ? move(slot, object) : object;
  if (place == 0) return 0;
  store16(place + armedPlace, header);
  return place;
}

/// Marks what an object of [bytes] covers, which is so far [from] the start of
/// the heap. A word has the marks of 64 granules, the first in its highest bit.
void _cover(int bottom, int from, int bytes) {
  final last = from + bytes - 1;
  final foot = -1 << (~(last >>> granuleBits) & 63);
  final words = (last >>> 9) - (from >>> 9);
  final at = bottom - (from >>> 9) * 8;
  var head = -1 >>> (from >>> granuleBits & 63);
  if (words == 0) {
    head &= foot;
  } else {
    final far = at - words * 8;
    store64(far - 8, loadInt64(far - 8) | foot);
    // One word stands for all between the ends, however large the object.
    if (words != 1) store64(at - 16, words - 1 + wideMark);
  }
  store64(at - 8, loadInt64(at - 8) | head);
}
