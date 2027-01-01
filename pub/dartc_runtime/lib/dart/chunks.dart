part of 'runtime.dart';

const _nookBytes = 1 << nookBits;

/// How much new objects may take in chunks. The pages that the program had
/// before in the arena cost nothing more, so they may use those too. A part is
/// for what lies too far apart, or the arena would grow for the chunks each
/// time. A small arena cannot spare much. What is too large for a chunk gets no
/// more than the budget, as it often finds no span and takes new pages.
int _chunkBudget(_Heap heap) {
  final used = heap.end - heap.start - heap[heapIdle];
  final part = used >>> 3;
  final apart = used < nearNooks * _nookBytes ? part : part * 2;
  return _larger(heap[heapBudget], used - (heap.old + apart));
}

int _larger(int a, int b) => a < b ? b : a;
int _smaller(int a, int b) => a < b ? a : b;

/// The arena may grow by one part of so many for chunks that would find a place
/// if what lives did not lie so far apart.
const _leastShare = 8;

/// By how many bits to shift what the program may use for what it cannot reach
/// at the narrow ends of spans.
const _narrowBits = 4;

/// Takes chunks out of the free spans that were just gathered. New objects go
/// there from now on. The arena grows for those that find none, but not where
/// objects just lie too far apart in it: then there are fewer chunks, or none if
/// most of them find no span.
void armNooks() {
  final heap = _Heap(heapState());
  final budget = _chunkBudget(heap), again = heap[heapReread] * 4;
  final near = _smaller(budget >>> 1, nearNooks * _nookBytes);
  final most = _smaller(budget, mostNooks * _nookBytes);
  final wanted = _testedNooks > 0
      ? _smaller(_testedNooks, mostNooks) * _nookBytes
      : _smaller(_larger(near, again), most) & -_nookBytes;
  // Fewer and larger collections are better than such as read much again. And no
  // chunk lies in the upper half of the reservation.
  final isVain = _testedNooks == 0 && wanted * 3 < again;
  final late = heap.end - heap.start >>> _heapBits - 1;
  if (heap[heapStill] | heap[heapRests] | late != 0 || isVain) return;

  var left = wanted, size = wanted, count = 0;
  do {
    var at = refill(size + _nookBytes);
    if (at == 0) {
      final half = size >>> 1 & -_nookBytes;
      if (half != 0) {
        size = half;
        continue;
      }
      // The chunks may come on top of what the program may use. Beyond that the
      // arena grows for them only by a small part of it, all in all.
      final usable = heap.old + budget, arena = heap.end - heap.start;
      final needed = usable + (usable >>> _narrowBits) + wanted - left;
      final grown = heap[heapGrown] + left;
      if (needed < arena) {
        if (_testedNooks == 0 && arena < grown * _leastShare) {
          if (left * 2 <= wanted) break;
          _spendGrant(heap);
          return _leaveNooks(heap, count);
        }
        heap[heapGrown] = grown;
      }
      size = left;
      // This cannot collect, as nothing counts as spent.
      heap[heapSpent] = -inChunks;
      at = allocateRoom(size + _nookBytes, 0);
    }
    // There is room for one more, and the index gets the rest of it.
    final start = heap.start;
    var nook = start + (at - start + _nookBytes - 1 & -_nookBytes);
    final to = nook + size;
    keepSpan(at, nook);
    keepSpan(to, at + size + _nookBytes);
    do {
      store64(heap._at + count * 8 + heapNooks, nook);
      count++;
      nook += _nookBytes;
    } while (nook < to);
    left -= size;
    size = _smaller(size, left);
  } while (left != 0);
  _enterNooks(heap, count);
}

/// Counts only the grant in use as spent.
void _spendGrant(_Heap heap) => heap[heapSpent] = heap.limit - heap.cursor;

/// Lets new objects go into the first [count] chunks.
void _enterNooks(_Heap heap, int count) {
  // What moves goes only into wide spans and gaps. Marks come and go meanwhile.
  keepGaps();
  heap[heapScan] = -1 >>> 1;
  heap[heapChunks] = count;
  heap[heapArmed] = count;
  _spendGrant(heap);
  heap[heapAdded] = -1 >>> 1;
  exchangeGrants(0);
  keepNooks(1);
}

/// Puts the first [count] chunks back into the index, those that follow each
/// other as one span.
void _leaveNooks(_Heap heap, int count) {
  var from = 0, to = 0;
  for (var i = 0; i < count; i++) {
    final nook = loadInt64(heap._at + i * 8 + heapNooks);
    if (nook != to) {
      keepSpan(from, to);
      from = nook;
    }
    to = nook + _nookBytes;
  }
  keepSpan(from, to);
}
