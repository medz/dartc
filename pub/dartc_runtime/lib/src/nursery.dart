part of '../dartc_runtime.dart';

// New objects go into chunks that hold nothing else. A collection moves what
// lives there into the free spans around them, so most chunks are empty again
// at once. What a root names stays, and new objects go around it.

/// The words of the grant that is not in use: that for old objects while new
/// ones go into chunks, or the other way round.
const _aside = _externalLimit + 8;

/// How many chunks there are, and how many there were at first.
const _chunks = _aside + 8 * _grantWords, _armedChunks = _chunks + 8;

/// Not zero while no object may move, or while a new one may never do so.
const _still = _chunks + 16, _fixed = _chunks + 24;

/// The addresses of the chunks.
const _nookList = _fixed + 8;
const _nurseryEnd = _nookList + 8 * _mostNooks;

/// Large enough that few objects are at an end, and small enough that the free
/// spans of a small heap have room for some.
const _nookBits = 15, _nook = 1 << _nookBits;

/// The chunks take half of what may be allocated between two collections, and
/// at most what the cache next to a processor holds.
const _mostNooks = 1 << 7;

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

  /// Where the word for the chunk of an object is, less [_nookPlace].
  ValueId nook(ValueId start, ValueId address) => advance(
    offset(start, _work),
    shiftedRight(distance(start, address), _nookBits),
    4,
  );
}

List<LirFunction> _nurseryServices(PageServices pages, _Features features) => [
  _refillWide(),
  _walkService(pages),
  _exchangeGrants(),
  _renewGrant(),
  _moveObject(features),
  _keepSomeNooks(),
  _armNooks(),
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

  final place = stay.nook(stay.read(heap, _start), object);
  final pins = stay.add(LoadWord(place, .word32, _nookPlace));
  stay.add(StoreWord(place, stay.offset(pins, 1), .word32, _nookPlace));
  stay.end = Return(object);

  // This cannot collect, as nothing counts as spent.
  final to = copy.add(CallDirect(allocateObject, [copy.number(0), all]));
  final word = f.block(1), last = f.block();
  copy.end = Jump(word.edge([copy.number(0)]));
  final at = word.parameters.single, next = word.offset(at, 8);
  word.write(word.sum(to, at), 0, word.read(word.sum(object, at), 0));
  word.end = Branch(word.less(next, bytes), word.edge([next]), last.edge());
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
  b.end = Branch(
    b.add(OrI64(b.read(heap, _still), late)),
    leave.edge(),
    begin.edge(),
  );

  final budget = begin.read(heap, _budget);
  final wanted = begin.smaller(
    begin.add(AndI64(begin.shiftedRight(budget, 1), begin.number(-_nook))),
    begin.number(_mostNooks * _nook),
  );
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
  // Nothing is spent, so this cannot collect.
  last.write(heap, _spent, last.number(0));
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

/// Finds room for an object of so many bytes, or gives zero.
///
/// A span that is not wide stays unused until what lies beside it dies too. New
/// objects go into chunks, so only the few that live on have to find room there.
LirFunction _refillWide() {
  final f = WordBuilder(_reuse), entry = f.block(1);
  final n = entry.parameters.single;
  final heap = entry.add(DataAddress(heapState));
  final start = entry.read(heap, _start), end = entry.read(heap, _end);
  final cursor = entry.read(heap, _cursor), limit = entry.read(heap, _limit);
  // The ends of a span, where the object ends in it, and what to return.
  final grant = f.block(4), none = f.block();
  final [lo, hi, after, result] = grant.parameters;
  grant.renew(heap, lo, hi, cursor: after, rest: (cursor, limit));
  grant.end = Return(result);
  none.end = Return(none.number(0));

  final chunk = f.block(1), old = f.block();
  entry.end = Branch(
    entry.read(heap, _mode),
    chunk.edge([entry.read(heap, _spans)]),
    old.edge(),
  );
  // The objects are small. What is left of a span waits for the next collection.
  final span = chunk.parameters.single, some = f.block(), fits = f.block();
  chunk.end = Branch(span, some.edge(), none.edge());
  final following = some.read(span, 0), stop = some.read(span, 8);
  final first = some.sum(span, n);
  some.end = Branch(
    some.less(stop, first),
    chunk.edge([following]),
    fits.edge(),
  );
  fits.write(heap, _spans, following);
  fits.end = Jump(grant.edge([span, stop, first, span]));

  final miss = f.block(), found = f.block(2);
  final keep = f.block(), replace = f.block();
  final leave = f.block(), wide = f.block();
  // What may still be used before the next collection.
  final left = old.unspent(heap, start, end, cursor, limit);
  old.end = Branch(old.less(old.number(0), left), wide.edge(), miss.edge());
  final index = wide.offset(start, _reserve);
  _takeSpan(f, wide, heap, index, n, miss.edge(), found);

  // Small objects may break up a wide span. The rest of it goes back otherwise,
  // unless it is narrow. Then the larger of it and what is left of the grant
  // serves the next small objects.
  final [low, high] = found.parameters;
  final past = found.sum(low, n), wideSize = found.number(_wide);
  final rest = found.distance(past, high);
  final more = found.less(found.distance(cursor, limit), rest);
  found.end = Branch(
    found.add(
      SelectI64(found.less(rest, wideSize), more, found.less(n, wideSize)),
    ),
    replace.edge(),
    keep.edge(),
  );
  keep.charge(heap, low, past);
  keep.call(_keepSpan, [past, high]);
  keep.end = Return(low);
  final most = replace.larger(n, replace.add(AndI64(left, replace.number(-8))));
  final cut = replace.smaller(high, replace.sum(low, most));
  replace.call(_keepSpan, [cut, high]);
  replace.end = Jump(grant.edge([low, cut, past, low]));

  // Growth extends the grant, so that has to end where the arena does.
  miss.end = Branch(miss.add(EqualI64(limit, end)), none.edge(), leave.edge());
  leave.call(_keepSpan, [cursor, limit]);
  leave.end = Jump(grant.edge([end, end, end, leave.number(0)]));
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
