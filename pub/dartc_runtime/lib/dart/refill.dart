part of 'runtime.dart';

/// Finds room for an object of [bytes], or gives zero.
///
/// Small objects go into the narrow spans, one after the other as the marks
/// tell them, and only then into the wide ones, which large objects need. The
/// search does not touch a span before the object that it finds it for. What
/// is left of a narrow span stays unused until the next collection.
int refill(int bytes) {
  final heap = _Heap(heapState());
  return heap[heapMode] != 0 ? _refillInChunks(heap, bytes) : refillOld(bytes);
}

/// Objects in chunks are small. What is left of a span there waits for the next
/// collection.
int _refillInChunks(_Heap heap, int bytes) {
  var span = heap[heapScan];
  while (span != 0) {
    final next = loadInt64(span), end = loadInt64(span + 8);
    final after = span + bytes;
    if (after <= end) {
      heap[heapScan] = next;
      _grant(heap, span, after, end, heap.limit - heap.cursor);
      if (_spoils) heap[heapLimit] = _smaller(end, after + _testedSlack);
      return span;
    }
    span = next;
  }
  return 0;
}

/// Where the collector is tested, what new objects get beyond the first one.
const _testedSlack = 8 * _testedNooks;

/// Makes the span from [from] to [end] the grant, of which what is before
/// [cursor] is taken. The last one still had [rest], which goes back.
void _grant(_Heap heap, int from, int cursor, int end, int rest) {
  heap.cursor = cursor;
  heap[heapGrant] += 1;
  heap[heapSpent] += end - from - rest;
  heap[heapLimit] = end;
}

/// As [refill], outside of chunks.
int refillOld(int bytes) {
  final heap = _Heap(heapState());
  final start = heap.start, tail = heap[heapLastMark];
  final cursor = heap.cursor, limit = heap.limit, rest = limit - cursor;
  var found = bytes < _wideSpan ? _takeNarrow(heap, start, tail, bytes) : 0;
  var from = found, after = found + bytes, to = 0;
  if (found != 0) {
    to = heap[heapScan];
  } else {
    final end = heap.end;
    // What may still be used before the next collection.
    final gone = heap.old + heap[heapIdle] + heap[heapSpent];
    final left = end - start - gone + rest;
    if (left > 0) found = _takeWide(heap, start + indexPlace(_heapBits), bytes);
    if (found != 0) {
      from = found;
      to = loadInt64(from + 8);
      // Once no narrow span is left, small objects may break up a wide one. The
      // rest of it goes back otherwise, unless it is narrow. Then the larger of
      // it and what is left of the grant serves the next small objects.
      after = from + bytes;
      final more = to - after;
      if (more < _wideSpan
          ? rest >= more
          : bytes >= _wideSpan || heap[heapScan] < tail) {
        heap[heapSpent] += bytes;
        keepSpan(after, to);
        return from;
      }
      final cut = _smaller(to, from + _larger(bytes, left & -8));
      keepSpan(cut, to);
      to = cut;
    } else {
      // Growth extends the grant, so that has to end where the arena does.
      if (limit == end) return 0;
      keepSpan(cursor, limit);
      from = end;
      after = end;
      to = end;
    }
  }
  _grant(heap, from, after, to, rest);
  // Without chunks, new objects get little at once here too.
  if (_spoils && heap[heapChunks] == 0) {
    heap[heapLimit] = _smaller(to, after + _testedSlack);
  }
  return found;
}

/// The next narrow span with room for [bytes], or zero if there is none before
/// [tail] or a wide one has to do. The search goes on where it ends.
///
/// An array can give back its marks, so the last of them can be gone, and only
/// the tail ends a span.
int _takeNarrow(_Heap heap, int start, int tail, int bytes) {
  final at = heap[heapScan];
  if (at < tail) {
    final lines = start + marksEnd(_heapBits) - 8;
    // The last mark can lie within a word.
    final stop = lines - (tail - start + 511 >>> 9) * 8;
    final index = at - start >>> granuleBits;
    // Room for eight granules begins where one, two and four shifts together
    // leave a mark of it. The object can do with fewer.
    final beyond = (_smaller(bytes, shortestSpan) >>> granuleBits) - 2;
    final second = _smaller(beyond, 2), third = beyond - second;
    var place = lines - (index >>> 6) * 8, mask = -1 >>> (index & 63);
    while (stop < place) {
      final marks = loadInt64(place);
      final starts = _roomIn(marks, loadInt64(place - 8), second, third) & mask;
      mask = -1;
      if (starts == 0) {
        place -= 8;
        continue;
      }
      if (marks >>> 61 == wideMark >>> 61) {
        // The shift drops the mark, and leaves how many words its object covers.
        place -= marks << 3;
        continue;
      }
      final first = leadingZeros(starts);
      final from = start + (lines - place) * 64 + first * 8;
      if (from >= tail) break;
      var after = marks & -1 >>> (first & 63);
      while (after == 0 && stop < place) {
        place -= 8;
        after = loadInt64(place);
      }
      final last = leadingZeros(after);
      final to = _smaller(start + (lines - place) * 64 + last * 8, tail);
      mask = -1 >>> (last & 63);
      final size = to - from;
      if (size < bytes) {
        // Smaller objects can still use what is too short for this one, which
        // any wide span has room for.
        heap[heapScan] = from;
        if (heap[heapRows] != 0) return 0;
      } else if (size < _wideSpan) {
        heap[heapScan] = to;
        return from;
      }
    }
  }
  heap[heapScan] = tail;
  return 0;
}

/// The clear marks of [word] from which on as many are clear as the sum of
/// [second] and [third] and two more. The word after it has the marks [next].
int _roomIn(int word, int next, int second, int third) {
  var room = ~word, following = ~next;
  room &= room << 1 | following >>> 63;
  following &= following << 1;
  room &= room << (second & 63) | following >>> (-second & 63);
  following &= following << (second & 63);
  return room & (room << (third & 63) | following >>> (-third & 63));
}

/// Takes a span of [bytes] out of the [index], or gives zero. The largest one
/// heads each bin. At most the first bin can be too short.
int _takeWide(_Heap heap, int index, int bytes) {
  final rows = heap[heapRows];
  if (rows == 0) return 0;
  var from = _binOf(bytes);
  while (true) {
    final initial = from >> 6, later = rows << (initial & 63);
    if (later == 0) return 0;
    final row = initial + leadingZeros(later);
    final mask = index + row * 8 + indexMasks(_heapBits);
    final bits = loadInt64(mask), lower = _larger(row * 64, from);
    final available = bits << (lower & 63);
    if (available == 0) {
      from = row * 64 + 64;
      continue;
    }
    final bin = lower + leadingZeros(available), head = index + bin * 8;
    final span = loadInt64(head);
    if (loadInt64(span + 8) - span < bytes) {
      from = bin + 1;
      continue;
    }
    final next = loadInt64(span);
    store64(head, next);
    if (next == 0) {
      final others = bits - _bitOf(bin);
      store64(mask, others);
      if (others == 0) heap[heapRows] = rows - _bitOf(row);
    }
    return span;
  }
}
