part of 'runtime.dart';

/// Makes the heap at [start] usable from [from] up to [to], on a system that
/// counts all that could be used.
external void extendHeap(int start, int from, int to);

/// Gives back what the first [bytes] of the work stack at [from] take there.
external void emptyWork(int from, int bytes);

/// A chunk with more objects than this that stay becomes a part of the old
/// space, less one.
const _mostPins = 32;

/// Where the pages of the arena become large.
const _largeArena = 1 << 24, _smallPage = 4096;

/// A program that moves objects has half the room of others until it was granted
/// so much. One that ends before would pay more for new pages than it saves by
/// tracing less.
const _longRun = _testedNooks > 0 ? 1 << 20 : 1 << 28;

const _chunkBits = 16;

/// The least that a program may allocate between two collections.
const _leastRoom = (_testedNooks > 0 ? 3 : 8) * chunkBytes;

/// Whether [word], whatever it counts, comes to a chance of one in two to the
/// power of [bits]. Each odd number [by] gives another answer.
bool _isSeldom(int word, int bits, [int by = 0x2545f4914f6cdd1d]) =>
    (word + 0x51ed) * by >>> (64 - bits & 63) == 0;

/// Ends a collection that moved objects, after which nothing waits for a visit.
/// [before] is how many bytes had marks before it, and [external] how many the
/// objects hold elsewhere now. Gives two if another collection has to follow at
/// once, and otherwise one if it was a [young] one.
///
/// If the program only used up its chunks, which were [full], it goes on in
/// those that are empty again. Otherwise it starts anew without any.
int settle(int before, int external, int young, int full) {
  final heap = _Heap(heapState()), chunks = heap[heapChunks];
  if (chunks != 0) {
    if (_goesOn(heap, chunks, external, full)) {
      exchangeGrants(0);
      if (keepNooks(_mostPins) * 2 > heap[heapArmed]) return 1;
    }
    keepNooks(0);
    return 2;
  }
  final granted = heap[heapGranted];
  if (young == 0) _judge(heap, before, granted);
  final start = heap.start;
  if (!_resize(heap, start, before, external, young, granted)) return 2;
  // The system uses large pages for a large arena from now on. What reads all
  // over it then finds the places of its pages sooner. A small one would only
  // take more memory. So would one that has given blocks back: the system fills a
  // large page up again if any of it is in use.
  //
  // The range starts 4 KB into the arena. A system with larger pages than that
  // refuses it, and there a large page can have half a gigabyte.
  if (_isLinux && _largeArena < heap.end - start) {
    // MADV_HUGEPAGE and MADV_NOHUGEPAGE. A kernel without either does no harm.
    adviseSystem(
      start + _smallPage,
      (1 << _heapBits) - _smallPage,
      heap[heapIdle] != 0 ? 15 : 14,
    );
  }
  armNooks();
  return young;
}

/// Whether the program goes on in its chunks, which were [full], after a
/// collection of those.
bool _goesOn(_Heap heap, int chunks, int external, int full) {
  final read = heap[heapScanned];
  // Where the arena grew for them, objects from the chunks lie now.
  heap[heapAdded] = -1 >>> 1;
  heap[heapReread] = read;
  final spent = heap[heapSpent] + inChunks;
  heap[heapSpent] = spent;
  heap[heapFixed] -= chunks;
  if (full == 0) return false;
  // What was made elsewhere may have died too, so look for it rather than let
  // the arena grow by more than a budget.
  final live = heap.old + external, threshold = heap[heapThreshold];
  if (_testedNooks > 0) {
    const bits = 3 + (_testedNooks > 7 ? 2 : (_testedNooks > 1 ? 1 : 0));
    if (live < threshold && !_isSeldom(spent + heap[heapGranted], bits)) {
      return true;
    }
    heap[heapThreshold] = 0;
    return false;
  }
  // Where it read too much again, other chunks or none are better.
  return live < threshold &&
      (heap[heapRows] != 0 || spent < heap[heapBudget]) &&
      read * 4 <= (chunks << nookBits) * 3;
}

/// Decides whether new objects go into chunks until the next full collection.
/// Where most of them live on, but half of what was kept has died since, as in a
/// cache, a copy of each is in vain, and they are better off in the gaps that the
/// others leave. [all] is what the program was granted so far.
void _judge(_Heap heap, int before, int all) {
  final marked = heap.old;
  final kept = before - heap[heapLived], given = all - heap[heapGrantedThen];
  // A copy counts as granted too.
  final many = given < kept * 3 ? 1 : 0;
  final died = kept < (before - marked) * 2 ? 1 : 0;
  if (_testedNooks > 0) {
    heap[heapRests] = _isSeldom(all, 4) ? 1 : 0;
    heap[heapSparse] = _isSeldom(all, 1, 0x1e3779b97f4a7c15) ? 1 : 0;
  } else {
    heap[heapRests] = many & died;
    heap[heapSparse] = died;
  }
  // What made the chunks a bad bargain may be over, so try them again.
  heap[heapReread] >>>= 1;
  heap[heapLived] = marked;
  heap[heapGrantedThen] = all;
}

/// Up to 16 MiB of traced objects have at least as much room as they take, and
/// more than that have less.
const _room = _testedNooks > 0 ? 1 << 6 : 1 << 12;

/// Decides after a collection how much the program may use until the next one,
/// and where it finds that, unless another has to follow at once. It was granted
/// [before] and then what is spent, and [had] so many bytes with marks.
///
/// What it may use pays for what every collection reads again: the stack, the
/// remembered objects and the marks among which the allocator looks for space.
/// Each byte of room costs memory, and tracing costs time once per room. The sum
/// is least where the room grows with the root of what is traced. The numbers and
/// text in an array are not.
bool _resize(
  _Heap heap,
  int start,
  int had,
  int external,
  int young,
  int before,
) {
  final marked = heap.old, live = marked + external;
  final root = truncated(sqrt((marked - heap.untraced).toDouble()));
  final budget = _larger(
    heap[heapScanned] + (marked >>> granuleBits) + _leastRoom,
    root * (_longRun < before ? _room : _room ~/ 2),
  );
  final chunks = marked + budget + chunkBytes - 1 >>> _chunkBits;
  final wanted = _smaller(chunks, 1 << _heapBits - _chunkBits) << _chunkBits;
  final end = heap.end, current = end - start;
  final granted = before + heap[heapSpent];
  if (young == 0) {
    // How much young collections may add before the next full one. Where all
    // that they kept has died since, half as much as lives is the most to keep
    // again. Where none has, tracing was in vain. Less than one budget cannot
    // pay for a trace of its own.
    final died = _smaller(_larger(had - marked, 0), live >>> 1);
    heap[heapThreshold] = live + _larger(live - died, budget);
  } else if (live < heap[heapThreshold]
      ? _testedNooks > 0 && _isSeldom(granted, 2)
      : current < wanted) {
    // Garbage never makes the arena grow. What young collections kept may have
    // died since, so trace all of it before asking for more.
    heap[heapThreshold] = 0;
    return false;
  }
  heap[heapBudget] = budget;
  heap[heapGranted] = granted;
  final largest = _larger(heap.largest, current);
  heap[heapLargest] = largest;
  final gives = _share(heap, start, wanted, current, largest, granted, young);
  final to = heap.end;
  if (gives != 0) {
    // The peak may have left many remembered objects on the work stack. It is
    // empty now, and had room for a word for the smallest object.
    final work = start + marksEnd(_heapBits), bytes = current >>> 1;
    isWindows ? emptyWork(work, bytes) : _discard(work, bytes);
  }
  fillBytes(start + (1 << _heapBits), 0, (_heapBits - wideBits + 1) * 65 * 8);
  if (isWindows) extendHeap(start, end, to);
  // MADV_DODUMP, for what the system writes of a crash.
  if (_isLinux && end < to) adviseSystem(end, to - end, 17);
  // The array that waits for new memory may count on what was never used. The
  // largest arena so far had at least this one.
  heap[heapAdded] = _smaller(heap[heapAdded], start + largest);
  heap[heapRows] = 0;
  heap[heapSpent] = 0;
  heap[heapScan] = start;
  gatherSpans(gives);
  return true;
}

/// Sets how large the arena is from now on, and gives one if the program no
/// longer uses as much of it, so that the rest can go back to the system.
///
/// A former peak is given up once the program went without it for as long as it
/// had run before, or while it was granted that peak many times. So even one that
/// always returns to its peak pays little for new pages. One that still needs a
/// good part of the peak waits several times as long: with less room it would
/// trace what lives more often, and it gets back less.
///
/// A frugal program, which has said that a peak is over, gives that up at once,
/// and its arena never again gets far ahead of what it needs.
int _share(
  _Heap heap,
  int start,
  int wanted,
  int current,
  int largest,
  int granted,
  int young,
) {
  final last = heap[heapNeeded];
  final enough = wanted + (last < 0 ? wanted >>> 2 & -chunkBytes : wanted);
  var used = current - heap[heapIdle], gives = 0;
  sized:
  {
    if (used < enough) {
      if (used < wanted) used = _larger(wanted, _smaller(largest, enough));
    } else {
      final patience =
          _smaller(last, largest * 16) * (quotient(enough * 16, used) + 1);
      if (young != 0 || granted - last < patience) break sized;
      // To read the marks takes the longer the larger the arena is.
      final few = _larger(enough, current >>> 3 & -chunkBytes);
      if (used < (last < 0 ? few : few * 2)) break sized;
      used = few;
      gives = 1;
    }
    heap[heapNeeded] = last < 0 ? last : granted;
  }
  final bytes = _larger(current, used);
  heap[heapIdle] = bytes - used;
  heap[heapEnd] = start + bytes;
  return gives;
}
