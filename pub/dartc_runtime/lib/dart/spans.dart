part of 'runtime.dart';

// In a bin of the index the longest span comes first. A span holds the next one,
// its own end, and the last one of those from it on with its length, which is
// only right in the first of these. The highest bit of a mask stands for the
// first bin.

const _wideSpan = 1 << wideBits;

/// The bin for spans of [bytes], which are wide.
int _binOf(int bytes) {
  final zeros = leadingZeros(bytes);
  // The highest bit is the 64th of the leading seven.
  return (bytes << (zeros & 63) >>> 57) - zeros * 64;
}

/// The bit for the one numbered [ordinal] of 64.
int _bitOf(int ordinal) => 1 << (~ordinal & 63);

/// Puts what lies between two addresses into the index if it is a wide span, or
/// before the other spans in chunks while new objects go there.
void keepSpan(int from, int end) {
  if (_spoils) {
    final heap = _Heap(heapState());
    _spoil(from, heap[heapMode] != 0 ? end : _spoiledEnd(heap, from, end));
  }
  if (end - from >= _wideSpan) {
    final heap = _Heap(heapState());
    store64(from + 8, end);
    if (heap[heapMode] == 0) {
      _index(heap, from, end - from);
    } else {
      store64(from, heap[heapScan]);
      heap[heapScan] = from;
    }
  }
}

/// As [keepSpan], where nothing moves.
void keepWide(int from, int end) {
  if (_spoils) _spoil(from, _spoiledEnd(_Heap(heapState()), from, end));
  if (end - from >= _wideSpan) {
    store64(from + 8, end);
    _index(_Heap(heapState()), from, end - from);
  }
}

/// Adds the span at [from], of [bytes], to its bin.
void _index(_Heap heap, int from, int bytes) {
  final index = heap.start + indexPlace(_heapBits), bin = _binOf(bytes);
  var link = index + bin * 8, next = loadInt64(link);
  if (next == 0) {
    final row = bin >> 6, mask = index + row * 8 + indexMasks(_heapBits);
    store64(mask, loadInt64(mask) | _bitOf(bin));
    heap[heapRows] |= _bitOf(row);
  }
  store64(from + 16, from);
  while (next != 0) {
    final length = loadInt64(next + 8) - next, tail = loadInt64(next + 16);
    if (length <= bytes) {
      if (bytes == length) store64(from + 16, tail);
      break;
    }
    link = tail;
    next = loadInt64(tail);
  }
  store64(from, next);
  store64(link, from);
}

/// What a larger arena added is still zero, and an array may count on it.
int _spoiledEnd(_Heap heap, int from, int end) =>
    _smaller(_smaller(end, from + _wideSpan), heap[heapAdded]);

void _spoil(int from, int end) {
  for (var at = from; at < end; at += 8) {
    store64(at, spoiled);
  }
}
