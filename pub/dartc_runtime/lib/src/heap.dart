part of '../dartc_runtime.dart';

/// Allocates an object from its class tag and size in bytes once the young
/// generation is full.
const allocateObject = (library: 'dartc:runtime', name: 'allocate');
const collectGarbage = (library: 'dartc:runtime', name: 'collect');

/// Called after a reference is stored into an object that may be old.
const rememberStore = (library: 'dartc:runtime', name: 'remember');

const _promoteObject = (library: 'dartc:runtime', name: 'promote');
const _growList = (library: 'dartc:runtime', name: 'grow');

/// The isolate's heap: the stack base, the young generation, the objects
/// remembered for it and the collector's work stack, then the old
/// generation's block count, the count that starts its next collection and
/// one record per object size.
const heapState = 'dartc.heap';

/// Per class tag, the object's words and the fields that hold references.
const heapLayouts = 'dartc.layouts';

/// Per return address of a call that can collect, the reference slots.
const heapSafepoints = 'dartc.safepoints';

/// The largest object, in words, that a block holds.
const maxObjectWords = 64;

const _young = 8, _bump = 16, _end = 24, _allocationLimit = 32;
const _promoted = 40;

/// Where the young generation's cursor and the limit it allocates below are
/// kept in [heapState].
const youngCursor = _bump, youngLimit = _allocationLimit;

/// Lists of objects: base, top and end words.
const _remembered = 48;
const _work = 72, _workTop = 80;
const _blocks = 96, _threshold = 104, _marking = 112;
const _classes = 120, _classBytes = 32;

/// The address space the young generation may grow into. It is reserved
/// once, so the young generation never moves.
const _youngReserve = 1 << 30;
const heapStateBytes = _classes + _classBytes * (maxObjectWords + 1);

/// Old blocks are mapped together and hold objects of one size after a
/// header that links the next block and records where its objects end. The
/// young generation starts as one block.
const _blockBytes = 1 << 16, _blockHeader = 16;

// A size class record: free list, bump cursor, bump limit, newest block.
const _free = 0, _cursor = 8, _limit = 16, _newest = 24;

/// Set in the header of an old object while a collection has marked it, and
/// of a young object that has been promoted, whose header then holds its new
/// address.
const _marked = -0x8000000000000000;

/// Set in the header of an old object on the remembered list.
const _rememberedBit = 1 << 62;

/// An object's size in words and the fields that hold references.
typedef HeapLayout = ({int words, List<int> references});

/// A header word and the fields. A free object needs its second word for the
/// free list.
int objectWords(int fields) => fields < 1 ? 2 : fields + 1;

/// The system calls that map and release pages, and that end the process.
typedef PageServices = ({
  Declaration map,
  Declaration unmap,
  Declaration abort,
  int anonymous,
});

/// The functions behind [allocateObject], [collectGarbage] and, when the
/// program [remembers], [rememberStore], and those they call. With
/// [everyAllocation] each allocation collects both generations first.
List<LirFunction> heapServices(
  PageServices pages, {
  required String anchor,
  required bool everyAllocation,
  required bool remembers,
}) => [
  _allocate(everyAllocation: everyAllocation),
  if (remembers) _remember(),
  _grow(pages),
  promote(pages),
  collect(pages, anchor: anchor, everyAllocation: everyAllocation),
];

/// Records the frame of the outermost Dart call, where stack walks stop, and
/// maps the young generation, so that its cursor always lies within it.
void startHeap(WordBlock block) {
  block.add(
    StoreWord(
      block.add(DataAddress(heapState)),
      block.add(FrameAddress()),
      .word,
    ),
  );
  block.add(CallDirect(collectGarbage, []));
}

const _returnsReference = CallSignature(returnsReference: true);

/// Collects, then takes the object from the emptied young generation, which
/// holds any object. Code allocates inline from [youngCursor] while it stays
/// below [youngLimit], and calls this when it would not. The code that
/// allocates writes every field. With [everyAllocation] the limit stays at
/// the cursor, so every allocation collects.
LirFunction _allocate({required bool everyAllocation}) {
  final f = WordBuilder(allocateObject);
  final start = f.block(2);
  final [tag, bytes] = start.parameters;
  start.add(CallDirect(collectGarbage, []));
  final heap = start.add(DataAddress(heapState));
  final cursor = start.add(LoadWord(heap, .word, _bump));
  final after = start.add(AddI64(cursor, bytes));
  start.add(StoreWord(heap, after, .word, _bump));
  if (everyAllocation) {
    start.add(StoreWord(heap, after, .word, _allocationLimit));
  }
  start.add(StoreWord(cursor, tag, .word));
  start.end = Return(cursor);
  return f.finish(signature: _returnsReference);
}

/// Adds an old object that now names a young one to the remembered list,
/// once.
LirFunction _remember() {
  final f = WordBuilder(rememberStore);
  final start = f.block(2), below = f.block(), inYoung = f.block();
  final outside = f.block(), old = f.block(), add = f.block();
  final done = f.block();
  final [object, value] = start.parameters;
  final heap = start.add(DataAddress(heapState));
  final young = start.add(LoadWord(heap, .word, _young));
  final end = start.add(LoadWord(heap, .word, _end));
  start.end = Branch(
    start.add(SignedLessI64(value, young)),
    done.edge(),
    below.edge(),
  );
  below.end = Branch(
    below.add(SignedLessI64(value, end)),
    inYoung.edge(),
    done.edge(),
  );
  inYoung.end = Branch(
    inYoung.add(SignedLessI64(object, young)),
    old.edge(),
    outside.edge(),
  );
  outside.end = Branch(
    outside.add(SignedLessI64(object, end)),
    done.edge(),
    old.edge(),
  );
  final header = old.add(LoadWord(object, .word));
  old.end = Branch(
    old.add(SignedLessI64(header, old.number(_rememberedBit))),
    add.edge(),
    done.edge(),
  );
  add.add(StoreWord(object, add.offset(header, _rememberedBit), .word));
  _push(f, add, heap, object, _remembered).end = Jump(done.edge());
  done.end = Return(done.number(0));
  return f.finish();
}

/// Pushes [value] onto the list at [field], ending [from], and gives the
/// block that follows. A full list grows first.
WordBlock _push(
  WordBuilder f,
  WordBlock from,
  ValueId heap,
  ValueId value,
  int field,
) {
  final push = f.block(1), grow = f.block(), next = f.block();
  final top = from.add(LoadWord(heap, .word, field + 8));
  final end = from.add(LoadWord(heap, .word, field + 16));
  from.end = Branch(
    from.add(SignedLessI64(top, end)),
    push.edge([top]),
    grow.edge(),
  );
  final list = grow.offset(heap, field);
  grow.end = Jump(
    push.edge([
      grow.add(CallDirect(_growList, [list])),
    ]),
  );
  final at = push.parameters.single;
  push.add(StoreWord(at, value, .word));
  push.add(StoreWord(heap, push.offset(at, 8), .word, field + 8));
  push.end = Jump(next.edge());
  return next;
}

/// Maps a list twice as long as the full one at [_growList]'s argument plus
/// a block, copies it, releases the old one, and gives the new top. A list
/// is its base, top and end.
LirFunction _grow(PageServices pages) {
  final f = WordBuilder(_growList);
  final grow = f.block(1), failed = f.block(), copy = f.block(1);
  final copied = f.block(), release = f.block(), unmap = f.block();
  final done = f.block();
  final list = grow.parameters.single;
  final base = grow.add(LoadWord(list, .word));
  final top = grow.add(LoadWord(list, .word, 8));
  final oldEnd = grow.add(LoadWord(list, .word, 16));
  final used = grow.add(SubI64(top, base));
  final bytes = grow.add(
    AddI64(grow.add(AddI64(used, used)), grow.number(_blockBytes)),
  );
  final mapped = _mapPages(grow, pages, bytes);
  grow.end = Branch(
    grow.add(EqualI64(mapped, grow.number(-1))),
    failed.edge(),
    copy.edge([grow.number(0)]),
  );
  _abort(failed, pages);
  final at = copy.parameters.single;
  copy.end = Branch(
    copy.add(SignedLessI64(at, used)),
    copied.edge(),
    release.edge(),
  );
  final word = copied.add(LoadWord(copied.add(AddI64(base, at)), .word));
  copied.add(StoreWord(copied.add(AddI64(mapped, at)), word, .word));
  copied.end = Jump(copy.edge([copied.offset(at, 8)]));
  release.end = Branch(base, unmap.edge(), done.edge());
  unmap.add(CallDirect(pages.unmap, [base, unmap.add(SubI64(oldEnd, base))]));
  unmap.end = Jump(done.edge());
  done.add(StoreWord(list, mapped, .word));
  done.add(StoreWord(list, done.add(AddI64(mapped, bytes)), .word, 16));
  final moved = done.add(AddI64(mapped, used));
  done.add(StoreWord(list, moved, .word, 8));
  done.end = Return(moved);
  return f.finish();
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
