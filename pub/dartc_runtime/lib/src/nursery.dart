part of '../dartc_runtime.dart';

// New objects go into chunks that hold nothing else. A collection moves what
// lives there into the free spans around them, so most chunks are empty again
// at once. What a root names stays, and new objects go around it.
//
// Where that would be in vain there are no chunks, and new objects go into all
// gaps as they do in a small program: if most of them live on for a while and
// then die, or if each collection reads more again than is new. A cache is both.

const _nurseryEnd = heapNooks + 8 * mostNooks;

/// Large enough that few objects are at an end, and small enough that the free
/// spans of a small heap have room for some.
const _nookBits = nookBits, _nook = 1 << _nookBits;

/// What `lib/dart/nursery.dart` and `lib/dart/chunks.dart` have.
const exchangeGrants = Declaration(
  library: 'dartc:runtime',
  name: 'exchangeGrants',
);
const renewGrant = Declaration(library: 'dartc:runtime', name: 'renew');
const moveObject = Declaration(library: 'dartc:runtime', name: 'move');
const keepNooks = Declaration(library: 'dartc:runtime', name: 'keepNooks');
const keepGaps = Declaration(library: 'dartc:runtime', name: 'keepGaps');

/// What `lib/dart/spans.dart` has.
const keepSpan = Declaration(library: 'dartc:runtime', name: 'keepSpan');
const refill = Declaration(library: 'dartc:runtime', name: 'refill');
const refillOld = Declaration(library: 'dartc:runtime', name: 'refillOld');
const walkSpans = Declaration(library: 'dartc:runtime', name: 'walkSpans');
const gatherSpans = Declaration(library: 'dartc:runtime', name: 'gatherSpans');
const armNooks = Declaration(library: 'dartc:runtime', name: 'armNooks');

/// What `lib/dart/marking.dart` has.
const _markAll = Declaration(library: 'dartc:runtime', name: 'markAll');

/// What `lib/dart/settling.dart` has.
const _settleHeap = Declaration(library: 'dartc:runtime', name: 'settle');

/// Those in the order in which each comes before what it calls, with how many
/// arguments they take.
final nurseryFunctions = {
  _markAll: 2,
  _settleHeap: 4,
  armNooks: 0,
  renewGrant: 1,
  moveObject: 2,
  keepNooks: 1,
  keepGaps: 0,
  exchangeGrants: 1,
  refill: 1,
  refillOld: 1,
  gatherSpans: 1,
  walkSpans: 3,
  keepSpan: 2,
};

/// What they call besides each other, by the names there.
final nurseryCalls = {
  'allocateRoom': (allocateObject, 2),
  'adviseSystem': (discardPages, 3),
  'extendHeap': (_extendHeap, 3),
  'emptyWork': (_emptyWork, 2),
};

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
    b.write(
      heap,
      heapStill,
      b.sum(b.read(heap, heapStill), b.parameters.single),
    );
  }
  b.end = Return(b.number(0));
  return f.finish();
}

extension on WordBlock {
  void exchange() => call(exchangeGrants, [number(-1)]);
}

List<LirFunction> _nurseryServices(PageServices pages, _Features features) => [
  for (final MapEntry(key: base, value: id) in _buffers.entries)
    if (features.entries.contains(id))
      _allocateFixed(id, base, features.plan.space),
];

/// Allocates by [base] outside of the chunks.
LirFunction _allocateFixed(Declaration id, Declaration base, HeapSpace space) {
  final f = WordBuilder(id), entry = f.block(2);
  final [length, tag] = entry.parameters;
  final (fits, bytes) = _arrayBytes(f, space, entry, length, 1);
  final young = f.block(), old = f.block();
  final turn = f.block(), make = f.block(), back = f.block();
  final done = f.block();
  fits.branch(fits.read(fits.data(heapState), heapMode), young, old);
  final cleared = base != allocateUnset;
  _makeAtOnce(f, young, old, tag, length, bytes, cleared: cleared, aside: true);
  final heap = old.data(heapState);
  old.write(heap, heapFixed, old.number(1));
  old.branch(old.read(heap, heapMode), turn, make);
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
  make.write(heap, heapFixed, make.number(0));
  make.branch(make.read(heap, heapChunks), back, done);
  back.exchange();
  back.jump(done);
  done.end = Return(result);
  return f.finish(signature: _returnsReference);
}

extension on _Collector {
  /// Returns to the grant for old objects. While nothing may move the chunks are
  /// a part of the old space.
  WordBlock _settleChunks(WordBlock b) {
    final turn = f.block(), test = f.block();
    final drop = f.block(), ready = f.block();
    full = b.read(heap, heapMode);
    gone = b.read(heap, heapSpent);
    b.branch(full, turn, test);
    turn.exchange();
    turn.jump(test);
    test.branch(test.read(heap, heapStill), drop, ready);
    drop.call(keepNooks, [drop.number(0)]);
    drop.jump(ready);
    chunks = ready.read(heap, heapChunks);
    return ready;
  }

  /// Ends the collection, or begins another one at once.
  void _settleMoved(WordBlock b, ValueId before, ValueId youngOnly) {
    final external = features.native ? b.read(heap, _external) : b.number(0);
    final young = b.call(_settleHeap, [before, external, youngOnly, full]);
    final done = f.block();
    b.branch(b.less(b.number(1), young), again, done);
    if (features.native) _limitExternal(done, done.read(heap, heapBudget));
    done.end = Return(young);
  }

  /// While objects move, the search for room always goes on, and not in chunks.
  void _spend(WordBlock b) {
    final granted = b.read(heap, _granted), spent = b.read(heap, heapSpent);
    b.write(heap, _granted, b.sum(granted, b.choose(full, gone, full)));
    b.write(
      heap,
      heapSpent,
      b.choose(chunks, b.offset(spent, -inChunks), spent),
    );
    b.write(heap, heapFixed, b.sum(b.read(heap, heapFixed), chunks));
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
  final place = b.load(object, .byte, hashPlace);
  b.branch(place, moved, here);
  moved.end = Return(moved.read(moved.advance(object, place, 8), 0));
  final first = f.block(), done = f.block();
  here.branch(here.load(object, .byte, hashedPlace), done, first);
  first.store(object, first.number(1), .byte, hashedPlace);
  first.jump(done);
  done.end = Return(object);
  return f.finish(signature: hashing);
}
