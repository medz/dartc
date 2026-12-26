part of '../dartc_runtime.dart';

// New objects go into chunks that hold nothing else. A collection moves what
// lives there into the free spans around them, so most chunks are empty again
// at once. What a root names stays, and new objects go around it.
//
// Where that would be in vain there are no chunks, and new objects go into all
// gaps as they do in a small program: if most of them live on for a while and
// then die, or if each collection reads more again than is new. A cache is both.

/// The words of the grant that is not in use: that for old objects while new
/// ones go into chunks, or the other way round.
const _aside = _externalLimit + 8;

/// How many chunks there are, and how many there were at first.
const _chunks = _aside + 8 * _grantWords, _armedChunks = _chunks + 8;

/// Not zero while no object may move, or while a new one may never do so.
const _still = _chunks + 16, _fixed = _chunks + 24;

/// Where the last mark of a collection ends. What follows was granted at once.
const _lastMark = _fixed + 8;

/// Not zero while new objects stay where they are, and what lived after the last
/// full collection and had been granted before it.
const _rests = _lastMark + 8, _lived = _rests + 8, _grantedThen = _lived + 8;

/// Not zero if much has died among what lives on.
const _sparse = _grantedThen + 8;

/// The free part of the gap that the moved objects fill, and the first of the
/// other gaps. They are too narrow for the index.
const _gap = _sparse + 8, _gapEnd = _gap + 8, _gaps = _gapEnd + 8;

/// What the last collection of chunks read again of objects that had their marks.
const _reread = _gaps + 8;

/// A larger object does not go into a gap.
const _mostInGap = 1 << 8;

/// The addresses of the chunks.
const _nookList = _reread + 8;
const _nurseryEnd = _nookList + 8 * _mostNooks;

/// Large enough that few objects are at an end, and small enough that the free
/// spans of a small heap have room for some.
const _nookBits = 15, _nook = 1 << _nookBits;

/// The chunks take half of what may be allocated between two collections, and
/// at most what the cache next to a processor holds, but more if each collection
/// reads a good part of that again.
const _mostNooks = 1 << 9, _nearNooks = 1 << 7;

/// A larger object is not worth a copy.
const _mostMoved = 1 << 13;

/// A chunk with more objects than this that stay becomes a part of the old
/// space, less one.
const _mostPins = 32;

/// After the index comes a word for each chunk of the reservation, which is zero
/// unless new objects go there, and else one more than the objects that stay.
const _nooks = _reserve + (1 << 14);
const _nookBytes = _reserve ~/ _nook * 4 + (1 << 16);

/// From the work stack back to those words, which takes no register.
const _nookPlace = _nooks - _work;

/// In the header of an object, whether its hash was taken. If it moved after
/// that, the byte before has the place of its former address in words.
const _hashPlace = 6, _hashed = 7;

/// Where a constant says that its address is the one for its hash.
const hashedPlace = _hashed;

const _exchange = Declaration(library: 'dartc:runtime', name: 'exchangeGrants');
const _renew = Declaration(library: 'dartc:runtime', name: 'renew');
const _move = Declaration(library: 'dartc:runtime', name: 'move');
const _keepNooks = Declaration(library: 'dartc:runtime', name: 'keepNooks');
const _arm = Declaration(library: 'dartc:runtime', name: 'arm');
const _keepGaps = Declaration(library: 'dartc:runtime', name: 'keepGaps');

/// As [allocateBytes] and [allocateUnset] for memory whose address others keep.
const allocateBuffer = Declaration(
  library: 'dartc:runtime',
  name: 'allocateBuffer',
);
const allocateUnsetBuffer = Declaration(
  library: 'dartc:runtime',
  name: 'allocateUnsetBuffer',
);

final _buffers = {
  allocateBytes: allocateBuffer,
  allocateUnset: allocateUnsetBuffer,
};

/// An allocation by [base] where nothing moves.
LirFunction _sameAs(Declaration id, Declaration base) {
  final f = WordBuilder(id), b = f.block(2);
  final result = CallDirect(
    base,
    b.parameters,
    collects: true,
    signature: _returnsReference,
  );
  b.end = Return(b.add(result));
  return f.finish(signature: _returnsReference);
}

/// Lets no object move until the same number is taken away again.
LirFunction _holdStill({required bool moves}) {
  final f = WordBuilder(holdObjects), b = f.block(1);
  if (moves) {
    final heap = b.add(DataAddress(heapState));
    b.write(heap, _still, b.sum(b.read(heap, _still), b.parameters.single));
  }
  b.end = Return(b.number(0));
  return f.finish();
}

extension on WordBlock {
  void exchange() => call(_exchange, [number(-1)]);

  /// Whether a collection of [chunks] bytes reads so much [again] that fewer
  /// and larger ones are better.
  ValueId vain(ValueId again, ValueId chunks) =>
      less(advance(chunks, chunks, 2), scaled(again, 4));

  /// Where the word for the chunk of an object is, less [_nookPlace].
  ValueId nook(ValueId start, ValueId address) => advance(
    offset(start, _work),
    shiftedRight(distance(start, address), _nookBits),
    4,
  );
}

List<LirFunction> _nurseryServices(PageServices pages, _Features features) => [
  _walkService(pages),
  _exchangeGrants(),
  _renewGrant(),
  _moveObject(features),
  _keepSomeNooks(),
  _armNooks(),
  _keepNarrowGaps(),
  _Settler(pages, features).build(),
  for (final MapEntry(key: base, value: id) in _buffers.entries)
    if (features.entries.contains(id)) _allocateFixed(id, base),
];

/// Puts the grant aside and goes on with the one that was, or with none if the
/// parameter is zero. It has all bits set otherwise.
LirFunction _exchangeGrants() {
  final f = WordBuilder(_exchange), b = f.block(1);
  final heap = b.add(DataAddress(heapState));
  final keep = b.parameters.single;
  for (var i = 0; i < _grantWords; i++) {
    final now = b.read(heap, _cursor + 8 * i);
    final other = b.read(heap, _aside + 8 * i);
    b.write(heap, _cursor + 8 * i, b.add(AndI64(other, keep)));
    b.write(heap, _aside + 8 * i, now);
  }
  final mode = b.read(heap, _mode);
  b.write(heap, _mode, b.add(XorI64(mode, b.number(_inChunks))));
  b.write(heap, _grant, b.offset(b.read(heap, _grant), 1));
  b.end = Return(b.number(0));
  return f.finish();
}

/// Finds room as [_reuse] does, for a small object in the chunks if there are
/// any.
LirFunction _renewGrant() {
  final f = WordBuilder(_renew), entry = f.block(1);
  final bytes = entry.parameters.single;
  final plain = f.block(), some = f.block(), turn = f.block();
  final ready = f.block(), young = f.block(), old = f.block();
  final done = f.block(1);
  final heap = entry.add(DataAddress(heapState));
  entry.end = Branch(entry.read(heap, _chunks), some.edge(), plain.edge());
  plain.end = Return(plain.call(_reuse, [bytes]));
  done.end = Return(done.parameters.single);

  final fixed = some.read(heap, _fixed);
  final fits = some.less(bytes, some.number(_mostMoved + 1));
  final small = some.add(SelectI64(fixed, some.number(0), fits));
  final inChunk = some.shiftedRight(some.read(heap, _mode), 40);
  some.end = Branch(some.distance(small, inChunk), turn.edge(), ready.edge());
  turn.exchange();
  turn.end = Jump(ready.edge());
  ready.end = Branch(small, young.edge(), old.edge());

  // Where nothing has been allocated since the last collection, another one
  // would not help. The objects that stay lie too close.
  final at = young.call(_reuse, [bytes]), full = f.block();
  final spent = young.read(heap, _spent);
  young.end = Branch(young.add(OrI64(at, spent)), done.edge([at]), full.edge());
  full.exchange();
  full.end = Jump(old.edge());

  final here = f.block(), elsewhere = f.block();
  final found = f.block(1), back = f.block();
  final cursor = old.read(heap, _cursor), after = old.sum(cursor, bytes);
  old.end = Branch(
    old.less(old.read(heap, _limit), after),
    elsewhere.edge(),
    here.edge(),
  );
  here.write(heap, _cursor, after);
  here.end = Jump(found.edge([cursor]));
  final other = elsewhere.call(_reuse, [bytes]);
  elsewhere.end = Branch(other, found.edge([other]), done.edge([other]));
  final result = found.parameters.single;
  found.end = Branch(fixed, done.edge([result]), back.edge());
  back.exchange();
  back.end = Return(result);
  return f.finish();
}

/// Allocates by [base] outside of the chunks.
LirFunction _allocateFixed(Declaration id, Declaration base) {
  final f = WordBuilder(id), entry = f.block(2);
  final turn = f.block(), make = f.block(), back = f.block();
  final done = f.block();
  final heap = entry.add(DataAddress(heapState));
  entry.write(heap, _fixed, entry.number(1));
  entry.end = Branch(entry.read(heap, _mode), turn.edge(), make.edge());
  turn.exchange();
  turn.end = Jump(make.edge());
  final result = make.add(
    CallDirect(
      base,
      entry.parameters,
      collects: true,
      signature: _returnsReference,
    ),
  );
  make.write(heap, _fixed, make.number(0));
  make.end = Branch(make.read(heap, _chunks), back.edge(), done.edge());
  back.exchange();
  back.end = Jump(done.edge());
  done.end = Return(result);
  return f.finish(signature: _returnsReference);
}

/// Gives an object in a chunk that has no mark yet another place, and tells the
/// reference at the first parameter. Gives zero if it had one already.
LirFunction _moveObject(_Features features) {
  final f = WordBuilder(_move), entry = f.block(2);
  final [slot, object] = entry.parameters;
  final forwarded = f.block(), fresh = f.block();
  entry.end = Branch(
    entry.add(
      EqualI64(entry.add(LoadWord(object, .byte, _color)), entry.number(255)),
    ),
    forwarded.edge(),
    fresh.edge(),
  );
  forwarded.write(slot, 0, forwarded.read(object, 8));
  forwarded.end = Return(forwarded.number(0));

  final heap = fresh.add(DataAddress(heapState));
  final layout = fresh.plan(object);
  final stride = fresh.add(
    LoadWord(
      fresh.details(layout, fresh.add(LoadWord(layout, .word32, 4))),
      .word32,
    ),
  );
  final bytes = fresh.alignedBytes(fresh.extent(layout, object, stride));
  final hashed = fresh.add(LoadWord(object, .byte, _hashed));
  final all = fresh.sum(bytes, fresh.scaled(hashed, 8));
  final stay = f.block(), copy = f.block();
  // The place of the former address has to fit in a byte.
  fresh.end = Branch(
    fresh.less(fresh.number(255 * 8), fresh.add(MulI64(hashed, bytes))),
    stay.edge(),
    copy.edge(),
  );

  final nook = stay.nook(stay.read(heap, _start), object);
  final pins = stay.add(LoadWord(nook, .word32, _nookPlace));
  stay.add(StoreWord(nook, stay.offset(pins, 1), .word32, _nookPlace));
  stay.end = Return(object);

  final (place, to) = _placeOutside(f, copy, heap, all);
  final word = f.block(1), last = f.block();
  place.end = Jump(word.edge([place.number(0)]));
  final at = word.parameters.single, then = word.offset(at, 8);
  word.write(word.sum(to, at), 0, word.read(word.sum(object, at), 0));
  word.end = Branch(word.less(then, bytes), word.edge([then]), last.edge());
  final note = f.block(), done = f.block();
  last.end = Branch(hashed, note.edge(), done.edge());
  note.write(note.sum(to, bytes), 0, object);
  note.add(StoreWord(to, note.shiftedRight(bytes, 3), .byte, _hashPlace));
  note.end = Jump(done.edge());
  done.write(object, 8, to);
  done.add(StoreWord(object, done.number(255), .byte, _color));
  done.write(slot, 0, to);
  done.end = Return(to);
  return f.finish();
}

/// Finds [bytes] in the old space for an object that moves, in a gap if it is
/// small and otherwise in a wide span.
(WordBlock, ValueId) _placeOutside(
  WordBuilder f,
  WordBlock b,
  ValueId heap,
  ValueId bytes,
) {
  final fill = f.block(2), more = f.block(), take = f.block();
  final next = f.block(), other = f.block(), place = f.block(1);
  b.end = Branch(
    b.less(bytes, b.number(_mostInGap)),
    fill.edge([b.read(heap, _gap), b.read(heap, _gapEnd)]),
    other.edge(),
  );
  final [gap, end] = fill.parameters;
  final after = fill.sum(gap, bytes);
  fill.end = Branch(fill.less(end, after), more.edge(), take.edge());
  take.write(heap, _gap, after);
  take.end = Jump(place.edge([gap]));
  final following = more.read(heap, _gaps);
  more.end = Branch(following, next.edge(), other.edge());
  final stop = next.read(following, 8);
  next.write(heap, _gaps, next.read(following, 0));
  next.write(heap, _gap, following);
  next.write(heap, _gapEnd, stop);
  next.end = Jump(fill.edge([following, stop]));
  // This cannot collect, as nothing counts as spent.
  final wide = other.add(CallDirect(allocateObject, [other.number(0), bytes]));
  other.end = Jump(place.edge([wide]));
  return (place, place.parameters.single);
}

/// Keeps the chunks in which at most as many objects stay as the parameter
/// tells, less one, and gives how many those are. New objects go into their free
/// spans.
LirFunction _keepSomeNooks() {
  final f = WordBuilder(_keepNooks), b = f.block(1);
  final most = b.parameters.single;
  final each = f.block(2), read = f.block(), done = f.block();
  final keep = f.block(), next = f.block();
  final heap = b.add(DataAddress(heapState));
  final start = b.read(heap, _start), count = b.read(heap, _chunks);
  b.end = Jump(each.edge([b.number(0), b.number(0)]));
  final [i, kept] = each.parameters;
  each.end = Branch(each.less(i, count), read.edge(), done.edge());
  final nook = read.read(read.advance(heap, i, 8), _nookList);
  final place = read.nook(start, nook);
  final keeps = read.less(read.add(LoadWord(place, .word32, _nookPlace)), most);
  read.add(StoreWord(place, keeps, .word32, _nookPlace));
  read.write(read.advance(heap, kept, 8), _nookList, nook);
  read.end = Branch(keeps, keep.edge(), next.edge());
  final end = keep.offset(nook, _nook);
  final last = keep.call(_walkSpans, [nook, end, keep.number(0)]);
  keep.call(_keepSpan, [last, end]);
  keep.end = Jump(next.edge());
  next.end = Jump(each.edge([next.offset(i, 1), next.sum(kept, keeps)]));
  done.write(heap, _chunks, kept);
  done.end = Return(kept);
  return f.finish();
}

/// Lists the gaps among the objects that just got their marks, if many of them
/// died. Objects that move fill them until the next search for spans.
LirFunction _keepNarrowGaps() {
  final f = WordBuilder(_keepGaps), b = f.block();
  final each = f.block(1), some = f.block(), done = f.block(1);
  final heap = b.add(DataAddress(heapState));
  b.write(heap, _gap, b.number(0));
  b.write(heap, _gapEnd, b.number(0));
  final cursor = b.read(heap, _cursor), limit = b.read(heap, _limit);
  final spent = b.read(heap, _spent);
  // Where all is spent, the search ends with the narrow spans.
  b.write(heap, _spent, b.number(_inChunks));
  b.end = Branch(
    b.read(heap, _sparse),
    each.edge([b.number(0)]),
    done.edge([b.number(0)]),
  );
  final first = each.parameters.single;
  final gap = each.call(_reuse, [each.number(_line)]);
  each.end = Branch(gap, some.edge(), done.edge([first]));
  some.write(gap, 0, first);
  some.write(gap, 8, some.read(heap, _limit));
  some.end = Jump(each.edge([gap]));
  done.write(heap, _gaps, done.parameters.single);
  done.grant(heap, cursor);
  done.write(heap, _limit, limit);
  done.write(heap, _spent, spent);
  done.end = Return(done.number(0));
  return f.finish();
}

/// How large the chunks are together, and whether it is better to have none.
(ValueId, ValueId) _chunkBytes(WordBlock b, ValueId heap) {
  final budget = b.read(heap, _budget), again = b.read(heap, _reread);
  final near = b.smaller(
    b.shiftedRight(budget, 1),
    b.number(_nearNooks * _nook),
  );
  final far = b.larger(near, b.scaled(again, 4));
  final most = b.smaller(budget, b.number(_mostNooks * _nook));
  final all = b.add(AndI64(b.smaller(far, most), b.number(-_nook)));
  return (all, b.vain(again, all));
}

/// Takes chunks out of the free spans that were just gathered, and lets the
/// arena grow for those that find none. New objects go there from now on.
LirFunction _armNooks() {
  final f = WordBuilder(_arm), b = f.block();
  final begin = f.block(), leave = f.block();
  leave.end = Return(leave.number(0));
  final heap = b.add(DataAddress(heapState));
  final start = b.read(heap, _start);
  // No chunk lies in the upper half of the reservation.
  final late = b.shiftedRight(b.distance(start, b.read(heap, _end)), 32);
  final (wanted, vain) = _chunkBytes(b, heap);
  final never = b.add(OrI64(b.read(heap, _still), late));
  final rests = b.add(OrI64(b.read(heap, _rests), vain));
  b.end = Branch(b.add(OrI64(never, rests)), leave.edge(), begin.edge());

  // What moves goes only into wide spans. Marks come and go meanwhile.
  begin.call(_keepGaps, []);
  begin.write(heap, _scan, begin.number(-1 >>> 1));
  final find = f.block(3), none = f.block(), last = f.block();
  final got = f.block(2), fill = f.block(2), next = f.block();
  final done = f.block();
  begin.end = Jump(find.edge([wanted, wanted, begin.number(0)]));
  final [left, size, count] = find.parameters;
  final room = find.call(_reuse, [find.offset(size, _nook)]);
  find.end = Branch(room, got.edge([room, size]), none.edge());
  final half = none.add(
    AndI64(none.shiftedRight(size, 1), none.number(-_nook)),
  );
  none.end = Branch(half, find.edge([left, half, count]), last.edge());
  // This cannot collect, as nothing counts as spent.
  last.write(heap, _spent, last.number(-_inChunks));
  final more = last.add(
    CallDirect(allocateObject, [last.number(0), last.offset(left, _nook)]),
  );
  last.end = Jump(got.edge([more, left]));

  final [at, bytes] = got.parameters;
  final from = got.sum(
    start,
    got.add(
      AndI64(
        got.offset(got.distance(start, at), _nook - 1),
        got.number(-_nook),
      ),
    ),
  );
  final to = got.sum(from, bytes);
  got.call(_keepSpan, [at, from]);
  got.call(_keepSpan, [to, got.offset(got.sum(at, bytes), _nook)]);
  got.end = Jump(fill.edge([from, count]));
  final [nook, i] = fill.parameters;
  fill.write(fill.advance(heap, i, 8), _nookList, nook);
  final after = fill.offset(nook, _nook), number = fill.offset(i, 1);
  fill.end = Branch(
    fill.less(after, to),
    fill.edge([after, number]),
    next.edge(),
  );
  final missing = next.distance(bytes, left);
  next.end = Branch(
    missing,
    find.edge([missing, next.smaller(size, missing), number]),
    done.edge(),
  );

  done.write(heap, _chunks, number);
  done.write(heap, _armedChunks, number);
  final cursor = done.read(heap, _cursor);
  done.write(heap, _spent, done.distance(cursor, done.read(heap, _limit)));
  done.write(heap, _added, done.number(-1 >>> 1));
  done.call(_exchange, [done.number(0)]);
  done.call(_keepNooks, [done.number(1)]);
  done.end = Jump(leave.edge());
  return f.finish();
}

/// [_walkFree] as a service, for the arena and for each chunk.
LirFunction _walkService(PageServices pages) {
  final f = WordBuilder(_walkSpans), b = f.block(3), done = f.block(1);
  final [from, end, gives] = b.parameters;
  final start = b.read(b.add(DataAddress(heapState)), _start);
  _walkFree(
    f,
    b,
    pages,
    start: start,
    from: from,
    end: end,
    gives: gives,
    done: done,
  );
  done.end = Return(done.parameters.single);
  return f.finish();
}

extension on _Collector {
  /// Returns to the grant for old objects. While nothing may move the chunks are
  /// a part of the old space.
  WordBlock _settleChunks(WordBlock b) {
    final turn = f.block(), test = f.block();
    final drop = f.block(), ready = f.block();
    full = b.read(heap, _mode);
    gone = b.read(heap, _spent);
    b.end = Branch(full, turn.edge(), test.edge());
    turn.exchange();
    turn.end = Jump(test.edge());
    test.end = Branch(test.read(heap, _still), drop.edge(), ready.edge());
    drop.call(_keepNooks, [drop.number(0)]);
    drop.end = Jump(ready.edge());
    chunks = ready.read(heap, _chunks);
    return ready;
  }

  /// While objects move, the search for room always goes on, and not in chunks.
  void _spend(WordBlock b) {
    final granted = b.read(heap, _granted), spent = b.read(heap, _spent);
    b.write(heap, _granted, b.sum(granted, b.add(SelectI64(full, gone, full))));
    b.write(
      heap,
      _spent,
      b.add(SelectI64(chunks, b.offset(spent, -_inChunks), spent)),
    );
    b.write(heap, _fixed, b.sum(b.read(heap, _fixed), chunks));
  }
}

/// The address that an object had when its hash was first asked for. No object
/// outside of the heap gets here without its note, as it may be read-only.
LirFunction _firstAddress({required bool moves}) {
  final f = WordBuilder(hashAddress), b = f.block(1);
  final object = b.parameters.single;
  if (!moves) {
    b.end = Return(object);
    return f.finish(signature: hashing);
  }
  final moved = f.block(), here = f.block();
  final place = b.add(LoadWord(object, .byte, _hashPlace));
  b.end = Branch(place, moved.edge(), here.edge());
  moved.end = Return(moved.read(moved.advance(object, place, 8), 0));
  final first = f.block(), done = f.block();
  here.end = Branch(
    here.add(LoadWord(object, .byte, _hashed)),
    done.edge(),
    first.edge(),
  );
  first.add(StoreWord(object, first.number(1), .byte, _hashed));
  first.end = Jump(done.edge());
  done.end = Return(object);
  return f.finish(signature: hashing);
}
