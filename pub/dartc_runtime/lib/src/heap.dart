part of '../dartc_runtime.dart';

/// A tag and an aligned byte count. The caller fills the payload before
/// any read, publication or subsequent collection.
const allocateObject = Declaration(library: 'dartc:runtime', name: 'allocate');

/// As [allocateBytes], but every byte of the new object must be written before
/// it is read. A String needs no more than that.
const allocateUnset = Declaration(
  library: 'dartc:runtime',
  name: 'allocateUnset',
);
const allocateBytes = Declaration(
  library: 'dartc:runtime',
  name: 'allocateBytes',
);
const allocateReferences = Declaration(
  library: 'dartc:runtime',
  name: 'allocateReferences',
);

/// A tag, the length of an array and its aligned byte count. What
/// [allocateBytes] and [allocateReferences] have in common.
const _allocateCleared = Declaration(
  library: 'dartc:runtime',
  name: 'allocateCleared',
);

/// Returns one for a young collection and zero for a full trace or mapping.
const _collectGarbage = Declaration(library: 'dartc:runtime', name: 'collect');

const _nextHole = Declaration(library: 'dartc:runtime', name: 'hole');

/// The active grant, arena bounds and collection state of one isolate.
const heapState = 'dartc.heap';

/// Per class tag, the object's words and the fields that hold references.
const heapLayouts = 'dartc.layouts';

/// Per return address of a call that can collect, the reference slots.
const heapSafepoints = 'dartc.safepoints';

// A processor can forward a word just stored only to a load of that word.
// What the program reads with the cursor lies away from it, so that no load
// of a pair waits for every allocation to reach the cache.
const _scan = 0, _start = 8, _cursor = 16, _end = 24;
const _limit = 32, _grant = 40;

/// A refill may change a grant even when no collection takes place.
const youngCursor = _cursor, youngLimit = _limit;
const youngGrant = _grant;

extension on WordBlock {
  /// Tells the array that is waiting for it that memory from [end] on is new.
  /// What a larger arena had may still hold what was there.
  void adds(ValueId heap, ValueId end) {
    final fresh = larger(end, former(heap));
    final first = smaller(add(LoadWord(heap, .word, _added)), fresh);
    add(StoreWord(heap, first, .word, _added));
  }

  void grant(ValueId heap, ValueId cursor) {
    final sequence = add(LoadWord(heap, .word, _grant));
    add(StoreWord(heap, cursor, .word, _cursor));
    add(StoreWord(heap, offset(sequence, 1), .word, _grant));
  }
}

const _workTop = 48, _epoch = 56, _old = 64, _threshold = 72;
const _budget = 80;
// The bytes that this collection read apart from the objects it marked.
const _scanned = 88;
// A displacement below 128 takes one byte on x86-64.
// Charge grants, independent of a region restoring an earlier cursor.
const _top = 96, _spent = 104;
// How much of the arena the program does without. A collection comes before it
// uses that too.
const _idle = 112;
// Where the arena began to grow for the array being made. What it adds is
// still zero.
const _added = 120;
// The bytes of the marked objects in which there are no references.
const _untraced = 128;
// Where the last mark of a collection ends. What follows was granted at once.
const _tail = 136, _collections = 144;
// The largest arena so far, all that was granted before this collection, and
// how much of that came before the program last needed all that it may use.
const _largest = 152, _granted = 160, _needed = 168;

const _heapStateBytes = _externalLimit + 8;
// In an isolate, the memory for its heap, before it uses that too.
const _held = _heapStateBytes;
const _reuse = Declaration(library: 'dartc:runtime', name: 'refill');
const _gatherSpans = Declaration(library: 'dartc:runtime', name: 'gatherSpans');
const _keepSpan = Declaration(library: 'dartc:runtime', name: 'keepSpan');

/// The address space the heap may grow into, reserved once, so objects
/// never move. Occupancy bits run backwards from the work stack.
/// The marks of an object tell which granules it covers.
/// Between collections it holds remembered owners. During tracing an
/// object is either waiting for its strong scan or has had that scan
/// and may be waiting for its weak decision at the opposite end.
const _reserve = 1 << 33;
// Occupancy follows the allocation alignment. An isolated free word
// cannot hold even the smallest object, but may join its neighbours.
const _minimum = 16, _granule = 8;
// A word of marks that starts free, busy, free would name an object of one
// granule. It tells instead for how many words of marks its object goes on.
const _wideMark = 1 << 62;
// The gap below the bitmap holds one mask and 64 heads per row.
const _rows = 33 - _wideBits + 1; // One for each exponent of a wide size.
const _indexBytes = _rows * 65 * 8;
// A span this wide covers a whole word of marks wherever it begins.
const _wideBits = 10, _wide = 1 << _wideBits;
// The shortest span that is worth a search. An object in a shorter one than a
// line of the cache shares it with others anyway.
const _line = 64;
const _work = _reserve + _reserve ~/ (8 * _granule) + _chunk;
const _workEnd = _work + _reserve ~/ _minimum * 8;

/// The heap's first size.
const _chunk = 1 << 16;
const _minimumWindow = 8 * _chunk;

/// Up to 4 MiB of traced objects have at least as much room as they take, and
/// more than that have less.
const _rootScale = 1 << 11;

// Marking arms the barrier. The first store clears it without changing
// the color. A fresh allocation starts with both bytes clear.
const _armed = 4, _color = 5;

/// The system calls that map pages and that end the process.
///
/// A Mach-O image has no entry that runs when it is unloaded, so the first
/// mapping registers `release`, if any, with `atexit`. Darwin runs such a
/// handler when its process exits or the image that holds it is unloaded.
typedef PageServices = ({
  Declaration map,
  Declaration end,

  /// What [end] tells the caller of a command, as when the stack is exhausted.
  /// Null if it takes nothing, as for a library, whose process gets a signal.
  int? status,

  /// The flags for memory of no file, of which the program uses only a part.
  int anonymous,

  /// Makes pages usable, on a system that counts all that could be used.
  Declaration? commit,

  /// Tells the system that it can take the memory of pages. They hold zeros or
  /// what they held before. Null where only mapping them anew does so at once.
  Declaration? discard,
  String? release,
});

const releaseAtUnload = Declaration(library: 'libc', name: 'atexit');

/// The complete set of layouts and root sources determines both the
/// reserved bytes and the code that may access them.
final class HeapPlan(
  final Iterable<HeapLayout> layouts, {
  required final bool everyAllocation,
  final FrameUses? frames,
  final HeapRoots roots = const HeapRoots(),

  /// Whether the program asks how many collections there were, or accounts for
  /// memory elsewhere.
  final bool counted = false,

  /// Whether an isolate can get the memory of one that ended.
  final bool handsOn = false,

  /// Whether pages take memory from others only once they are used.
  final bool overcommits = true,
}) {
  // No root can survive a call. A full trace would yield one free run.
  final bool _rootless =
      overcommits &&
      !everyAllocation &&
      !counted &&
      frames != null &&
      !frames._saves &&
      !frames._slots &&
      roots.globals.isEmpty &&
      roots.suspended == null &&
      !layouts.any((c) => c.weak != null);

  late final bool indexed =
      !_rootless && !everyAllocation && layouts.any((c) => c.stride != 0);

  bool get _native => layouts.any((c) => c.weak?.native != null);

  int get bytes {
    if (_rootless) return youngGrant + 8;
    if (indexed || counted) return _heapStateBytes;
    if (_native) return _externalLimit + 8;
    if (layouts.any((c) => c.weak?.dartEvent == true)) return _deliveries + 8;
    return layouts.any((c) => c.weak != null) ? _waiting + 8 : _scanned + 8;
  }

  /// Native bodies use one cursor, mark set, work area and frame map. Callers
  /// with partially initialized instances require a zeroed payload.
  List<LirFunction> services(
    PageServices pages, {
    required String anchor,
    int instructionBytes = 4,
    required Set<Declaration> entries,
    InitialGrant? grant,
    bool ownsCursor = false,
    FeatureSpace? modules,
    MarkingThreads? threads,
  }) {
    if (threads != null &&
        (!indexed || _tracerPlaces(this) > _mostPlaces(threads.host))) {
      threads = null;
    }
    final features = _Features(this, entries);
    final alone = ownsCursor && _rootless && entries.length == 1;
    final arrays = [
      for (final id in [allocateUnset, allocateBytes, allocateReferences])
        if (entries.contains(id)) id,
    ];
    final shared = arrays.where((id) => id != allocateUnset).length == 2;
    return [
      for (final id in arrays)
        _array(pages, id, alone: alone, shared: shared, plan: this),
      if (shared) _cleared(indexed),
      _Allocator(pages, this).build(
        grant?.bytes != null &&
            entries.length == 1 &&
            entries.contains(allocateObject),
      ),
      _reportExhausted(pages),
      if (entries.contains(rememberStore)) _remember(),
      if (entries.contains(rememberElement))
        _rememberPart(indexed, whole: entries.contains(rememberStore)),
      if (entries.contains(releaseStorage)) _releaseArray(features),
      if (indexed) ...[
        _Refill().build(),
        _gather(pages),
        _insert(),
      ] else if (!_rootless)
        _hole(),
      _frameLookup(instructionBytes, anchor: anchor, features: modules),
      _Collector(pages, anchor, features, threads: threads).build(),
      if (threads != null) ..._sharedTracing(this, features, threads),
      if (pages.commit case final commit?) _extend(features, commit),
      ..._lifetimeServices(features),
      if (entries.contains(countCollections)) _countCollections(),
      if (entries.contains(wordOfReference))
        _reinterpret(wordOfReference, const CallSignature(references: {0})),
      if (entries.contains(referenceOfWord))
        _reinterpret(referenceOfWord, _returnsReference),
      if (entries.contains(inArena)) _contains(this),
      for (final id in [disposeHeap, dropHeap])
        if (entries.contains(id)) _dispose(id, features.mapped),
      if (entries.contains(sizeOfInstance)) _sizeOf(features),
      if (entries.contains(layoutTable)) _tableOfLayouts(),
    ];
  }
}

final class _Features(final HeapPlan plan, final Set<Declaration> entries) {
  // A row property identical in every emitted descriptor is an immediate.
  final int? width =
      plan.layouts.isNotEmpty &&
          plan.layouts.every(
            (c) => c.stride == 0 && c.bytes == plan.layouts.first.bytes,
          )
      ? plan.layouts.first.bytes
      : null;
  final bool suffix =
      plan.layouts.isNotEmpty &&
      plan.layouts.every(
        (c) =>
            c.stride == 0 &&
            c.references.indexed.every(
              (e) => e.$2 == c.fields - c.references.length + e.$1,
            ),
      );
  final int? arity =
      plan.layouts.isNotEmpty &&
          plan.layouts.every(
            (c) =>
                c.stride == 0 &&
                c.weak == null &&
                c.references.length == plan.layouts.first.references.length,
          )
      ? plan.layouts.first.references.length
      : null;
  bool get constantPlan => suffix && width != null && arity != null;
  final bool inline = plan.layouts.any((c) => c.stride != 0);
  final bool weak = plan.layouts.any((c) => c.weak != null);
  final bool conditional = plan.layouts.any((c) => c.deferred.length == 2);
  final WeakFields? attachment = plan.layouts
      .map((c) => c.weak)
      .whereType<WeakFields>()
      .where((w) => w.native != null)
      .firstOrNull;
  bool get parts => plan.indexed && entries.contains(rememberElement);
  bool get native => entries.contains(registerResource);
  bool get dartEvents => entries.contains(_nextAttachment);

  // Every queued address owns a different attachment in the arena.
  // Its smallest possible layout bounds the queue before code generation.
  int _queueBytes({required bool resource}) {
    var bytes = 0;
    for (final row in plan.layouts) {
      // Any attachment can deliver. Only a registration with a native
      // action can enter the resource queue.
      if (resource ? row.weak?.native == null : row.deferred.length != 3) {
        continue;
      }
      final size = _reserve ~/ row.bytes * 8;
      if (size > bytes) bytes = size;
    }
    return bytes;
  }

  late final int registrations =
      _workEnd + (dartEvents ? _queueBytes(resource: false) : 0);
  late final int mapped = plan._rootless
      ? _reserve
      : registrations + (native ? _queueBytes(resource: true) : 0);
}

const _returnsReference = CallSignature(returnsReference: true);

/// An inline object is ready to scan as soon as its caller receives it.
/// Only the tag and element count cross the call.
LirFunction _array(
  PageServices pages,
  Declaration id, {
  required bool alone,
  required bool shared,
  required HeapPlan plan,
}) {
  final f = WordBuilder(id);
  final entry = f.block(2);
  final [tag, length] = entry.parameters;
  final (fits, bytes) = _arrayBytes(
    f,
    entry,
    length,
    id == allocateReferences ? 8 : 1,
  );
  if (id != allocateUnset && !alone) {
    if (shared) {
      final result = CallDirect(
        _allocateCleared,
        [tag, length, bytes],
        collects: true,
        signature: _returnsReference,
      );
      fits.end = Return(fits.add(result));
    } else {
      _returnCleared(fits, tag, length, bytes, plan.indexed);
    }
    return f.finish(signature: _returnsReference);
  }
  final WordBlock b;
  final ValueId result;
  if (alone) {
    // Every older allocation is dead. No caller can observe a cursor,
    // a grant number or a high water mark between these requests.
    (b, result) = _Arena(
      f,
      fits,
      pages,
      _reserve,
      handsOn: plan.handsOn,
    ).base();
    b.write(result, 0, tag);
  } else {
    b = fits;
    result = b.add(_allocation(tag, bytes));
  }
  if (id == allocateUnset) {
    // The caller fills the payload. Equality also reads the padding at
    // the end of the last word. For an empty String this is the count.
    final zero = b.number(0);
    b.write(result, heapFormat.offsetOf(0), zero);
    b.write(b.sum(result, bytes), -8, zero);
  } else {
    _clearPayload(b, result, bytes);
  }
  b.write(result, heapFormat.count, length);
  b.end = Return(result);
  return f.finish(signature: _returnsReference);
}

CallDirect _allocation(ValueId tag, ValueId bytes) => CallDirect(
  allocateObject,
  [tag, bytes],
  collects: true,
  signature: _returnsReference,
);

LirFunction _cleared(bool indexed) {
  final f = WordBuilder(_allocateCleared);
  final entry = f.block(3);
  final [tag, length, bytes] = entry.parameters;
  _returnCleared(entry, tag, length, bytes, indexed);
  return f.finish(signature: _returnsReference);
}

/// Returns a new array whose elements are zero. Only what an earlier object may
/// have used needs to be cleared.
void _returnCleared(
  WordBlock b,
  ValueId tag,
  ValueId length,
  ValueId bytes,
  bool indexed,
) {
  final heap = indexed ? b.add(DataAddress(heapState)) : null;
  if (heap != null) b.write(heap, _added, b.number(-1 >>> 1));
  final result = b.add(_allocation(tag, bytes));
  var used = bytes;
  if (heap != null) {
    final fresh = b.distance(result, b.read(heap, _added));
    used = b.larger(b.number(8), b.smaller(bytes, fresh));
  }
  _clearPayload(b, result, used);
  b.write(result, heapFormat.count, length);
  b.end = Return(result);
}

/// The aligned size of an array of [length] elements, in the block that
/// follows the check. Test the count before scaling it or adding the header.
(WordBlock, ValueId) _arrayBytes(
  WordBuilder f,
  WordBlock entry,
  ValueId length,
  int stride,
) {
  final fits = f.block(), exhausted = f.block();
  // The first page has the header. A row of ones is one instruction.
  final limit = (_reserve - 4096) ~/ stride;
  entry.end = Branch(
    entry.less(entry.number(limit), length),
    exhausted.edge(),
    fits.edge(),
  );
  _abort(exhausted);
  // A whole-word array already ends on a word boundary.
  return (
    fits,
    stride == 1
        ? fits.alignedBytes(length, header: heapFormat.payload)
        : fits.offset(fits.scaled(length, stride), heapFormat.payload),
  );
}

/// All paths borrow space from the same run. Only a refill may collect.
(ValueId, ValueId, ValueId) _claim(
  WordBlock attempt,
  WordBlock fits,
  WordBlock short,
  ValueId heap,
  ValueId bytes,
) {
  final cursor = attempt.add(LoadWord(heap, .word, _cursor));
  final after = attempt.sum(cursor, bytes);
  final limit = attempt.add(LoadWord(heap, .word, _limit));
  attempt.end = Branch(attempt.less(limit, after), short.edge(), fits.edge());
  fits.write(heap, _cursor, after);
  return (cursor, after, limit);
}

/// Include the type, elements and final padding even on a recycled grant.
void _clearPayload(WordBlock b, ValueId result, ValueId bytes) {
  final start = heapFormat.offsetOf(0);
  b.add(
    CallDirect(Declaration(library: 'libc', name: 'memset'), [
      b.offset(result, start),
      b.number(0),
      b.offset(bytes, -start),
    ]),
  );
}

/// A refill can consume a free run, trigger collection or extend the
/// arena. Exhausting the reservation requires a full trace first.
/// A stress allocation collects first and consumes its whole grant.
final class _Allocator(final PageServices pages, final HeapPlan plan) {
  bool get everyAllocation => plan.everyAllocation;
  Set<int>? get capture => plan.frames?._registers;
  final f = WordBuilder(allocateObject);
  late final WordBlock again, grow;
  late final ValueId heap, bytes, collected, start, end;
  late final Edge retry;

  LirFunction build(bool initial) {
    final reuse = plan.indexed;
    final entry = f.block(2);
    final [tag, request] = entry.parameters;
    bytes = request;
    if (plan._rootless && initial) {
      final opened = f.block(1);
      _openArena(entry, pages, bytes, f.block(), opened);
      _tag(opened, opened.parameters.single, tag);
      return f.finish(signature: _returnsReference);
    }
    if (plan._rootless) {
      final arena = _Arena(f, entry, pages, _reserve, handsOn: plan.handsOn);
      final (b, base) = arena.reissue(bytes);
      _tag(b, base, tag);
      return f.finish(signature: _returnsReference);
    }

    final attempt = f.block(1), none = f.block(), fits = f.block();
    CallDirect collect() =>
        CallDirect(_collectGarbage, [], collects: true, capture: capture);
    if (everyAllocation) entry.add(collect());
    heap = entry.add(DataAddress(heapState));
    var first = entry;
    if (!everyAllocation) {
      // The usual way is in front of the loop, so it needs no frame.
      final usual = f.block();
      first = f.block();
      final (cursor, _, _) = _claim(entry, usual, first, heap, bytes);
      _tag(usual, cursor, tag);
    }
    first.end = Jump(attempt.edge([first.number(everyAllocation ? 1 : 0)]));
    final (cursor, after, limit) = _claim(attempt, fits, none, heap, bytes);
    if (everyAllocation) fits.write(heap, _limit, after);
    _tag(fits, cursor, tag);

    final later = f.block(), exhausted = f.block();
    again = f.block();
    grow = f.block();
    collected = attempt.parameters.single;
    start = none.add(LoadWord(heap, .word, _start));
    end = none.add(LoadWord(heap, .word, _end));
    retry = attempt.edge([collected]);
    var short = none;
    if (plan._native) {
      short = f.block();
      none.end = Branch(
        none.add(LoadWord(heap, .word, _threshold)),
        short.edge(),
        again.edge(),
      );
    }
    if (reuse) {
      _tryRefill(short, later, exhausted, tag);
    } else {
      final more = short.less(limit, end);
      short.end = Branch(more, later.edge(), exhausted.edge());
      later.add(CallDirect(_nextHole, [limit]));
      later.end = Jump(retry);
      exhausted.end = Branch(collected, grow.edge(), again.edge());
    }
    // Zero until collection, one after a full walk, two after a young one.
    final young = again.add(collect());
    again.end = Jump(attempt.edge([again.offset(young, 1)]));
    _growArena();
    return f.finish(signature: _returnsReference);
  }

  void _tag(WordBlock fits, ValueId cursor, ValueId tag) {
    fits.write(cursor, 0, tag);
    fits.end = Return(cursor);
  }

  void _tryRefill(
    WordBlock short,
    WordBlock later,
    WordBlock exhausted,
    ValueId tag,
  ) {
    short.end = Branch(start, later.edge(), again.edge());
    final found = later.add(CallDirect(_reuse, [bytes]));
    final ready = f.block();
    later.end = Branch(found, ready.edge(), exhausted.edge());
    _tag(ready, found, tag);
    final enough = exhausted.less(
      exhausted.sum(bytes, exhausted.add(LoadWord(heap, .word, _spent))),
      exhausted.add(LoadWord(heap, .word, _budget)),
    );
    final pressure = f.block();
    exhausted.end = Branch(
      exhausted.add(SelectI64(collected, collected, enough)),
      grow.edge(),
      pressure.edge(),
    );
    final threshold = pressure.add(LoadWord(heap, .word, _threshold));
    final budget = pressure.add(LoadWord(heap, .word, _budget));
    final large = pressure.less(budget, pressure.scaled(bytes, 2));
    final occupied = pressure.add(LoadWord(heap, .word, _old));
    final roomy = pressure.less(
      pressure.scaled(occupied, 2),
      pressure.distance(start, end),
    );
    final trace = pressure.add(SelectI64(large, roomy, large));
    pressure.write(
      heap,
      _threshold,
      pressure.add(SelectI64(trace, pressure.number(0), threshold)),
    );
    pressure.end = Jump(again.edge());
  }

  void _growArena() {
    final base = grow.add(LoadWord(heap, .word, _cursor));
    final after = grow.sum(base, bytes);
    final failed = f.block(), grown = f.block(), stop = f.block();
    final back = grow.offset(start, _reserve);
    grow.end = Branch(grow.less(back, after), failed.edge(), grown.edge());
    // Retry a partial trace once with the remembered generation included.
    failed.write(heap, _threshold, failed.number(0));
    failed.end = Branch(
      failed.add(EqualI64(collected, failed.number(1))),
      stop.edge(),
      again.edge(),
    );
    _abort(stop);

    final rounded = grown.sum(
      start,
      grown.chunks(grown.distance(start, after)),
    );
    if (plan.indexed) {
      grown.grant(heap, base);
      grown.charge(heap, end, rounded);
      grown.adds(heap, end);
    }
    if (pages.commit != null) grown.call(_extendHeap, [start, end, rounded]);
    grown.write(heap, _end, rounded);
    grown.write(heap, _limit, rounded);
    grown.end = Jump(retry);
  }
}
