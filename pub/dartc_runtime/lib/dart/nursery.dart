part of 'runtime.dart';

/// Finds room for [bytes], and gives zero if a collection has to come first.
external int refill(int bytes);

/// Room for an object of [bytes] that moves. This cannot collect, as nothing
/// counts as spent.
external int allocateRoom(int bytes, int tag);

/// Finds the free spans between two addresses, which it adds to the index if
/// their pages also go back to the system. Gives where the last one begins.
external int walkSpans(int from, int end, int gives);

/// Swaps the word [at] a place in the grant with the one aside, or puts zero
/// there if [keep] is that.
void _swap(int at, int keep) {
  const aside = heapAside - heapCursor;
  final now = loadInt64(at), other = loadInt64(at + aside);
  store64(at, other & keep);
  store64(at + aside, now);
}

/// Puts the grant aside and goes on with the one that was, or with none if
/// [keep] is zero. It has all bits set otherwise.
void exchangeGrants(int keep) {
  final heap = _Heap(heapState()), grant = heap._at + heapCursor;
  _swap(grant, keep);
  _swap(grant + 8, keep);
  _swap(grant + 16, keep);
  _swap(grant + 24, keep);
  heap[heapMode] ^= inChunks;
  heap[heapGrant] += 1;
}

/// Finds room as [refill] does, for a small object in the chunks if there are
/// any.
int renew(int bytes) {
  final heap = _Heap(heapState());
  if (heap[heapChunks] == 0) return refill(bytes);
  final fixed = heap[heapFixed];
  final small = fixed != 0 ? 0 : (bytes <= mostMoved ? 1 : 0);
  // The mode has one bit, which tells the same of the grant in use.
  if (small != heap[heapMode] >>> 40) exchangeGrants(-1);
  if (small != 0) {
    // Where nothing has been allocated since the last collection, another one
    // would not help. The objects that stay lie too close.
    final at = refill(bytes);
    if (at | heap[heapSpent] != 0) return at;
    exchangeGrants(-1);
  }
  var found = heap.cursor;
  final after = found + bytes;
  if (after <= heap.limit) {
    heap.cursor = after;
  } else {
    found = refill(bytes);
  }
  if (found != 0 && fixed == 0) exchangeGrants(-1);
  return found;
}

/// The count for the chunk of [address] in the heap from [start] on.
int _nookOf(int start, int address) =>
    start + nooksPlace(_heapBits) + (address - start >> nookBits) * 4;

/// How many chunks new objects have in a program that tests the collector, or
/// zero in all others.
const _testedNooks = int.fromEnvironment('heap.testedChunks');

/// Whether what no longer holds an object gets a word that is no address.
const _spoils = _testedNooks > 0;

/// Gives [object], in a chunk and without a mark until now, another place, and
/// tells the reference at [slot]. Gives zero if it had one already.
int move(int slot, int object) {
  if (loadUint8(object + markPlace) == 255) {
    store64(slot, loadInt64(object + 8));
    return 0;
  }
  final table = heapLayouts();
  final layout = table + loadUint32(table + loadUint32(object) * 4);
  final stride = loadUint32(layout + 8 + loadUint32(layout + 4) * 4);
  final count = loadInt64(stride != 0 ? object + countPlace : object);
  final bytes = loadUint32(layout) + stride * count + 7 & -8;
  final hashed = loadUint8(object + hashedPlace);
  final heap = _Heap(heapState());
  // The place of the former address has to fit in a byte.
  if (hashed * bytes > 255 * 8) {
    final nook = _nookOf(heap.start, object);
    store32(nook, loadUint32(nook) + 1);
    return object;
  }
  final to = _placeOutside(heap, bytes + hashed * 8);
  var at = 0;
  do {
    store64(to + at, loadInt64(object + at));
    at += 8;
  } while (at < bytes);
  if (hashed != 0) {
    store64(to + bytes, object);
    store8(to + hashPlace, bytes >> 3);
  }
  if (_spoils) {
    for (var at = 8; at < bytes; at += 8) {
      store64(object + at, spoiled);
    }
  }
  store64(object + 8, to);
  store8(object + markPlace, 255);
  store64(slot, to);
  return to;
}

/// Finds [bytes] in the old space for an object that moves, in a gap if it is
/// small and otherwise in a wide span.
int _placeOutside(_Heap heap, int bytes) {
  if (bytes < mostInGap) {
    var gap = heap[heapGap], end = heap[heapGapEnd];
    while (true) {
      final after = gap + bytes;
      if (after <= end) {
        heap[heapGap] = after;
        return gap;
      }
      gap = heap[heapGaps];
      if (gap == 0) break;
      end = loadInt64(gap + 8);
      heap[heapGaps] = loadInt64(gap);
      heap[heapGap] = gap;
      heap[heapGapEnd] = end;
    }
  }
  return allocateRoom(bytes, 0);
}

/// Keeps the chunks in which fewer than [most] objects stay, and gives how many
/// those are. New objects go into their free spans.
int keepNooks(int most) {
  final heap = _Heap(heapState());
  final start = heap.start, count = heap[heapChunks];
  var kept = 0;
  for (var i = 0; i < count; i++) {
    final nook = loadInt64(heap._at + i * 8 + heapNooks);
    final place = _nookOf(start, nook);
    final keeps = loadUint32(place) < most ? 1 : 0;
    store32(place, keeps);
    store64(heap._at + kept * 8 + heapNooks, nook);
    if (keeps != 0) {
      final end = nook + (1 << nookBits);
      keepSpan(walkSpans(nook, end, 0), end);
    }
    kept += keeps;
  }
  heap[heapChunks] = kept;
  return kept;
}

/// Lists the gaps among the objects that just got their marks, if many of them
/// died. Objects that move fill them until the next search for spans.
void keepGaps() {
  final heap = _Heap(heapState());
  heap[heapGap] = 0;
  heap[heapGapEnd] = 0;
  final cursor = heap.cursor, limit = heap.limit, spent = heap[heapSpent];
  // Where all is spent, the search ends with the narrow spans.
  heap[heapSpent] = inChunks;
  var first = 0;
  if (heap[heapSparse] != 0) {
    while (true) {
      final gap = refill(shortestSpan);
      if (gap == 0) break;
      store64(gap, first);
      store64(gap + 8, heap.limit);
      first = gap;
    }
  }
  heap[heapGaps] = first;
  heap.cursor = cursor;
  heap[heapGrant] += 1;
  heap[heapLimit] = limit;
  heap[heapSpent] = spent;
}
