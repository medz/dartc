part of 'runtime.dart';

/// Marks all that the objects on the work stack lead to, until nothing is there.
///
/// An object there is newly marked, and then what it covers is marked and its
/// bytes are counted, or remembered, and then it leaves the list. At most so
/// many threads help, each of which needs so many [bytes] for its places.
void markAll(int most, int bytes) {
  final heap = _Heap(heapState()), start = heap.start;
  final bottom = start + marksEnd(_heapBits), low = _turned(heap.end - start);
  final color = heap[heapEpoch], layouts = heapLayouts();
  var top = heap[heapWorkTop];
  while (top != bottom) {
    top -= 8;
    var object = loadInt64(top);
    if (object & 1 != 0) {
      // One element at a time. The stack then holds no more for a wide array than
      // for a narrow one, and an object is read while it is still near.
      final end = _endOfElements(top - 8, heap._at + heapScanned);
      var at = object - 1;
      object = 0;
      while (at < end && object == 0) {
        object = _found(at, start, bottom, low, color);
        at += 8;
      }
      if (object == 0) {
        top -= 8;
        continue;
      }
      store64(top, at + 1);
      top += 8;
    }
    do {
      final layout = layouts + loadUint32(layouts + loadUint32(object) * 4);
      final limit = layout + 8 + loadUint32(layout + 4) * 4;
      final stride = loadUint32(limit);
      final count = loadInt64(object + (stride != 0 ? countPlace : 0));
      final size =
          loadUint32(layout) +
          stride * count +
          (loadUint8(object + hashPlace) != 0 ? 8 : 0);
      // Marking has armed every new arrival. Only a remembered owner can already
      // be on the stack when a young collection begins.
      if (loadUint8(object + armedPlace) == 0) {
        store8(object + armedPlace, 1);
        heap[heapScanned] += size;
      } else {
        if (_isCommand && heap[heapAlone] < heap.old - heap.untraced) {
          store64(top, object);
          if (shareTrace(top + 8, most, bytes) != 0) {
            top = bottom;
            break;
          }
        }
        heap.old += size;
        if (stride & -9 != 0) heap.untraced += stride * count;
        _cover(bottom - 8, object - start, size);
      }
      if (loadUint32(limit + 4) != 0) {
        final place = heap[heapWaiting] - 8;
        store64(place, object);
        heap[heapWaiting] = place;
      }
      if (stride == 8) {
        final first = object + elementsPlace;
        store64(top, first + count * 8);
        store64(top + 8, first + 1);
        top += 16;
      }
      // The last one that is found needs no place. Go on there.
      final owner = object;
      object = 0;
      for (var at = layout + 8; at < limit; at += 4) {
        final place = owner + loadUint32(at);
        final child = _found(place, start, bottom, low, color);
        if (child == 0) continue;
        if (object != 0) {
          store64(top, object);
          top += 8;
        }
        object = child;
      }
    } while (object != 0);
  }
  heap[heapWorkTop] = bottom;
}

/// Marks what the reference at [slot] names, if that is in the heap and has no
/// mark, and gives its address, or else zero. If it is in a chunk it gets another
/// place, unless a root names it.
int _found(int slot, int start, int bottom, int low, int color) {
  final object = loadInt64(slot), index = _turned(object - start);
  if (!isIndex(index, low)) return 0;
  // The marks lie closer together than the headers, and most are set.
  final marks = loadInt64(bottom - (index >>> 6) * 8 - 8);
  if (marks << (index & 63) < 0) return 0;
  if (loadUint8(object + markPlace) == color) return 0;
  final nooks = nooksPlace(_heapBits) - marksEnd(_heapBits);
  final pins = loadUint32(bottom + (index >>> 12) * 4 + nooks);
  final place = pins != 0 ? move(slot, object) : object;
  if (place != 0) store16(place + armedPlace, color * 256 + 1);
  return place;
}

/// Marks what an object of [bytes] covers, which is so far [from] the start of
/// the heap. A word has the marks of 64 granules, the first in its highest bit.
void _cover(int lines, int from, int bytes) {
  final last = from + bytes - 1;
  final head = -1 >>> (from >>> granuleBits & 63);
  final foot = -1 << (~(last >>> granuleBits) & 63);
  final words = (last >>> 9) - (from >>> 9);
  final at = lines - (from >>> 9) * 8;
  if (words == 0) {
    store64(at, loadInt64(at) | head & foot);
    return;
  }
  store64(at, loadInt64(at) | head);
  final far = at - words * 8;
  store64(far, loadInt64(far) | foot);
  // One word stands for all between the ends, however large the object.
  if (words != 1) store64(at - 8, words - 1 + wideMark);
}
