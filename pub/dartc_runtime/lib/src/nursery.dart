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

/// By how much the arena grew for chunks although it had enough free space.
const _grown = _reread + 8;

/// The addresses of the chunks.
const _nookList = _grown + 8;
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
    final heap = b.data(heapState);
    b.write(heap, _still, b.sum(b.read(heap, _still), b.parameters.single));
  }
  b.end = Return(b.number(0));
  return f.finish();
}

extension on WordBlock {
  void exchange() => call(_exchange, [number(-1)]);

  /// Counts only the grant in use as spent.
  void spendGrant(ValueId heap) =>
      write(heap, _spent, distance(read(heap, _cursor), read(heap, _limit)));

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
  final heap = b.data(heapState);
  final keep = b.parameters.single;
  for (var i = 0; i < _grantWords; i++) {
    final now = b.read(heap, _cursor + 8 * i);
    final other = b.read(heap, _aside + 8 * i);
    b.write(heap, _cursor + 8 * i, b.both(other, keep));
    b.write(heap, _aside + 8 * i, now);
  }
  final mode = b.read(heap, _mode);
  b.write(heap, _mode, b.differs(mode, b.number(_inChunks)));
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
  final heap = entry.data(heapState);
  entry.branch(entry.read(heap, _chunks), some, plain);
  plain.end = Return(plain.call(_reuse, [bytes]));
  done.end = Return(done.parameters.single);

  final fixed = some.read(heap, _fixed);
  final fits = some.less(bytes, some.number(_mostMoved + 1));
  final small = some.choose(fixed, some.number(0), fits);
  final inChunk = some.shiftedRight(some.read(heap, _mode), 40);
  some.branch(some.distance(small, inChunk), turn, ready);
  turn.exchange();
  turn.jump(ready);
  ready.branch(small, young, old);

  // Where nothing has been allocated since the last collection, another one
  // would not help. The objects that stay lie too close.
  final at = young.call(_reuse, [bytes]), full = f.block();
  final spent = young.read(heap, _spent);
  young.fork(young.either(at, spent), done.edge([at]), full.edge());
  full.exchange();
  full.jump(old);

  final here = f.block(), elsewhere = f.block();
  final found = f.block(1), back = f.block();
  final cursor = old.read(heap, _cursor), after = old.sum(cursor, bytes);
  old.branch(old.less(old.read(heap, _limit), after), elsewhere, here);
  here.write(heap, _cursor, after);
  here.jump(found, [cursor]);
  final other = elsewhere.call(_reuse, [bytes]);
  elsewhere.fork(other, found.edge([other]), done.edge([other]));
  final result = found.parameters.single;
  found.fork(fixed, done.edge([result]), back.edge());
  back.exchange();
  back.end = Return(result);
  return f.finish();
}

/// Allocates by [base] outside of the chunks.
LirFunction _allocateFixed(Declaration id, Declaration base) {
  final f = WordBuilder(id), entry = f.block(2);
  final [length, tag] = entry.parameters;
  final (fits, bytes) = _arrayBytes(f, entry, length, 1);
  final young = f.block(), old = f.block();
  final turn = f.block(), make = f.block(), back = f.block();
  final done = f.block();
  fits.branch(fits.read(fits.data(heapState), _mode), young, old);
  final cleared = base != allocateUnset;
  _makeAtOnce(f, young, old, tag, length, bytes, cleared: cleared, aside: true);
  final heap = old.data(heapState);
  old.write(heap, _fixed, old.number(1));
  old.branch(old.read(heap, _mode), turn, make);
  turn.exchange();
  turn.jump(make);
  final result = make.add(
    CallDirect(
      base,
      entry.parameters,
      collects: true,
      signature: _returnsReference,
    ),
  );
  make.write(heap, _fixed, make.number(0));
  make.branch(make.read(heap, _chunks), back, done);
  back.exchange();
  back.jump(done);
  done.end = Return(result);
  return f.finish(signature: _returnsReference);
}

/// Gives an object in a chunk that has no mark yet another place, and tells the
/// reference at the first parameter. Gives zero if it had one already.
LirFunction _moveObject(_Features features) {
  final f = WordBuilder(_move), entry = f.block(2);
  final [slot, object] = entry.parameters;
  final forwarded = f.block(), fresh = f.block();
  entry.branch(
    entry.equal(entry.load(object, .byte, _color), entry.number(255)),
    forwarded,
    fresh,
  );
  forwarded.write(slot, 0, forwarded.read(object, 8));
  forwarded.end = Return(forwarded.number(0));

  final heap = fresh.data(heapState);
  final layout = fresh.plan(object);
  final stride = fresh.load(
    fresh.details(layout, fresh.load(layout, .word32, 4)),
    .word32,
  );
  final bytes = fresh.alignedBytes(fresh.extent(layout, object, stride));
  final hashed = fresh.load(object, .byte, _hashed);
  final all = fresh.sum(bytes, fresh.scaled(hashed, 8));
  final stay = f.block(), copy = f.block();
  // The place of the former address has to fit in a byte.
  fresh.branch(
    fresh.less(fresh.number(255 * 8), fresh.times(hashed, bytes)),
    stay,
    copy,
  );

  final nook = stay.nook(stay.read(heap, _start), object);
  final pins = stay.load(nook, .word32, _nookPlace);
  stay.store(nook, stay.offset(pins, 1), .word32, _nookPlace);
  stay.end = Return(object);

  final (place, to) = _placeOutside(f, copy, heap, all);
  final word = f.block(1), last = f.block();
  place.jump(word, [place.number(0)]);
  final at = word.parameters.single, then = word.offset(at, 8);
  word.write(word.sum(to, at), 0, word.read(word.sum(object, at), 0));
  word.fork(word.less(then, bytes), word.edge([then]), last.edge());
  final note = f.block(), done = f.block();
  last.branch(hashed, note, done);
  note.write(note.sum(to, bytes), 0, object);
  note.store(to, note.shiftedRight(bytes, 3), .byte, _hashPlace);
  note.jump(done);
  final end = stressesCollector
      ? _spoil(f, done, done.offset(object, 8), done.sum(object, bytes))
      : done;
  end.write(object, 8, to);
  end.store(object, end.number(255), .byte, _color);
  end.write(slot, 0, to);
  end.end = Return(to);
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
  b.fork(
    b.less(bytes, b.number(_mostInGap)),
    fill.edge([b.read(heap, _gap), b.read(heap, _gapEnd)]),
    other.edge(),
  );
  final [gap, end] = fill.parameters;
  final after = fill.sum(gap, bytes);
  fill.branch(fill.less(end, after), more, take);
  take.write(heap, _gap, after);
  take.jump(place, [gap]);
  final following = more.read(heap, _gaps);
  more.branch(following, next, other);
  final stop = next.read(following, 8);
  next.write(heap, _gaps, next.read(following, 0));
  next.write(heap, _gap, following);
  next.write(heap, _gapEnd, stop);
  next.jump(fill, [following, stop]);
  // This cannot collect, as nothing counts as spent.
  final wide = other.call(allocateObject, [bytes, other.number(0)]);
  other.jump(place, [wide]);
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
  final heap = b.data(heapState);
  final start = b.read(heap, _start), count = b.read(heap, _chunks);
  b.jump(each, [b.number(0), b.number(0)]);
  final [i, kept] = each.parameters;
  each.branch(each.less(i, count), read, done);
  final nook = read.read(read.advance(heap, i, 8), _nookList);
  final place = read.nook(start, nook);
  final keeps = read.less(read.load(place, .word32, _nookPlace), most);
  read.store(place, keeps, .word32, _nookPlace);
  read.write(read.advance(heap, kept, 8), _nookList, nook);
  read.branch(keeps, keep, next);
  final end = keep.offset(nook, _nook);
  final last = keep.call(_walkSpans, [nook, end, keep.number(0)]);
  keep.call(_keepSpan, [last, end]);
  keep.jump(next);
  next.jump(each, [next.offset(i, 1), next.sum(kept, keeps)]);
  done.write(heap, _chunks, kept);
  done.end = Return(kept);
  return f.finish();
}

/// Lists the gaps among the objects that just got their marks, if many of them
/// died. Objects that move fill them until the next search for spans.
LirFunction _keepNarrowGaps() {
  final f = WordBuilder(_keepGaps), b = f.block();
  final each = f.block(1), some = f.block(), done = f.block(1);
  final heap = b.data(heapState);
  b.write(heap, _gap, b.number(0));
  b.write(heap, _gapEnd, b.number(0));
  final cursor = b.read(heap, _cursor), limit = b.read(heap, _limit);
  final spent = b.read(heap, _spent);
  // Where all is spent, the search ends with the narrow spans.
  b.write(heap, _spent, b.number(_inChunks));
  b.fork(
    b.read(heap, _sparse),
    each.edge([b.number(0)]),
    done.edge([b.number(0)]),
  );
  final first = each.parameters.single;
  final gap = each.call(_reuse, [each.number(_line)]);
  each.fork(gap, some.edge(), done.edge([first]));
  some.write(gap, 0, first);
  some.write(gap, 8, some.read(heap, _limit));
  some.jump(each, [gap]);
  done.write(heap, _gaps, done.parameters.single);
  done.grant(heap, cursor);
  done.write(heap, _limit, limit);
  done.write(heap, _spent, spent);
  done.end = Return(done.number(0));
  return f.finish();
}

/// [_walkFree] as a service, for the arena and for each chunk.
LirFunction _walkService(PageServices pages) {
  final f = WordBuilder(_walkSpans), b = f.block(3), done = f.block(1);
  final [from, end, gives] = b.parameters;
  final start = b.read(b.data(heapState), _start);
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
    b.branch(full, turn, test);
    turn.exchange();
    turn.jump(test);
    test.branch(test.read(heap, _still), drop, ready);
    drop.call(_keepNooks, [drop.number(0)]);
    drop.jump(ready);
    chunks = ready.read(heap, _chunks);
    return ready;
  }

  /// While objects move, the search for room always goes on, and not in chunks.
  void _spend(WordBlock b) {
    final granted = b.read(heap, _granted), spent = b.read(heap, _spent);
    b.write(heap, _granted, b.sum(granted, b.choose(full, gone, full)));
    b.write(heap, _spent, b.choose(chunks, b.offset(spent, -_inChunks), spent));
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
  final place = b.load(object, .byte, _hashPlace);
  b.branch(place, moved, here);
  moved.end = Return(moved.read(moved.advance(object, place, 8), 0));
  final first = f.block(), done = f.block();
  here.branch(here.load(object, .byte, _hashed), done, first);
  first.store(object, first.number(1), .byte, _hashed);
  first.jump(done);
  done.end = Return(object);
  return f.finish(signature: hashing);
}
