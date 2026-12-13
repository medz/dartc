part of '../dartc_runtime.dart';

/// Allocates an object from its class tag and size in bytes when the hole
/// at the cursor cannot hold it.
const allocateObject = (library: 'dartc:runtime', name: 'allocate');
const allocateBytes = (library: 'dartc:runtime', name: 'allocateBytes');
const allocateReferences = (
  library: 'dartc:runtime',
  name: 'allocateReferences',
);
const collectGarbage = (library: 'dartc:runtime', name: 'collect');

/// Called after a reference is stored into an object that may be old.
const rememberStore = (library: 'dartc:runtime', name: 'remember');

const _nextHole = (library: 'dartc:runtime', name: 'hole');

/// The heap of one isolate. The start of the arena, the cursor,
/// the limit, the count of collections, the base and sequence number
/// of the active grant, where the heap ends, the top of the work stack, the
/// bytes the running collection marked, the bytes marked until the last
/// collection, the bytes that start the next full collection and the bytes
/// a collection leaves free.
const heapState = 'dartc.heap';

/// Per class tag, the object's words and the fields that hold references.
const heapLayouts = 'dartc.layouts';

/// Per return address of a call that can collect, the reference slots.
const heapSafepoints = 'dartc.safepoints';

const _scan = 0, _start = 8, _cursor = 16, _limit = 24;
const _epoch = 32, _fresh = 40, _grant = 48;
const _end = 56;

/// The active run and collection number in [heapState]. A refill may
/// change the run even when no collection takes place.
const youngCursor = _cursor, youngLimit = _limit, youngEpoch = _epoch;
const youngFresh = _fresh, youngGrant = _grant;

extension on WordBlock {
  void grant(ValueId heap, ValueId base) {
    final sequence = add(LoadWord(heap, .word, _grant));
    add(StoreWord(heap, base, .word, _cursor));
    add(StoreWord(heap, base, .word, _fresh));
    add(StoreWord(heap, offset(sequence, 1), .word, _grant));
  }
}

const _workTop = 64, _traced = 72, _old = 80, _threshold = 88;
const _budget = 96;
// Charge grants, independent of a region restoring an earlier cursor.
const _top = 144, _spent = 152;
const _free = _spent + 8;

/// Fixed-size plans need no attachment, native or free-run state.
const fixedHeapBytes = _budget + 8;
// Exact classes cover one word of the line map. Longer runs are grouped
// by exponent and have room for an extra link to skip repeated lengths.
const _exactShift = 8, _exact = 1 << _exactShift;
const heapStateBytes = _free + _exact + (34 - _exactShift) * 8;
const _retry = (library: 'dartc:runtime', name: 'acquire');
const _reuse = (library: 'dartc:runtime', name: 'refill');

/// The address space the heap may grow into, reserved once, so objects
/// never move. A byte per line after it, in reverse order, tells whether a
/// marked object lies in the line; a byte per granule after those tells
/// whether the object starting there is marked. The work stack follows.
/// Between collections it holds remembered owners. During tracing an
/// object is either waiting for its strong scan or has had that scan
/// and may be waiting for its weak decision at the opposite end.
// The compiler alone exceeds a GiB. Keep virtual space for a full live
// set and growth without committing the reservation up front.
const _reserve = 1 << 33;
const _lineShift = 7, _lineBytes = 1 << _lineShift, _granule = 16;
// One guard word below the last possible line. Keep offsets page aligned.
const _marks = _reserve + _reserve ~/ _lineBytes + _chunk;
const _work = _marks + _reserve ~/ _granule;
const _vectorBytes = _reserve ~/ _granule * 8;
const _workEnd = _work + _vectorBytes;

/// The heap's first size.
const _chunk = 1 << 16;

/// The mark byte of an old object that is remembered.
const _remembered = 2;

/// The system calls that map pages and that end the process.
typedef PageServices = ({Declaration map, Declaration abort, int anonymous});

final class _Features(
  Iterable<HeapLayout> layouts,
  final Set<Declaration> entries,
) {
  // A row property identical in every emitted descriptor is an immediate.
  final int? width =
      layouts.isNotEmpty &&
          layouts.every((c) => c.stride == 0 && c.bytes == layouts.first.bytes)
      ? layouts.first.bytes
      : null;
  final bool compact =
      layouts.isNotEmpty &&
      layouts.every((c) => c.stride == 0 && c.bytes <= _lineBytes);
  final bool suffix =
      layouts.isNotEmpty &&
      layouts.every(
        (c) =>
            c.stride == 0 &&
            c.references.indexed.every(
              (e) => e.$2 == c.fields - c.references.length + e.$1,
            ),
      );
  final bool inline = layouts.any((c) => c.stride != 0);
  final bool weak = layouts.any((c) => c.weak != null);
  final bool conditional = layouts.any((c) => c.deferred.length == 2);
  final WeakFields? attachment = layouts
      .map((c) => c.weak)
      .whereType<WeakFields>()
      .where((w) => w.native != null)
      .firstOrNull;
  bool get native => entries.contains(registerResource);
  bool get dartEvents => entries.contains(nextAttachment);
  int get mapped =>
      _workEnd + (dartEvents ? _vectorBytes : 0) + (native ? _vectorBytes : 0);
}

/// Native bodies use one cursor, mark set, work area and frame map. Callers
/// with partially initialized instances require a zeroed payload.
List<LirFunction> heapServices(
  PageServices pages, {
  required String anchor,
  required bool everyAllocation,
  required bool remembers,
  int instructionBytes = 4,
  FrameUses? frames,
  HeapRoots roots = const HeapRoots(),
  bool initializes = false,
  Iterable<HeapLayout> layouts = const [],
  Set<Declaration> entries = const {},
}) {
  final features = _Features(layouts, entries);
  final inline = initializes && !everyAllocation;
  return [
    if (inline) _reserveInstance(allocateObject, _retry),
    if (entries.contains(allocateBytes)) _array(allocateBytes, 1),
    if (entries.contains(allocateReferences)) _array(allocateReferences, 8),
    for (final MapEntry(key: bytes, value: id) in fixedAllocations.entries)
      if (entries.contains(id))
        _reserveInstance(id, inline ? _retry : allocateObject, fixed: bytes),
    _allocate(
      inline ? _retry : allocateObject,
      pages,
      everyAllocation: everyAllocation,
      initializes: initializes,
      reuse: features.inline && !everyAllocation,
      capture: frames?._registers,
    ),
    if (remembers) _remember(),
    if (features.inline && !everyAllocation) ...[
      _refill(),
    ] else
      _hole(everyAllocation: everyAllocation),
    frameLookup(instructionBytes, uses: frames),
    _Collector(
      pages,
      anchor,
      everyAllocation,
      roots,
      features,
      frames ?? FrameUses.all(),
    ).build(),
    ..._lifetimeServices(features),
    if (entries.contains(hashAddress)) _identity(),
    if (entries.contains(inArena)) _contains(),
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

const _returnsReference = CallSignature(returnsReference: true);

/// The line of [address], counted from the heap's [start].
ValueId _line(WordBlock block, ValueId start, ValueId address) => block.add(
  UnsignedDivideI64(
    block.add(SubI64(address, start)),
    block.number(_lineBytes),
  ),
);

/// An inline object is ready to scan as soon as its caller receives it.
/// Only the tag and element count cross the call.
LirFunction _array(Declaration id, int stride) {
  final f = WordBuilder(id);
  final b = f.block(2);
  final [tag, length] = b.parameters;
  final payload = stride == 1 ? length : b.scaled(length, stride);
  final bytes = b.offset(payload, heapFormat.payload);
  final result = b.add(
    CallDirect(
      allocateObject,
      [tag, bytes],
      collects: true,
      signature: _returnsReference,
    ),
  );
  b.add(StoreWord(result, length, .word, heapFormat.count));
  b.end = Return(result);
  return f.finish(signature: _returnsReference);
}

/// Mixed callers let the allocator initialize the payload. Tail-transfer
/// only a miss, so preserving the register bank costs nothing on a hit.
LirFunction _reserveInstance(Declaration id, Declaration miss, {int? fixed}) {
  final f = WordBuilder(id);
  final entry = f.block(fixed == null ? 2 : 1),
      fits = f.block(),
      slow = f.block();
  final tag = entry.parameters.first;
  final bytes = fixed == null
      ? entry.alignedBytes(entry.parameters.last)
      : entry.number(fixed);
  final heap = entry.add(DataAddress(heapState));
  final cursor = entry.add(LoadWord(heap, .word, _cursor));
  final limit = entry.add(LoadWord(heap, .word, _limit));
  final after = entry.add(AddI64(cursor, bytes));
  entry.end = Branch(
    entry.add(SignedLessI64(limit, after)),
    slow.edge(),
    fits.edge(),
  );
  fits.add(StoreWord(heap, after, .word, _cursor));
  final zero = fixed == null ? null : fits.number(0);
  fits.add(StoreWord(cursor, tag, .word));
  if (fixed == null) {
    _initialize(f, fits, cursor, after);
  } else {
    for (var i = 8; i < fixed; i += 8) {
      fits.add(StoreWord(cursor, zero!, .word, i));
    }
    fits.end = Return(cursor);
  }
  slow.end = Return(
    slow.add(
      CallDirect(
        miss,
        [tag, bytes],
        collects: true,
        signature: _returnsReference,
      ),
    ),
  );
  return f.finish(signature: _returnsReference);
}

/// Search free lines, collect once, then grow by the missing extent.
/// A stress allocation collects first and consumes its whole grant.
LirFunction _allocate(
  Declaration entryPoint,
  PageServices pages, {
  required bool everyAllocation,
  required bool initializes,
  required bool reuse,
  required Set<int>? capture,
}) {
  final f = WordBuilder(entryPoint);
  final entry = f.block(2), attempt = f.block(1), short = f.block();
  final fits = f.block(), later = f.block(), exhausted = f.block();
  final again = f.block(), grow = f.block();
  final [tag, size] = entry.parameters;
  final bytes = initializes && everyAllocation
      ? entry.alignedBytes(size)
      : size;
  CallDirect collect() =>
      CallDirect(collectGarbage, [], collects: true, capture: capture);
  if (everyAllocation) entry.add(collect());
  final heap = entry.add(DataAddress(heapState));
  entry.end = Jump(attempt.edge([entry.number(everyAllocation ? 1 : 0)]));

  final collected = attempt.parameters.single;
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
  fits.add(StoreWord(cursor, tag, .word));
  if (initializes) {
    _initialize(f, fits, cursor, after);
  } else {
    fits.end = Return(cursor);
  }

  final start = short.add(LoadWord(heap, .word, _start));
  final end = short.add(LoadWord(heap, .word, _end));
  final retry = attempt.edge([collected]);
  if (reuse) {
    short.end = Branch(start, later.edge(), again.edge());
    final found = later.add(CallDirect(_reuse, [bytes]));
    later.end = Branch(found, retry, exhausted.edge());
    final enough = exhausted.add(
      SignedLessI64(
        exhausted.add(LoadWord(heap, .word, _spent)),
        exhausted.add(LoadWord(heap, .word, _budget)),
      ),
    );
    exhausted.end = Branch(
      exhausted.add(SelectI64(collected, collected, enough)),
      grow.edge(),
      again.edge(),
    );
  } else {
    short.end = Branch(
      short.add(SignedLessI64(limit, end)),
      later.edge(),
      exhausted.edge(),
    );
    later.add(CallDirect(_nextHole, [limit]));
    later.end = Jump(retry);
    exhausted.end = Branch(collected, grow.edge(), again.edge());
  }
  again.add(collect());
  again.end = Jump(attempt.edge([again.number(1)]));
  final to = reuse ? grow.add(AddI64(end, bytes)) : after;
  final span = reuse ? (end, collected, again.edge()) : null;
  _growArena(f, pages, grow, retry, heap, start, to, span);
  return f.finish(signature: _returnsReference);
}

void _growArena(
  WordBuilder f,
  PageServices pages,
  WordBlock grow,
  Edge resume,
  ValueId heap,
  ValueId start,
  ValueId after,
  (ValueId, ValueId, Edge)? reuse,
) {
  final failed = f.block(), grown = f.block();
  final needed = grow.chunks(grow.distance(start, after));
  grow.end = Branch(
    grow.add(SignedLessI64(grow.number(_reserve), needed)),
    failed.edge(),
    grown.edge(),
  );
  // A wide request may exhaust the reservation before it spends a
  // collection's budget. Give it a full walk before reporting exhaustion.
  if (reuse case (_, final collected, final collect)) {
    final stop = f.block();
    failed.add(StoreWord(heap, failed.number(0), .word, _threshold));
    failed.end = Branch(collected, stop.edge(), collect);
    _abort(stop, pages);
  } else {
    _abort(failed, pages);
  }
  final last = grown.add(AddI64(start, needed));
  grown.add(StoreWord(heap, last, .word, _end));
  if (reuse case (final base, _, _)) {
    grown.grant(heap, base);
    grown.charge(heap, base, last);
    grown.add(StoreWord(heap, last, .word, _scan));
  }
  grown.add(StoreWord(heap, last, .word, _limit));
  grown.end = Jump(resume);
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
  pair.add(StoreWord(at, pair.number(0), .word, -16));
  pair.add(StoreWord(at, pair.number(0), .word, -8));
  pair.end = Jump(test.edge([pair.offset(at, -16)]));
  done.end = Return(cursor);
}

/// Moves the cursor and limit to the first run of lines without marked
/// objects that starts at or after its argument, or to the heap's end when
/// there is none. Its argument is a line boundary, except that collecting
/// before every allocation passes a limit inside a line, which this rounds
/// up to the next.
LirFunction _hole({required bool everyAllocation}) {
  final f = WordBuilder(_nextHole);
  final entry = f.block(1);
  final heap = entry.add(DataAddress(heapState));
  final start = entry.add(LoadWord(heap, .word, _start));
  final end = entry.add(LoadWord(heap, .word, _end));
  final from = entry.parameters.single;
  final at = everyAllocation ? entry.offset(from, _lineBytes - 1) : from;
  final (b, cursor, limit) = _emptyRun(f, entry, start, end, at, extend: false);
  b.grant(heap, cursor);
  b.add(StoreWord(heap, limit, .word, _limit));
  b.end = Return(cursor);
  return f.finish();
}

(WordBlock, ValueId, ValueId) _emptyRun(
  WordBuilder f,
  WordBlock entry,
  ValueId start,
  ValueId end,
  ValueId at, {
  required bool extend,
}) {
  final lines = entry.offset(start, _marks - 8);
  final stop = entry.add(SubI64(lines, _line(entry, start, end)));
  final begin = entry.add(SubI64(lines, _line(entry, start, at)));
  // Beyond the arena the next byte is neither 0xff nor 0. Both scans
  // stop there, including when the entire last word matches.
  entry.add(StoreWord(stop, entry.number(1), .byte, 7));
  var b = entry;

  // The high byte covers the current line. Skip eight equal bytes at a
  // time and use the first different bit to finish a partial group.
  ValueId skip(ValueId first, {required bool occupied}) {
    final group = f.block(1), more = f.block(), last = f.block();
    b.end = Jump(group.edge([first]));
    final p = group.parameters.single;
    final word = group.add(LoadWord(p, .word));
    final bits = occupied ? group.add(SubI64(group.number(-1), word)) : word;
    group.end = Branch(bits, last.edge(), more.edge());
    more.end = Jump(group.edge([more.offset(p, -8)]));
    b = last;
    final n = b.add(UnsignedDivideI64(b.add(CountZerosI64(bits)), b.number(8)));
    return b.add(SubI64(p, n));
  }

  final first = skip(begin, occupied: true);
  final last = skip(first, occupied: false);
  b.add(StoreWord(stop, b.number(0), .byte, 7));
  ValueId position(ValueId mark) =>
      b.advance(start, b.distance(mark, lines), _lineBytes);
  final cursor = position(first);
  var limit = position(last);
  if (extend) {
    final inside = f.block(), done = f.block(1);
    b.end = Branch(
      b.add(SignedLessI64(limit, end)),
      inside.edge(),
      done.edge([limit]),
    );
    // No object crosses the preceding free line. The next occupied
    // line has a first header, so its empty prefix is free as well.
    final index = inside.add(
      UnsignedDivideI64(inside.distance(start, limit), inside.number(_granule)),
    );
    final mark = inside.add(AddI64(inside.offset(start, _marks), index));
    final word = inside.add(LoadWord(mark, .word));
    final bits = inside.add(CountZerosI64(word, trailing: true));
    final free = inside.add(UnsignedDivideI64(bits, inside.number(8)));
    inside.end = Jump(done.edge([inside.advance(limit, free, _granule)]));
    b = done;
    limit = done.parameters.single;
  }
  return (b, cursor, limit);
}

/// Adds a marked object, which a young collection does not visit, to the
/// remembered list once after a reference is stored into it.
LirFunction _remember() {
  final f = WordBuilder(rememberStore);
  final start = f.block(1), add = f.block(), done = f.block();
  final object = start.parameters.single;
  final heap = start.add(DataAddress(heapState));
  final barrier = writeBarrier(start.add, heap, object);
  start.end = Branch(barrier.needed, add.edge(), done.edge());
  barrier.record(add.add);
  add.end = Jump(done.edge());
  done.end = Return(done.number(0));
  return f.finish();
}

/// The mark check and the cold edge of a reference store. Small leaf
/// functions can keep the store and its barrier in the same frame.
({ValueId needed, void Function(ValueId Function(WordOp)) record}) writeBarrier(
  ValueId Function(WordOp) add,
  ValueId heap,
  ValueId object,
) {
  final base = add(LoadWord(heap, .word, _start));
  final granule = add(
    UnsignedDivideI64(add(SubI64(object, base)), add(ConstI64(_granule))),
  );
  final marks = add(AddI64(base, add(ConstI64(_marks))));
  final address = add(AddI64(marks, granule));
  final needed = add(EqualI64(add(LoadWord(address, .byte)), add(ConstI64(1))));
  return (
    needed: needed,
    record: (emit) {
      emit(StoreWord(address, emit(ConstI64(_remembered)), .byte));
      _push(emit, heap, object);
    },
  );
}

/// Pushes [object] on the work stack.
void _push(ValueId Function(WordOp) add, ValueId heap, ValueId object) {
  final top = add(LoadWord(heap, .word, _workTop));
  add(StoreWord(top, object, .word));
  add(StoreWord(heap, add(AddI64(top, add(ConstI64(8)))), .word, _workTop));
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
