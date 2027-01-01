part of 'runtime.dart';

/// How the threads of a collection trace together what is on its work stack.
///
/// The first mark of an object tells who has it. So the threads may push it
/// before they read its header, and more than once.

/// Gets the line of the cache at [address] soon.
external void prefetch(int address);

/// The address of [traceShare], and that of a word which tells whether a
/// collection has the threads.
external int traceCode();
external int traceOwner();

external int retirePages(int from, int bytes);

/// A smaller heap is not worth the threads. The bytes of the live objects in a
/// larger one than half of all could need more places on the work stack than
/// there are, as objects wait there once for each reference to them. On Windows
/// it is a quarter, so that those places, and then those of the threads, stay
/// apart from the other tables.
const _sharedHeap = _spoils ? 1 << 20 : 1 << 23;
int get _mostShared => 1 << _heapBits - (isWindows ? 2 : 1);

/// How many places a thread takes at a time, and how many of its own are used
/// before it gives some back.
const _takenPlaces = 128;

/// How often a thread without work looks for some before it ends.
const _looks = 1 << 15;

/// How many objects wait for the cache to fetch them.
const _ahead = 16;

/// The elements of a longer array than this many bytes are cut in halves.
const _longArray = 4096;

/// A thread of Linux has its stack after the places of its own, with its node at
/// the end.
const _tracerStack = 2 << 12;

/// Each thread but the first one has its handle here.
const _mostHandles = 3, _traceWords = 6 + _mostHandles;

/// What the threads of one trace share, on the stack of the first of them. The
/// lock guards all, and the work stack of the heap, from which the threads take
/// what others left there.
extension type const _Trace(int _at) {
  /// A thread finds this at its argument.
  set self(int to) => store64(_at, to);
  int get _lock => _at + 8;

  void lock() => lockTrace(_lock);
  void unlock() => storeShared(_lock, 0);

  /// How many threads have work.
  int get busy => _at + 16;

  /// Where the next thread has its places, and how many bytes each of them
  /// needs.
  int get places => loadInt64(_at + 24);
  set places(int to) => store64(_at + 24, to);
  int get bytes => loadInt64(_at + 32);
  set bytes(int count) => store64(_at + 32, count);

  /// The state of the heap. Only the first thread has its isolate.
  _Heap get heap => _Heap(loadInt64(_at + 40));
  set heap(_Heap to) => store64(_at + 40, to._at);

  int handleOf(int thread) => _at + thread * 8 + 48;
}

/// Nobody holds the lock at [at] for longer than it takes to move a few places.
void lockTrace(int at) {
  while (compareExchange(at, 0, 1) != 0) {
    while (loadShared(at) != 0) {}
  }
}

/// Traces what is on the work stack up to [top] with at most so many threads,
/// if these can help. Each needs so many [bytes] for places of its own. Gives
/// zero, and changes nothing, if they cannot.
int shareTrace(int top, int most, int bytes) {
  final heap = _Heap(heapState());
  final start = heap.start, size = heap.end - start;
  // Ask once in a collection.
  heap[heapAlone] = -1 >>> 1;
  if (size < _sharedHeap || size >= _mostShared) return 0;
  final allowed = _isLinux ? permitted() : systemSetting(58);
  if (allowed <= 0) return 0;
  // One thread gains too: only this trace fetches objects before it reads them.
  final width = _smaller(allowed, most);
  if (_hasIsolates) {
    // An exhausted stack is found here, where nothing is shared yet.
    claimTrace();
    if (compareExchange(traceOwner(), 0, 1) != 0) return 0;
  }
  final ran = _traceWith(heap, size >>> 1, top, width, bytes);
  if (_hasIsolates) storeShared(traceOwner(), 0);
  return ran;
}

int _traceWith(_Heap heap, int half, int top, int width, int bytes) {
  final bottom = heap.start + marksEnd(_heapBits);
  final each = _isLinux ? bytes + _tracerStack : bytes;
  final all = _isLinux ? width * each - _tracerStack : width * bytes;
  // The depth is known, so one mapping without guards has all the stacks.
  // PROT_READ | PROT_WRITE, and MAP_PRIVATE | MAP_ANONYMOUS | MAP_POPULATE.
  final places = _isLinux
      ? mapPages(0, all, 3, 0x8022, -1, 0)
      : isWindows
      ? bottom + half * 2
      : nativeAllocate(all);
  // The stack of Windows has memory for each object, but not for each reference.
  if (_isLinux
      ? places < 0
      : isWindows
      ? protectPages(bottom + half, half + all, 3) != 0
      : places == 0) {
    return 0;
  }
  _uncolor(bottom, top);
  heap[heapWorkTop] = top;
  final shared = stackWords(_traceWords),
      trace = _Trace(shared)
        ..self = shared
        ..heap = heap
        ..unlock()
        ..places = places
        ..bytes = each;
  store64(trace.busy, 0);
  var others = 0;
  while (others + 1 < width) {
    final int error;
    if (_isLinux) {
      final node = places + (others + 1) * each - workerBytes;
      store64(node, shared);
      error = startWorker(traceCode(), node);
    } else {
      error = createThread(trace.handleOf(others), 0, traceCode(), shared);
    }
    if (_status(error) != 0) break;
    others++;
  }
  traceShare(shared);
  while (others != 0) {
    if (_isLinux) {
      joinWorker(places + others * each - workerBytes);
      others--;
    } else {
      others--;
      joinThread(loadInt64(trace.handleOf(others)), 0);
    }
  }
  _isLinux
      ? unmapPages(places, all)
      : isWindows
      ? retirePages(bottom + half, half + all)
      : nativeFree(places);
  return 1;
}

/// Objects on the stack have their color, but only a mark tells that a thread
/// has an object. Each would pass over them if they kept it.
void _uncolor(int bottom, int top) {
  var at = top;
  while (bottom < at) {
    at -= 8;
    final object = loadInt64(at);
    if (object & 1 != 0) {
      at -= 8;
    } else if (loadUint8(object + armedPlace) != 0) {
      // One that waits only because the program wrote to it is not armed.
      store8(object + markPlace, 0);
    }
  }
}

/// Fails where the stack has no room for a trace.
void claimTrace() => storeShared(stackWords(1024), 0);

/// What a thread counts for itself before it adds that to the heap.
extension type const _Tally(int _at) {
  void clear() {
    store64(_at, 0);
    store64(_at + 8, 0);
    store64(_at + 16, 0);
  }

  void addOld(int bytes) => store64(_at, loadInt64(_at) + bytes);
  void addUntraced(int bytes) => store64(_at + 8, loadInt64(_at + 8) + bytes);
  void addScanned(int bytes) => store64(_at + 16, loadInt64(_at + 16) + bytes);

  void addTo(_Heap heap) {
    heap
      ..old += loadInt64(_at)
      ..untraced += loadInt64(_at + 8);
    heap[heapScanned] += loadInt64(_at + 16);
  }
}

/// What each of the threads of a collection runs. It finds what they share at
/// [record].
int traceShare(int record) {
  final trace = _Trace(loadInt64(record)), heap = trace.heap;
  final tally = _Tally(stackWords(3))..clear();
  final bottom = heap.start + marksEnd(_heapBits);
  trace.lock();
  final base = trace.places;
  trace.places = base + trace.bytes;
  while (true) {
    final shared = heap[heapWorkTop];
    if (shared != bottom) {
      final cut = shared - _smaller(shared - bottom, _takenPlaces * 8);
      // The two places of an array stay together.
      final from = cut - (loadInt64(cut) & 1) * 8;
      moveBytes(base, from, shared - from);
      heap[heapWorkTop] = from;
      store64(trace.busy, loadInt64(trace.busy) + 1);
      trace.unlock();
      traceOwn(trace._at, tally._at, base, shared - from);
      trace.lock();
      store64(trace.busy, loadInt64(trace.busy) - 1);
      continue;
    }
    if (loadInt64(trace.busy) == 0) break;
    trace.unlock();
    var left = _looks;
    while (left != 0 &&
        loadShared(heap._at + heapWorkTop) == bottom &&
        loadShared(trace.busy) != 0) {
      left--;
    }
    trace.lock();
    // Who gives work away looks for more later, so none is ever left.
    if (left == 0) break;
  }
  tally.addTo(heap);
  trace.unlock();
  return 0;
}

/// Goes on from the [size] bytes of places that a thread has at [base] until
/// these lead to nothing else.
///
/// An object that leaves the stack waits in a few places while the cache
/// fetches it and its marks, and only then is its header read.
void traceOwn(int shared, int counts, int base, int size) {
  final trace = _Trace(shared), heap = trace.heap, tally = _Tally(counts);
  final start = heap.start, objects = _turned(heap.end - start);
  final lines = start + marksEnd(_heapBits) - 8;
  final marked = heap[heapEpoch] * 256 + 1, layouts = heapLayouts();
  final waiting = stackWords(_ahead);
  var top = base + size, taken = 0, put = 0;
  while (true) {
    if (put - taken != _ahead && top != base) {
      top -= 8;
      var found = loadInt64(top);
      // The elements of an array, one at a time.
      if (found & 1 != 0) {
        final end = _endOfElements(top - 8, counts + 16);
        var at = found - 1;
        if (end - at > _longArray) {
          // Another thread can take the far half.
          final middle = at + (end - at >>> 4) * 8;
          store64(top, middle + 1);
          store64(top + 8, middle);
          store64(top + 16, found);
          top += 24;
          continue;
        }
        final place = top;
        top = place - 8;
        while (at < end) {
          found = loadInt64(at);
          at += 8;
          if (isIndex(_turned(found - start), objects)) {
            store64(place, at + 1);
            top = place + 8;
            break;
          }
        }
        if (top < place) continue;
      }
      _fetch(found, lines - (found - start >>> 9) * 8);
      store64(waiting + (put & _ahead - 1) * 8, found);
      put++;
      continue;
    }
    if (put == taken) return;
    final object = loadInt64(waiting + (taken & _ahead - 1) * 8);
    taken++;
    final header = loadUint16(object + armedPlace);
    if (header == marked) continue;
    top = _divide(trace, heap, lines + 8, base, top);
    final layout = layouts + loadUint32(layouts + loadUint32(object) * 4);
    final limit = layout + 8 + loadUint32(layout + 4) * 4;
    final stride = loadUint32(limit);
    final count = loadInt64(object + (stride != 0 ? countPlace : 0));
    final bytes =
        loadUint32(layout) +
        stride * count +
        (loadUint8(object + hashPlace) != 0 ? 8 : 0);
    if (header == marked - 1) {
      // The program wrote to this. It has its marks and waits only once, but
      // others can lead to it too.
      final word = loadInt64(object) | 1 << armedPlace * 8;
      final expected = word - (1 << armedPlace * 8);
      if (compareExchange(object, expected, word) != expected) continue;
      tally.addScanned(bytes);
    } else {
      if (!_claims(lines, object - start, bytes)) continue;
      store16(object + armedPlace, marked);
      tally
        ..addOld(bytes)
        ..addUntraced(stride & -9 != 0 ? bytes - elementsPlace : 0);
    }
    if (loadUint32(limit + 4) != 0) _keepObserver(heap, object);
    if (stride == 8) {
      final first = object + elementsPlace;
      store64(top, first + count * 8);
      store64(top + 8, first + 1);
      top += 16;
    }
    top = _putFields(object, layout + 8, limit, top, start, objects);
  }
}

/// Gets an [object] and its [marks] soon. Many an object goes on in the next
/// line.
void _fetch(int object, int marks) {
  prefetch(object);
  prefetch(object + 64);
  prefetch(marks);
}

/// Puts what the fields of [object] lead to on the stack, which goes on at
/// [top]. Their places are in its layout from [at] to [limit]. Gives the new top.
int _putFields(int object, int at, int limit, int top, int start, int objects) {
  while (at < limit) {
    final child = loadInt64(object + loadUint32(at));
    at += 4;
    store64(top, child);
    top += isIndex(_turned(child - start), objects) ? 8 : 0;
  }
  return top;
}

/// The number of the word that is so far [from] the start of the heap. What is
/// no address of a word gets a larger number than any of the heap.
int _turned(int from) => from >>> 3 | from << 61;

/// Where the elements end that wait on the work stack at [top]. The first time
/// that a part is looked through which the program wrote to, it is no longer
/// remembered, and counts in the word at [scanned].
int _endOfElements(int top, int scanned) {
  final end = loadInt64(top);
  if (end & 2 == 0) return end;
  final own = loadInt64(end - 2);
  store64(end - 2, 0);
  store64(scanned, loadInt64(scanned) + (1 << 10));
  store64(top, own);
  return own;
}

/// Gives the older half of a thread's own stack to the others where it has no
/// room, or where they would find nothing. Gives the top of what stays.
int _divide(_Trace trace, _Heap heap, int bottom, int base, int top) {
  final size = top - base;
  if (size <= (heap[heapWorkTop] != bottom ? ownPlaces * 8 : 16)) return top;
  final cut = base + (size >>> 4) * 8;
  final to = cut + (loadInt64(cut) & 1) * 8;
  trace.lock();
  final above = heap[heapWorkTop];
  moveBytes(above, base, to - base);
  heap[heapWorkTop] = above + (to - base);
  trace.unlock();
  moveBytes(base, to, top - to);
  return base + (top - to);
}

/// Marks what an object of [bytes] covers, which is so far [from] the start of
/// the heap, and tells whether no other thread did. A word has the marks of 64
/// granules, the first in its highest bit. Nothing else has these marks. A free
/// span has none, and the collector took those of the objects that died.
bool _claims(int lines, int from, int bytes) {
  final last = from + bytes - 1;
  final head = -1 >>> (from >>> granuleBits & 63);
  final foot = -1 << (~(last >>> granuleBits) & 63);
  final words = (last >>> 9) - (from >>> 9);
  final at = lines - (from >>> 9) * 8;
  final bits = words != 0 ? head : head & foot;
  while (true) {
    final seen = loadInt64(at);
    if (seen & bits != 0) return false;
    if (compareExchange(at, seen, seen | bits) == seen) break;
  }
  if (words != 0) {
    final far = at - words * 8;
    while (true) {
      final seen = loadInt64(far);
      if (compareExchange(far, seen, seen | foot) == seen) break;
    }
    if (words != 1) store64(at - 8, words - 1 + wideMark);
  }
  return true;
}

/// Keeps an object with weak references until all that is live has marks.
void _keepObserver(_Heap heap, int object) {
  final place = heap._at + heapWaiting;
  while (true) {
    final seen = loadInt64(place);
    if (compareExchange(place, seen, seen - 8) == seen) {
      store64(seen - 8, object);
      return;
    }
  }
}
