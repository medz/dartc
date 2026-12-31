part of 'runtime.dart';

// In a bin of the index the longest span comes first. A span holds the next one,
// its own end, and the last one of those from it on with its length, which is
// only right in the first of these. The highest bit of a mask stands for the
// first bin.

const _wideSpan = 1 << wideBits;

/// The bin for spans of [bytes]. The index has one if they are wide.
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

/// Tells the system what it may do with the memory of pages.
external int adviseSystem(int from, int bytes, int advice);

/// Indexes the wide spans after a collection. What follows the last mark becomes
/// the grant, however little it is, where growth can extend it in place. No
/// other span reaches into it.
///
/// The arena ends sooner if there is nothing where the program does without.
void gatherSpans(int gives) {
  final heap = _Heap(heapState());
  final tail = walkSpans(heap.start, heap.end, gives);
  heap[heapLastMark] = tail;
  final start = heap.start, end = heap.end, idle = heap[heapIdle];
  final used = start + (tail - start + chunkBytes - 1 & -chunkBytes);
  final least = _larger(used, end - idle), less = end - least;
  _grant(heap, tail, tail, least, 0);
  if (less > 0) {
    heap[heapIdle] = idle - less;
    heap[heapEnd] = least;
    _discard(least, less);
  }
}

/// Indexes each wide span between two addresses that begin a word of marks, and
/// gives where the last object ends before the second one. A span covers a whole
/// word, so a look at the words finds them all. If [gives] is not zero, the
/// system gets the pages in them back.
int walkSpans(int from, int end, int gives) {
  final start = _Heap(heapState()).start;
  final lines = start + marksEnd(_heapBits) - 8;
  final first = lines - (from - start >>> 6),
      stop = lines - (end - start >>> 6);
  var at = first;
  while (true) {
    while (true) {
      if (at <= stop) return end - trailingZeros(loadInt64(stop + 8)) * 8;
      final word = loadInt64(at);
      if (word == 0) break;
      // The shift drops the mark, and leaves how many words the object covers.
      at -= word >>> 61 == wideMark >>> 61 ? word << 3 : 8;
    }
    // The span begins after the last mark of the word before.
    final before = at != first ? loadInt64(at + 8) : 1;
    final p = start + (lines - at) * 64 - trailingZeros(before) * 8;
    var to = at, following = 0;
    do {
      to -= 8;
      if (to <= stop) return p;
      following = loadInt64(to);
    } while (following == 0);
    at = to;
    final q = start + (lines - at) * 64 + leadingZeros(following) * 8;
    keepSpan(p, q);
    // The links of the index are at the start of a span. A chunk is a multiple
    // of the pages of every system.
    final low = p + chunkBytes + 23 & -chunkBytes;
    final bytes = (q & -chunkBytes) - low;
    if (bytes > 0 && gives != 0) _discard(low, bytes);
  }
}

/// Gives the memory of whole pages back. What they hold after that can be zeros
/// or not.
void _discard(int from, int bytes) {
  if (isDarwin) {
    // What macOS takes with advice counts as resident until others need it.
    mapPages(from, bytes, 3, 0x1012, -1, 0);
  } else {
    adviseSystem(from, bytes, 4); // MADV_DONTNEED
  }
}
