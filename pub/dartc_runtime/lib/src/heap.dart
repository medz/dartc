part of '../dartc_runtime.dart';

/// A tag and an aligned byte count. The caller fills the payload before
/// any read, publication or subsequent collection.
const allocateObject = (library: 'dartc:runtime', name: 'allocate');

/// A tag and a byte count. Return an aligned object with zeroed fields.
const allocateInitialized = (library: 'dartc:runtime', name: 'initialize');

/// All bytes of the new String must be written before it can be observed.
const allocateString = (library: 'dartc:runtime', name: 'allocateString');
const allocateBytes = (library: 'dartc:runtime', name: 'allocateBytes');
const allocateReferences = (
  library: 'dartc:runtime',
  name: 'allocateReferences',
);

/// A tag, an array, how many of its elements to copy and a larger count.
/// Zeros follow the copies. The caller remembers any references.
const extendBytes = (library: 'dartc:runtime', name: 'extendBytes');
const extendReferences = (library: 'dartc:runtime', name: 'extendReferences');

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
const _grant = 32, _end = 40;

/// A refill may change a grant even when no collection takes place.
const youngCursor = _cursor, youngLimit = _limit;
const youngGrant = _grant;

extension on WordBlock {
  void grant(ValueId heap, ValueId cursor) {
    final sequence = add(LoadWord(heap, .word, _grant));
    add(StoreWord(heap, cursor, .word, _cursor));
    add(StoreWord(heap, offset(sequence, 1), .word, _grant));
  }
}

const _workTop = 48, _epoch = 56, _old = 64, _threshold = 72;
const _budget = 80;
// Charge grants, independent of a region restoring an earlier cursor.
const _top = 128, _spent = 136;

const heapStateBytes = _spent + 8;
const _reuse = (library: 'dartc:runtime', name: 'refill');

/// The address space the heap may grow into, reserved once, so objects
/// never move. Occupancy bits run backwards from the work stack.
/// A marked object covers every granule it touches.
/// Between collections it holds remembered owners. During tracing an
/// object is either waiting for its strong scan or has had that scan
/// and may be waiting for its weak decision at the opposite end.
const _reserve = 1 << 33;
// Occupancy follows the allocation alignment. An isolated free word
// cannot hold even the smallest object, but may join its neighbours.
const _minimum = 16, _granule = 8;
// The gap below the bitmap holds one mask and 64 heads per row.
const _rows = 26; // Exact words followed by exponents 9 through 33.
const _indexBytes = _rows * 65 * 8;
const _work = _reserve + _reserve ~/ (8 * _granule) + _chunk;
const _workEnd = _work + _reserve ~/ _minimum * 8;

/// The heap's first size.
const _chunk = 1 << 16;
const _minimumWindow = 8 * _chunk;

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
  Declaration abort,
  int anonymous,
  String? release,
});

const releaseAtUnload = (library: 'libc', name: 'atexit');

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

  /// Emit the same claim as the allocator for a fixed-size instance
  /// whose whole payload fits one pair of stores. At the edge of the
  /// run the caller still supplies both original arguments and roots.
  /// [written] is the end of the prefix the caller writes immediately,
  /// before it can read, publish or collect the new object.
  LirFunction? claim(int bytes, int written) {
    if (everyAllocation ||
        _rootless ||
        bytes != heapFormat.allocationSize(1) &&
            bytes != heapFormat.allocationSize(2)) {
      return null;
    }
    final f = WordBuilder(allocateInitialized);
    final entry = f.block(2), fits = f.block(), slow = f.block()..cold = true;
    final done = f.block(1);
    final heap = entry.add(DataAddress(heapState));
    final (cursor, _, _) = _claim(entry, fits, slow, heap, entry.number(bytes));
    fits.add(StoreWord(cursor, entry.parameters.first, .word));
    if (written < bytes) {
      final zero = fits.number(0);
      for (var at = written; at < bytes; at += 8) {
        fits.add(InitializeWord(cursor, zero, at));
      }
    }
    fits.end = Jump(done.edge([cursor]));
    slow.end = Return(
      slow.add(
        CallDirect(
          allocateInitialized,
          entry.parameters,
          collects: true,
          signature: _returnsReference,
        ),
      ),
    );
    done.end = Return(done.parameters.single);
    return f.finish(signature: _returnsReference);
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
      _reserveInstance(),
      if (entries.contains(allocateString))
        _array(pages, allocateString, 1, alone),
      if (entries.contains(allocateBytes))
        _array(pages, allocateBytes, 1, alone),
      if (entries.contains(allocateReferences))
        _array(pages, allocateReferences, 8, alone),
      if (entries.contains(extendBytes)) _extension(pages, extendBytes, 1),
      if (entries.contains(extendReferences))
        _extension(pages, extendReferences, 8),
      _Allocator(pages, this).build(
        grant?.bytes != null &&
            entries.length == 1 &&
            entries.contains(allocateObject),
      ),
      if (entries.contains(rememberStore)) _remember(),
      if (indexed) _Refill().build() else if (!_rootless) _hole(),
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
LirFunction _array(PageServices pages, Declaration id, int stride, bool alone) {
  final f = WordBuilder(id);
  final entry = f.block(2);
  final [tag, length] = entry.parameters;
  final (fits, bytes) = _arrayBytes(f, entry, length, stride, pages);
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
  if (id == allocateString) {
    // The caller fills the payload. Equality also reads the padding at
    // the end of the last word. For an empty String this is the count.
    final zero = b.number(0);
    b.write(result, heapFormat.offsetOf(0), zero);
    b.write(b.add(AddI64(result, bytes)), -8, zero);
  } else {
    _clearPayload(b, result, bytes);
  }
  b.add(StoreWord(result, length, .word, heapFormat.count));
  b.end = Return(result);
  return f.finish(signature: _returnsReference);
}

/// The aligned size of an array of [length] elements, in the block that
/// follows the check. Test the count before scaling it or adding the header.
(WordBlock, ValueId) _arrayBytes(
  WordBuilder f,
  WordBlock entry,
  ValueId length,
  int stride,
  PageServices pages,
) {
  final fits = f.block(), exhausted = f.block();
  final limit = (_reserve - heapFormat.payload) ~/ stride;
  entry.end = Branch(
    entry.add(SignedLessI64(entry.number(limit), length)),
    exhausted.edge(),
    fits.edge(),
  );
  _abort(exhausted, pages);
  // A whole-word array already ends on a word boundary.
  return (
    fits,
    stride == 1
        ? fits.alignedBytes(length, header: heapFormat.payload)
        : fits.offset(fits.scaled(length, stride), heapFormat.payload),
  );
}

LirFunction _extension(PageServices pages, Declaration id, int stride) {
  final f = WordBuilder(id);
  final entry = f.block(4);
  final [tag, source, count, length] = entry.parameters;
  final (b, bytes) = _arrayBytes(f, entry, length, stride, pages);
  final result = b.add(
    CallDirect(
      allocateObject,
      [tag, bytes],
      collects: true,
      signature: _returnsReference,
    ),
  );
  b.write(result, heapFormat.offsetOf(0), b.number(0));
  b.add(StoreWord(result, length, .word, heapFormat.count));
  final copied = stride == 1 ? count : b.scaled(count, stride);
  final to = b.offset(result, heapFormat.payload);
  b.add(
    CallDirect(
      (library: 'libc', name: 'memcpy'),
      [to, b.offset(source, heapFormat.payload), copied],
    ),
  );
  final end = b.add(AddI64(to, copied));
  final rest = b.add(SubI64(b.add(AddI64(result, bytes)), end));
  b.add(
    CallDirect((library: 'libc', name: 'memset'), [end, b.number(0), rest]),
  );
  b.end = Return(result);
  return f.finish(
    signature: const CallSignature(references: {1}, returnsReference: true),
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
  final after = attempt.add(AddI64(cursor, bytes));
  final limit = attempt.add(LoadWord(heap, .word, _limit));
  attempt.end = Branch(
    attempt.add(SignedLessI64(limit, after)),
    short.edge(),
    fits.edge(),
  );
  fits.add(StoreWord(heap, after, .word, _cursor));
  return (cursor, after, limit);
}

/// A caller may publish the object before initializing every field.
LirFunction _reserveInstance() {
  final f = WordBuilder(allocateInitialized);
  final entry = f.block(2);
  final [tag, request] = entry.parameters;
  final bytes = entry.alignedBytes(request);
  final result = entry.add(
    CallDirect(
      allocateObject,
      [tag, bytes],
      collects: true,
      signature: _returnsReference,
    ),
  );
  _clearPayload(entry, result, bytes);
  entry.end = Return(result);
  return f.finish(signature: _returnsReference);
}

/// Include the type, elements and final padding even on a recycled grant.
void _clearPayload(WordBlock b, ValueId result, ValueId bytes) {
  final start = heapFormat.offsetOf(0);
  b.add(
    CallDirect(
      (library: 'libc', name: 'memset'),
      [b.offset(result, start), b.number(0), b.offset(bytes, -start)],
    ),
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
    final (cursor, after, limit) = _claim(attempt, fits, short, heap, bytes);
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
      _tryRefill(short, later, exhausted, tag);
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
    _growArena();
    return f.finish(signature: _returnsReference);
  }

  void _tag(WordBlock fits, ValueId cursor, ValueId tag) {
    fits.add(StoreWord(cursor, tag, .word));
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

  void _growArena() {
    final base = grow.add(LoadWord(heap, .word, _cursor));
    final after = grow.add(AddI64(base, bytes));
    final failed = f.block(), grown = f.block(), stop = f.block();
    final back = grow.offset(start, _reserve);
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
    if (plan.indexed) {
      grown.grant(heap, base);
      grown.charge(heap, base, rounded);
      grown.add(StoreWord(heap, rounded, .word, _scan));
    }
    grown.add(StoreWord(heap, rounded, .word, _end));
    grown.add(StoreWord(heap, rounded, .word, _limit));
    grown.end = Jump(retry);
  }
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
