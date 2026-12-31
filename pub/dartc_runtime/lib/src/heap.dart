part of '../dartc_runtime.dart';

/// An aligned byte count and a tag, which a caller that writes it leaves out.
/// The caller fills the payload before any read, publication or subsequent
/// collection.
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

/// The aligned byte count of an array, its tag and its length. What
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
const _grant = 0, _start = heapStart, _end = heapEnd;

// The words of a grant. In a chunk the second one names the first free span
// that comes after it. Elsewhere the search for narrow spans goes on there.
const _cursor = heapCursor, _spans = 32, _scan = _spans, _limit = heapLimit;
// Charge grants, independent of a region restoring an earlier cursor.
const _spent = 48;
const _grantWords = 4;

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

const _workTop = 56, _epoch = 64, _old = heapOld, _threshold = 80;
const _budget = 88;
// The bytes that this collection read apart from the objects it marked.
const _scanned = 96;
// A displacement below 128 takes one byte on x86-64.
const _top = 104;
// How much of the arena the program does without. A collection comes before it
// uses that too.
const _idle = 112;
// Where the arena began to grow for the array being made. What it adds is
// still zero.
const _added = 120;
// The bytes of the marked objects in which there are no references.
const _untraced = heapUntraced;
// Not zero while the grant in use is in a chunk. It is more than any budget.
const _mode = 136, _inChunks = 1 << 40;
// Where nothing moves, the end of the last mark of a collection. What follows
// was granted at once.
const _tail = _mode, _collections = 144;
// The largest arena so far, all that was granted before this collection, and
// how much of that came before the program last needed all that it may use, or
// less than zero in a frugal program.
const _largest = heapLargest, _granted = 160, _needed = 168;
// What a collection marks before other threads help.
const _alone = 176;

const _heapStateBytes = _nurseryEnd;
// In an isolate, the memory for its heap, before it uses that too.
const _held = _heapStateBytes;
const _reuse = Declaration(library: 'dartc:runtime', name: 'refill');
const _gatherSpans = Declaration(library: 'dartc:runtime', name: 'gatherSpans');
const _walkSpans = Declaration(library: 'dartc:runtime', name: 'walkSpans');
const _keepSpan = Declaration(library: 'dartc:runtime', name: 'keepSpan');

// Occupancy follows the allocation alignment. An isolated free word
// cannot hold even the smallest object, but may join its neighbours.
const _minimum = 16, _granule = 1 << granuleBits;
// A word of marks that starts free, busy, free would name an object of one
// granule. It tells instead for how many words of marks its object goes on.
const _wideMark = 1 << 62;
// A span this wide covers a whole word of marks wherever it begins.
const _wideBits = wideBits, _wide = 1 << _wideBits;
// The shortest span that is worth a search. An object in a shorter one than a
// line of the cache shares it with others anyway.
const _line = 64;

/// The address space of a heap for objects of up to 1 << [bits] bytes. It is
/// reserved once. Occupancy bits run backwards from the work stack.
/// The marks of an object tell which granules it covers.
/// Between collections it holds remembered owners. During tracing an
/// object is either waiting for its strong scan or has had that scan
/// and may be waiting for its weak decision at the opposite end.
final class const HeapSpace([final int bits = 33]) {
  /// A process of a mobile system has at most 512 GiB, for the heaps of all its
  /// threads.
  static const mobile = HeapSpace(30);

  int get objects => 1 << bits;

  // The gap below the bitmap holds one mask and 64 heads per row. There is one
  // for each exponent of a wide size.
  int get _rows => bits - _wideBits + 1;
  int get _indexBytes => _rows * 65 * 8;

  /// After the index comes a word for each chunk, which is zero unless new
  /// objects go there, and else one more than the objects that stay.
  int get _nooks => objects + (1 << 14);

  /// From the work stack back to those words, which takes no register.
  int get _nookPlace => _nooks - workStart;

  /// Where the objects wait that a collection has yet to visit. There is a word
  /// for each that could live, but few are ever in use.
  int get workStart => marksEnd(bits);
  int get workEnd => workStart + objects ~/ _minimum * 8;
}

/// The heap's first size.
const _chunk = chunkBytes;
const _minimumWindow = 8 * _chunk;

/// Up to 16 MiB of traced objects have at least as much room as they take, and
/// more than that have less. A program that moves objects has half of that until
/// it was granted [_longRun]. One that ends before would pay more for new pages
/// than it saves by tracing less.
const _rootScale = stressesCollector ? 1 << 6 : 1 << 12;
const _longRun = stressesCollector ? 1 << 20 : 1 << 28;

// Marking arms the barrier. The first store clears it without changing
// the color. A fresh allocation starts with both bytes clear.
const _armed = 4, _color = markPlace;

/// The system calls that map pages and that end the process.
///
/// A Mach-O image has no entry that runs when it is unloaded, so the first
/// mapping registers `release`, if any, with `atexit`. Darwin runs such a
/// handler when its process exits or the image that holds it is unloaded.
typedef PageServices = ({
  Declaration map,

  /// What maps new usable memory of a size, if the program has that.
  Declaration? mapNew,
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

  /// The advice of [discardPages] that asks for large pages, if there is one. The
  /// next number refuses them. A kernel that has none fails, which does no harm.
  int? large,
  String? release,

  /// What the first mapping calls after that, as [watchProcess].
  Declaration? watch,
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

  /// Whether the program is large enough for the code that moves new objects.
  final bool large = false,

  /// Whether pages take memory from others only once they are used.
  final bool overcommits = true,

  /// Whether the first use of a page of the work stack makes it usable, on a
  /// system where the heap otherwise does so for all that it could need.
  final bool commitsOnUse = false,
  final HeapSpace space = const HeapSpace(),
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

  /// Whether an object is mostly what comes next in the grant in use.
  bool get _bumps => !_rootless && !everyAllocation;

  /// Whether new objects go into chunks, from which those that live on move away.
  late final bool moves = large && indexed;

  bool get _native => layouts.any((c) => c.weak?.native != null);

  int get bytes {
    if (_rootless) return youngLimit + 8;
    if (indexed || counted || everyAllocation) return _heapStateBytes;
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
    // Where nothing moves, a buffer is an array like others.
    final buffers = {
      for (final MapEntry(key: base, value: id) in _buffers.entries)
        if (entries.contains(id)) base: id,
    };
    if (moves) entries = {...entries, ...buffers.keys};
    final features = _Features(this, entries);
    final alone = ownsCursor && _rootless && entries.length == 1;
    final arrays = [
      for (final id in [allocateUnset, allocateBytes, allocateReferences])
        if (entries.contains(id) || buffers.containsKey(id)) id,
    ];
    final shared = arrays.where((id) => id != allocateUnset).length == 2;
    // In this order the loops of small programs need the least padding.
    return [
      _frameLookup(instructionBytes, anchor: anchor, features: modules),
      _Allocator(pages, this).build(
        grant?.bytes != null &&
            entries.length == 1 &&
            entries.contains(allocateObject),
      ),
      for (final id in arrays)
        _array(
          pages,
          entries.contains(id) ? id : buffers[id]!,
          like: id,
          alone: alone,
          shared: shared,
          plan: this,
        ),
      if (shared) _cleared(this),
      _Collector(pages, anchor, features, threads: threads).build(),
      if (entries.contains(rememberStore)) _remember(),
      if (entries.contains(rememberElement))
        _rememberPart(this, whole: entries.contains(rememberStore)),
      if (indexed) ...[
        _Refill(space, moves: moves).build(),
        if (moves) ..._nurseryServices(pages, features),
        _gather(pages, space, moves: moves),
        _insert(space, moves: moves),
      ],
      _reportExhausted(pages),
      if (!indexed && !_rootless) _hole(space),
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
      if (entries.contains(hashAddress)) _firstAddress(moves: moves),
      if (entries.contains(holdObjects)) _holdStill(moves: moves),
      if (!moves)
        for (final MapEntry(key: base, value: id) in buffers.entries)
          if (entries.contains(base)) _sameAs(id, base),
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
      final size = plan.space.objects ~/ row.bytes * 8;
      if (size > bytes) bytes = size;
    }
    return bytes;
  }

  late final int registrations =
      plan.space.workEnd + (dartEvents ? _queueBytes(resource: false) : 0);
  late final int mapped = plan._rootless
      ? plan.space.objects
      : registrations + (native ? _queueBytes(resource: true) : 0);
}

const _returnsReference = CallSignature(returnsReference: true);

/// All paths borrow space from the same run. Only a refill may collect.
(ValueId, ValueId, ValueId) _claim(
  WordBlock attempt,
  WordBlock fits,
  WordBlock short,
  ValueId heap,
  ValueId bytes,
) {
  final cursor = attempt.read(heap, _cursor);
  final after = attempt.sum(cursor, bytes);
  final limit = attempt.read(heap, _limit);
  attempt.branch(attempt.less(limit, after), short, fits);
  fits.write(heap, _cursor, after);
  return (cursor, after, limit);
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
    final [request, tag] = entry.parameters;
    bytes = request;
    if (plan._rootless && initial) {
      final opened = f.block(1);
      _openArena(entry, pages, bytes, f.block(), opened);
      _tag(opened, opened.parameters.single, tag);
      return f.finish(signature: _returnsReference);
    }
    if (plan._rootless) {
      final arena = _Arena(
        f,
        entry,
        pages,
        plan.space.objects,
        handsOn: plan.handsOn,
      );
      final (b, base) = arena.reissue(bytes);
      _tag(b, base, tag);
      return f.finish(signature: _returnsReference);
    }

    final attempt = f.block(1), none = f.block(), fits = f.block();
    CallDirect collect() =>
        CallDirect(_collectGarbage, [], collects: true, capture: capture);
    if (everyAllocation) entry.add(collect());
    heap = entry.data(heapState);
    var first = entry;
    if (!everyAllocation) {
      // The usual way is in front of the loop, so it needs no frame.
      final usual = f.block();
      first = f.block();
      final (cursor, _, _) = _claim(entry, usual, first, heap, bytes);
      _tag(usual, cursor, tag);
    }
    first.jump(attempt, [first.number(everyAllocation ? 1 : 0)]);
    final (cursor, after, limit) = _claim(attempt, fits, none, heap, bytes);
    if (everyAllocation) fits.write(heap, _limit, after);
    _tag(fits, cursor, tag);

    final later = f.block(), exhausted = f.block();
    again = f.block();
    grow = f.block();
    collected = attempt.parameters.single;
    start = none.read(heap, _start);
    end = none.read(heap, _end);
    retry = attempt.edge([collected]);
    var short = none;
    if (plan._native) {
      short = f.block();
      none.branch(none.read(heap, _threshold), short, again);
    }
    if (reuse) {
      _tryRefill(short, later, exhausted, tag);
    } else {
      final more = short.less(limit, end);
      short.branch(more, later, exhausted);
      later.call(_nextHole, [limit]);
      later.end = Jump(retry);
      exhausted.branch(collected, grow, again);
    }
    // Zero until collection, one after a full walk, two after a young one.
    final young = again.add(collect());
    again.jump(attempt, [again.offset(young, 1)]);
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
    short.branch(start, later, again);
    final found = later.call(plan.moves ? _renew : _reuse, [bytes]);
    final ready = f.block();
    later.branch(found, ready, exhausted);
    _tag(ready, found, tag);
    final enough = exhausted.less(
      exhausted.sum(
        // Where chunks are full, a collection comes first.
        plan.moves ? exhausted.sum(bytes, exhausted.read(heap, _mode)) : bytes,
        exhausted.read(heap, _spent),
      ),
      exhausted.read(heap, _budget),
    );
    final pressure = f.block();
    exhausted.branch(
      exhausted.choose(collected, collected, enough),
      grow,
      pressure,
    );
    final threshold = pressure.read(heap, _threshold);
    final budget = pressure.read(heap, _budget);
    final large = pressure.less(budget, pressure.scaled(bytes, 2));
    final occupied = pressure.read(heap, _old);
    final roomy = pressure.less(
      pressure.scaled(occupied, 2),
      pressure.distance(start, end),
    );
    final trace = pressure.choose(large, roomy, large);
    pressure.write(
      heap,
      _threshold,
      pressure.choose(trace, pressure.number(0), threshold),
    );
    pressure.jump(again);
  }

  void _growArena() {
    final base = grow.read(heap, _cursor);
    final wanted = grow.distance(start, grow.sum(base, bytes));
    final failed = f.block(), grown = f.block(), stop = f.block();
    final beyond = grow.shiftedRight(wanted, plan.space.bits);
    grow.branch(beyond, failed, grown);
    // Retry a partial trace once with the remembered generation included.
    failed.write(heap, _threshold, failed.number(0));
    failed.branch(failed.equal(collected, failed.number(1)), stop, again);
    _abort(stop);

    final rounded = grown.sum(start, grown.chunks(wanted));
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
