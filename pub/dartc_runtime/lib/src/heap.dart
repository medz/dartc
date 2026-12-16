part of '../dartc_runtime.dart';

/// A tag and an aligned byte count. The caller fills the payload before
/// any read, publication or subsequent collection.
const allocateObject = (library: 'dartc:runtime', name: 'allocate');

/// A tag and a byte count. Return an aligned object with zeroed fields.
const allocateInitialized = (library: 'dartc:runtime', name: 'initialize');
const allocateBytes = (library: 'dartc:runtime', name: 'allocateBytes');
const allocateReferences = (
  library: 'dartc:runtime',
  name: 'allocateReferences',
);

/// Returns one for a young collection and zero for a full trace or mapping.
const collectGarbage = (library: 'dartc:runtime', name: 'collect');

/// Called after a reference is stored into an object that may be old.
const rememberStore = (library: 'dartc:runtime', name: 'remember');

const _nextHole = (library: 'dartc:runtime', name: 'hole');

/// The active grant, arena bounds and collection state of one isolate.
const heapState = 'dartc.heap';

/// Per class tag, the object's words and the fields that hold references.
const heapLayouts = 'dartc.layouts';

/// Per return address of a call that can collect, the reference slots.
const heapSafepoints = 'dartc.safepoints';

const _scan = 0, _start = 8, _cursor = 16, _limit = 24;
const _fresh = 32, _grant = 40, _end = 48;

/// A refill may change a grant even when no collection takes place.
const youngCursor = _cursor, youngLimit = _limit;
const youngFresh = _fresh, youngGrant = _grant;

extension on WordBlock {
  void grant(ValueId heap, ValueId base, {ValueId? cursor}) {
    final sequence = add(LoadWord(heap, .word, _grant));
    add(StoreWord(heap, cursor ?? base, .word, _cursor));
    add(StoreWord(heap, base, .word, _fresh));
    add(StoreWord(heap, offset(sequence, 1), .word, _grant));
  }
}

const _workTop = 56, _epoch = 64, _old = 72, _threshold = 80;
const _budget = 88;
// Charge grants, independent of a region restoring an earlier cursor.
const _top = 136, _spent = 144;
const _back = 152, _bscan = 160;
const _ahead = _bscan + 8, _edge = _ahead + 8;

// Four occupancy words cover a group. Every run that wide includes
// a full word. Use exact eight-byte steps below it and exponents above.
const _groupShift = 12, _group = 1 << _groupShift;
const _ways = 64, _slots = ((_lastFixed - _minimum) ~/ 8 + 1) * _ways;
const _buckets = _group ~/ 8 + 34 - _groupShift;
const _leases = _edge + 8;
const _occupied = _leases + _slots * 16;
const _free = _occupied + ((_buckets + 63) ~/ 64) * 8;
// No free run has length zero. The first index word holds the next
// granule to consider when looking for an isolated free line.
const _singleNext = _free;
const heapStateBytes = _free + _buckets * 8;
const _reuse = (library: 'dartc:runtime', name: 'refill');

/// The address space the heap may grow into, reserved once, so objects
/// never move. Occupancy bits run backwards from the work stack.
/// A marked object covers every granule it touches.
/// Between collections it holds remembered owners. During tracing an
/// object is either waiting for its strong scan or has had that scan
/// and may be waiting for its weak decision at the opposite end.
// The compiler alone exceeds a GiB. Keep virtual space for a full live
// set and growth without committing the reservation up front.
const _reserve = 1 << 33;
// A mark belongs to the object. Occupancy coalesces adjacent bytes
// only when finding space for subsequent grants.
const _minimum = 16, _granule = 32;
const _wide = 2 * 64 * _granule;
// One guard word below the last possible line. Keep offsets page aligned.
const _work = _reserve + _reserve ~/ (8 * _granule) + _chunk;
const _vectorBytes = _reserve ~/ _minimum * 8;
const _workEnd = _work + _vectorBytes;

/// The heap's first size.
const _chunk = 1 << 16;
const _minimumWindow = 8 * _chunk;

// Marking arms the barrier. The first store clears it without changing
// the color. A fresh allocation starts with both bytes clear.
const _armed = 4, _color = 5;

/// The system calls that map pages and that end the process.
typedef PageServices = ({Declaration map, Declaration abort, int anonymous});

/// The complete set of layouts and root sources determines both the
/// reserved bytes and the code that may access them.
final class HeapPlan(
  final Iterable<HeapLayout> layouts, {
  required final bool everyAllocation,
  final FrameUses? frames,
  final HeapRoots roots = const HeapRoots(),
}) {
  // No root can survive a call. A full trace would yield one free run.
  final bool _rootless =
      !everyAllocation &&
      frames != null &&
      !frames._saves &&
      !frames._slots &&
      roots.globals == null &&
      roots.suspended == null &&
      !layouts.any((c) => c.weak != null);

  late final bool indexed =
      !_rootless && !everyAllocation && layouts.any((c) => c.stride != 0);

  int get bytes {
    if (_rootless) return youngGrant + 8;
    if (indexed) return heapStateBytes;
    if (layouts.any((c) => c.weak?.native != null)) return _releasing + 8;
    if (layouts.any((c) => c.weak?.dartEvent == true)) return _deliveries + 8;
    return layouts.any((c) => c.weak != null) ? _waiting + 8 : _budget + 8;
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
  }) {
    final features = _Features(this, entries);
    final alone = ownsCursor && _rootless && entries.length == 1;
    return [
      _reserveInstance(allocateInitialized),
      if (entries.contains(allocateBytes))
        _array(pages, allocateBytes, 1, alone),
      if (entries.contains(allocateReferences))
        _array(pages, allocateReferences, 8, alone),
      for (final MapEntry(key: n, value: id) in referenceAllocations.entries)
        if (entries.contains(id))
          _reserveInstance(
            id,
            fixed: heapFormat.payload + 8 * n,
            count: n,
            lease: indexed,
          ),
      for (final MapEntry(key: bytes, value: id) in fixedAllocations.entries)
        if (entries.contains(id))
          _reserveInstance(id, fixed: bytes, lease: indexed),
      _Allocator(pages, this).build(
        grant?.bytes != null &&
            entries.length == 1 &&
            entries.contains(allocateObject),
      ),
      if (entries.contains(rememberStore)) _remember(),
      if (indexed)
        _Refill().build()
      else if (!_rootless)
        _hole(everyAllocation: everyAllocation, compact: features.compact),
      frameLookup(instructionBytes),
      _Collector(pages, anchor, features).build(),
      ..._lifetimeServices(features),
      if (entries.contains(hashAddress)) _identity(),
      if (entries.contains(inArena)) _contains(this),
      if (entries.contains(disposeHeap)) _dispose(features.mapped),
      if (entries.contains(copyPayload)) _clonePayload(features),
      for (final service in [
        sizeOfInstance,
        numberOfPointers,
        pointerOffset,
        deferredOffset,
        selfContained,
        hasAttachment,
      ])
        if (entries.contains(service)) _query(service, features),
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
  final bool compact =
      plan.layouts.isNotEmpty &&
      plan.layouts.every((c) => c.stride == 0 && c.bytes <= 32);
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
  bool get native => entries.contains(registerResource);
  bool get dartEvents => entries.contains(nextAttachment);
  int get mapped => plan._rootless
      ? _reserve
      : _workEnd +
            (dartEvents ? _vectorBytes : 0) +
            (native ? _vectorBytes : 0);
}

const _returnsReference = CallSignature(returnsReference: true);

/// An inline object is ready to scan as soon as its caller receives it.
/// Only the tag and element count cross the call.
LirFunction _array(PageServices pages, Declaration id, int stride, bool alone) {
  final f = WordBuilder(id);
  final entry = f.block(2), fits = f.block(), exhausted = f.block();
  final [tag, length] = entry.parameters;
  // Test the element count before scaling it or adding the header.
  final limit = (_reserve - heapFormat.payload) ~/ stride;
  entry.end = Branch(
    entry.add(SignedLessI64(entry.number(limit), length)),
    exhausted.edge(),
    fits.edge(),
  );
  _abort(exhausted, pages);
  final payload = stride == 1 ? length : fits.scaled(length, stride);
  final bytes = fits.alignedBytes(fits.offset(payload, heapFormat.payload));
  final WordBlock b;
  final ValueId result;
  if (alone) {
    // Every older allocation is dead. No caller can observe a cursor,
    // a grant number or a high water mark between these requests.
    (b, result) = _Arena(f, fits, pages, _reserve).base();
    b.add(StoreWord(result, tag, .word));
  } else {
    b = fits;
    result = b.add(
      CallDirect(
        allocateObject,
        [tag, bytes],
        collects: true,
        signature: _returnsReference,
      ),
    );
  }
  // Clear the type, elements and final padding even on a recycled grant.
  final start = heapFormat.offsetOf(0);
  b.add(
    CallDirect(
      (library: 'libc', name: 'memset'),
      [b.offset(result, start), b.number(0), b.offset(bytes, -start)],
    ),
  );
  b.add(StoreWord(result, length, .word, heapFormat.count));
  b.end = Return(result);
  return f.finish(signature: _returnsReference);
}

/// Each width owns a row of groups. All tags sharing a group use
/// the same width, so the last hit consumes the group exactly.
(WordBlock, ValueId, ValueId) _groupGrant(
  WordBuilder f,
  WordBlock entry,
  ValueId heap,
  ValueId tag,
  ValueId bytes,
  int fixed,
  WordBlock give,
  WordBlock fits,
) {
  final size = entry.number(_ways);
  final hash = entry.add(
    SubProductI64(tag, entry.add(UnsignedDivideI64(tag, size)), size),
  );
  final base = _leases + (fixed - _minimum) ~/ 8 * _ways * 16;
  final slot = entry.advance(entry.offset(heap, base), hash, 16);
  final current = entry.add(LoadWord(slot, .word));
  final next = entry.add(AddI64(current, bytes));
  final limit = entry.add(LoadWord(slot, .word, 8));
  final test = f.block(), refill = f.block(), global = f.block();
  entry.end = Branch(
    entry.add(SignedLessI64(limit, next)),
    test.edge(),
    give.edge([current, next]),
  );
  final stop = test.add(LoadWord(heap, .word, _limit));
  final begin = test.add(LoadWord(heap, .word, _cursor));
  final left = test.distance(begin, stop);
  final maximum = test.number(_group);
  final raw = test.smaller(left, maximum);
  final short = test.add(SignedLessI64(raw, test.add(AddI64(bytes, bytes))));
  test.end = Branch(short, global.edge(), refill.edge());
  final unit = refill.number(fixed);
  final extent = refill.add(
    MulI64(refill.add(UnsignedDivideI64(raw, unit)), unit),
  );
  final start = refill.add(SubI64(stop, extent));
  refill.add(StoreWord(heap, start, .word, _limit));
  refill.add(StoreWord(slot, stop, .word, 8));
  refill.end = Jump(give.edge([start, refill.add(AddI64(start, bytes))]));
  give.add(StoreWord(slot, give.parameters.last, .word));
  give.end = Jump(fits.edge([give.parameters.first]));
  return (global, begin, stop);
}

/// Share the zeroing loop across widths on a miss. Fixed-size entries
/// initialize their own payload on a hit.
LirFunction _reserveInstance(
  Declaration id, {
  int? fixed,
  int? count,
  bool lease = false,
}) {
  final f = WordBuilder(id);
  final entry = f.block(fixed == null ? 2 : 1);
  final hit = f.block(lease ? 2 : 0), fits = f.block(1);
  final tag = entry.parameters.first;
  final bytes = fixed == null
      ? entry.alignedBytes(entry.parameters.last)
      : entry.number(fixed);
  final heap = entry.add(DataAddress(heapState));
  final (global, main, limit) = lease
      ? _groupGrant(f, entry, heap, tag, bytes, fixed!, hit, fits)
      : (
          entry,
          entry.add(LoadWord(heap, .word, _cursor)),
          entry.add(LoadWord(heap, .word, _limit)),
        );
  final plus = global.add(AddI64(main, bytes));
  final give = lease ? f.block() : hit;
  final slow = f.block();
  global.end = Branch(
    global.add(SignedLessI64(limit, plus)),
    slow.edge(),
    give.edge(),
  );
  give.add(StoreWord(heap, plus, .word, _cursor));
  give.end = Jump(fits.edge([main]));
  final cursor = fits.parameters.single;
  final after = fits.add(AddI64(cursor, bytes));
  fits.add(StoreWord(cursor, tag, .word));
  final result = slow.add(
    CallDirect(
      fixed == null ? allocateObject : allocateInitialized,
      [tag, bytes],
      collects: true,
      signature: _returnsReference,
    ),
  );
  if (fixed == null) {
    final clear = f.block(2);
    fits.end = Jump(clear.edge([cursor, after]));
    slow.end = Jump(clear.edge([result, slow.add(AddI64(result, bytes))]));
    _initialize(f, clear, clear.parameters.first, clear.parameters.last);
  } else {
    final zero = fits.number(0);
    for (var i = 8; i < fixed; i += 8) {
      final value = i == heapFormat.count && count != null && count != 0
          ? fits.number(count)
          : zero;
      fits.add(InitializeWord(cursor, value, i));
    }
    fits.end = Return(cursor);
    if (count != null && count != 0) {
      slow.add(StoreWord(result, slow.number(count), .word, heapFormat.count));
    }
    slow.end = Return(result);
  }
  return f.finish(signature: _returnsReference);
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
      final opened = f.block();
      final address = _openArena(entry, pages, bytes, f.block(), opened);
      _tag(opened, address, tag);
      return f.finish(signature: _returnsReference);
    }
    if (plan._rootless) {
      final arena = _Arena(f, entry, pages, _reserve);
      final (b, base) = arena.reissue(bytes);
      _tag(b, base, tag);
      return f.finish(signature: _returnsReference);
    }

    final attempt = f.block(1), short = f.block(), fits = f.block();
    CallDirect collect() =>
        CallDirect(collectGarbage, [], collects: true, capture: capture);
    if (everyAllocation) entry.add(collect());
    heap = entry.add(DataAddress(heapState));
    entry.end = Jump(attempt.edge([entry.number(everyAllocation ? 1 : 0)]));
    final cursor = attempt.add(LoadWord(heap, .word, _cursor));
    final limit = attempt.add(LoadWord(heap, .word, _limit));
    final after = attempt.add(AddI64(cursor, bytes));
    attempt.end = Branch(
      attempt.add(SignedLessI64(limit, after)),
      short.edge(),
      fits.edge(),
    );
    fits.add(StoreWord(heap, after, .word, _cursor));
    if (everyAllocation) fits.add(StoreWord(heap, after, .word, _limit));
    _tag(fits, cursor, tag);

    final later = f.block(), exhausted = f.block();
    again = f.block();
    grow = f.block();
    collected = attempt.parameters.single;
    start = short.add(LoadWord(heap, .word, _start));
    end = short.add(LoadWord(heap, .word, _end));
    retry = attempt.edge([collected]);
    if (reuse) {
      _tryRefill(short, later, exhausted);
    } else {
      final more = short.add(SignedLessI64(limit, end));
      short.end = Branch(more, later.edge(), exhausted.edge());
      later.add(CallDirect(_nextHole, [limit]));
      later.end = Jump(retry);
      exhausted.end = Branch(collected, grow.edge(), again.edge());
    }
    // Zero until collection, one after a full walk, two after a young one.
    final young = again.add(collect());
    again.end = Jump(attempt.edge([again.offset(young, 1)]));
    final to = reuse ? grow.add(AddI64(end, bytes)) : after;
    _growArena(to, reuse ? end : null);
    return f.finish(signature: _returnsReference);
  }

  void _tag(WordBlock fits, ValueId cursor, ValueId tag) {
    fits.add(StoreWord(cursor, tag, .word));
    fits.end = Return(cursor);
  }

  void _tryRefill(WordBlock short, WordBlock later, WordBlock exhausted) {
    short.end = Branch(start, later.edge(), again.edge());
    final found = later.add(CallDirect(_reuse, [bytes]));
    later.end = Branch(found, retry, exhausted.edge());
    final enough = exhausted.add(
      SignedLessI64(
        exhausted.add(
          AddI64(bytes, exhausted.add(LoadWord(heap, .word, _spent))),
        ),
        exhausted.add(LoadWord(heap, .word, _budget)),
      ),
    );
    final pressure = f.block();
    exhausted.end = Branch(
      exhausted.add(SelectI64(collected, collected, enough)),
      grow.edge(),
      pressure.edge(),
    );
    final threshold = pressure.add(LoadWord(heap, .word, _threshold));
    final budget = pressure.add(LoadWord(heap, .word, _budget));
    final large = pressure.add(
      SignedLessI64(budget, pressure.scaled(bytes, 2)),
    );
    final occupied = pressure.add(LoadWord(heap, .word, _old));
    final roomy = pressure.add(
      SignedLessI64(
        pressure.scaled(occupied, 2),
        pressure.distance(start, end),
      ),
    );
    final trace = pressure.add(SelectI64(large, roomy, large));
    pressure.add(
      StoreWord(
        heap,
        pressure.add(SelectI64(trace, pressure.number(0), threshold)),
        .word,
        _threshold,
      ),
    );
    pressure.end = Jump(again.edge());
  }

  void _growArena(ValueId after, ValueId? base) {
    final failed = f.block(), grown = f.block(), stop = f.block();
    final back = base == null
        ? grow.offset(start, _reserve)
        : grow.add(LoadWord(heap, .word, _back));
    grow.end = Branch(
      grow.add(SignedLessI64(back, after)),
      failed.edge(),
      grown.edge(),
    );
    // Retry a partial trace once with the remembered generation included.
    failed.add(StoreWord(heap, failed.number(0), .word, _threshold));
    failed.end = Branch(
      failed.add(EqualI64(collected, failed.number(1))),
      stop.edge(),
      again.edge(),
    );
    _abort(stop, pages);

    final rounded = grown.add(
      AddI64(start, grown.chunks(grown.distance(start, after))),
    );
    if (base != null) {
      // Available space need only cover the request. Growth can stop
      // before the next chunk at any whole occupancy-word boundary.
      final last = grown.smaller(back, rounded);
      final width = grown.distance(base, after);
      final k = grown.number(_granule * 64);
      final extent = grown.scaled(
        grown.add(UnsignedDivideI64(grown.offset(width, _granule * 64 - 1), k)),
        _granule * 64,
      );
      final upper = grown.add(SubI64(back, extent));
      final small = grown.add(SignedLessI64(width, grown.number(_wide)));
      ValueId select(ValueId a, ValueId b) => grown.add(SelectI64(small, a, b));
      final lo = select(base, upper), hi = select(last, back);
      final next = select(last, base);
      grown.grant(heap, lo);
      grown.charge(heap, lo, hi);
      grown.add(StoreWord(heap, next, .word, _end));
      grown.add(StoreWord(heap, select(back, upper), .word, _back));

      grown.add(StoreWord(heap, hi, .word, _limit));
    } else {
      grown.add(StoreWord(heap, rounded, .word, _end));
      grown.add(StoreWord(heap, rounded, .word, _limit));
    }
    grown.end = Jump(retry);
  }
}

void _initialize(WordBuilder f, WordBlock fits, ValueId cursor, ValueId after) {
  fits.add(StoreWord(cursor, fits.number(0), .word, 8));
  // Every object holds at least one payload word. Clear backwards in pairs
  // so an odd final pair covers that word again, never the tag.
  final end = fits.offset(cursor, 16);
  final test = f.block(1), pair = f.block(), done = f.block();
  fits.end = Jump(test.edge([after]));
  final at = test.parameters.single;
  test.end = Branch(test.add(SignedLessI64(end, at)), pair.edge(), done.edge());
  final zero = pair.number(0);
  pair.add(InitializeWord(at, zero, -16));
  pair.add(InitializeWord(at, zero, -8));
  pair.end = Jump(test.edge([pair.offset(at, -16)]));
  done.end = Return(cursor);
}

ValueId _mapPages(WordBlock block, PageServices pages, ValueId bytes) =>
    block.add(
      CallDirect(pages.map, [
        block.number(0),
        bytes,
        block.number(3), // PROT_READ | PROT_WRITE
        block.number(2 | pages.anonymous), // MAP_PRIVATE
        block.number(-1),
        block.number(0),
      ]),
    );

/// The language leaves running out of memory to the implementation.
void _abort(WordBlock block, PageServices pages) {
  block.add(CallDirect(pages.abort, []));
  block.end = Return(block.number(0));
}

ValueId _word32(WordBlock block, ValueId base, ValueId index) => block.add(
  LoadWord(
    block.add(AddI64(base, block.add(MulI64(index, block.number(4))))),
    .word32,
  ),
);
