part of '../dartc_runtime.dart';

/// Allocates an object from its class tag and size in bytes when the hole
/// at the cursor cannot hold it.
const allocateObject = (library: 'dartc:runtime', name: 'allocate');
const collectGarbage = (library: 'dartc:runtime', name: 'collect');

/// Called after a reference is stored into an object that may be old.
const rememberStore = (library: 'dartc:runtime', name: 'remember');

const _nextHole = (library: 'dartc:runtime', name: 'hole');

/// The isolate's heap: the stack base, where the heap starts, the cursor,
/// the limit, the count of collections, the cursor and limit the last
/// collection left, where the heap ends, the top of the work stack, the
/// bytes the running collection marked, the bytes marked until the last
/// collection, the bytes that start the next full collection and the bytes
/// a collection leaves free. It starts a page.
const heapState = 'dartc.heap';

/// Per class tag, the object's words and the fields that hold references.
const heapLayouts = 'dartc.layouts';

/// Per return address of a call that can collect, the reference slots.
const heapSafepoints = 'dartc.safepoints';

const _start = 8, _cursor = 16, _limit = 24, _epoch = 32, _fresh = 40;
const _end = 56;

/// Where the cursor, the limit it allocates below, the count of collections
/// and the cursor and limit the last collection left are kept in
/// [heapState]. Objects allocated since the last collection are young.
const youngCursor = _cursor, youngLimit = _limit, youngEpoch = _epoch;
const youngFresh = _fresh;

const _workTop = 64, _traced = 72, _old = 80, _threshold = 88;
const _budget = 96;
const heapStateBytes = 104;

/// The address space the heap may grow into, reserved once, so objects
/// never move. A byte per line after it, in reverse order, tells whether a
/// marked object lies in the line; a byte per granule after those tells
/// whether the object starting there is marked. The work stack follows.
/// Between collections it holds the remembered objects, which are old; a
/// collection pushes each object it marks once, so it never holds more
/// entries than the heap holds objects twice, each at least two words.
const _reserve = 1 << 30;
const _lineBytes = 128, _granule = 16;
const _marks = _reserve + _reserve ~/ _lineBytes;
const _work = _marks + _reserve ~/ _granule;
const _mapped = _work + _reserve;

/// The heap's first size.
const _chunk = 1 << 16;

/// The mark byte of an old object that is remembered.
const _remembered = 2;

/// The bytes of a header that hold the class tag, which dispatch reads. The
/// rest of the header word is the runtime's.
const classTagWidth = AccessWidth.word32;

/// An object's size in words and the fields that hold references.
typedef HeapLayout = ({int words, List<int> references});

/// A header word and the fields. Objects start at least a granule apart, so
/// each has its own mark. The header's low 32 bits hold the class tag.
int objectWords(int fields) => fields < 1 ? 2 : fields + 1;

/// The system calls that map pages and that end the process.
typedef PageServices = ({Declaration map, Declaration abort, int anonymous});

/// The functions behind [allocateObject], [collectGarbage] and, when the
/// program [remembers], [rememberStore], and those they call. With
/// [everyAllocation] each allocation collects the whole heap first.
List<LirFunction> heapServices(
  PageServices pages, {
  required String anchor,
  required bool everyAllocation,
  required bool remembers,
}) => [
  _allocate(pages, everyAllocation: everyAllocation),
  if (remembers) _remember(),
  _hole(everyAllocation: everyAllocation),
  collect(pages, anchor: anchor, everyAllocation: everyAllocation),
];

/// Records the frame of the outermost Dart call, where stack walks stop, and
/// maps the heap.
void startHeap(WordBlock block) {
  block.add(
    StoreWord(
      block.add(DataAddress(heapState, pageStart: true)),
      block.add(FrameAddress()),
      .word,
    ),
  );
  block.add(CallDirect(collectGarbage, []));
}

const _returnsReference = CallSignature(returnsReference: true);

/// The line of [address], counted from the heap's [start].
ValueId _line(WordBlock block, ValueId start, ValueId address) => block.add(
  UnsignedDivideI64(
    block.add(SubI64(address, start)),
    block.number(_lineBytes),
  ),
);

/// Takes the object at the cursor, moving to later holes while the current
/// one does not hold it. Code allocates inline from [youngCursor] while it
/// stays below [youngLimit], and calls this when it would not. When no hole
/// is left, this collects, which takes the first hole again, and when none
/// holds the object after collecting, the heap doubles. The code that
/// allocates writes every field. With [everyAllocation] it collects first
/// and the limit stays at the cursor.
LirFunction _allocate(PageServices pages, {required bool everyAllocation}) {
  final f = WordBuilder(allocateObject);
  final entry = f.block(2), attempt = f.block(1), short = f.block();
  final fits = f.block(), later = f.block(), exhausted = f.block();
  final again = f.block(), grow = f.block(), failed = f.block();
  final grown = f.block();
  final [tag, bytes] = entry.parameters;
  if (everyAllocation) entry.add(CallDirect(collectGarbage, []));
  final heap = entry.add(DataAddress(heapState, pageStart: true));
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
  fits.end = Return(cursor);

  final start = short.add(LoadWord(heap, .word, _start));
  final end = short.add(LoadWord(heap, .word, _end));
  short.end = Branch(
    short.add(SignedLessI64(limit, end)),
    later.edge(),
    exhausted.edge(),
  );
  later.add(CallDirect(_nextHole, [limit]));
  later.end = Jump(attempt.edge([collected]));
  exhausted.end = Branch(collected, grow.edge(), again.edge());
  again.add(CallDirect(collectGarbage, []));
  again.end = Jump(attempt.edge([again.number(1)]));
  final doubled = grow.add(AddI64(end, grow.add(SubI64(end, start))));
  grow.end = Branch(
    grow.add(SignedLessI64(grow.offset(start, _reserve), doubled)),
    failed.edge(),
    grown.edge(),
  );
  _abort(failed, pages);
  grown.add(StoreWord(heap, doubled, .word, _end));
  grown.add(CallDirect(_nextHole, [end]));
  grown.end = Jump(attempt.edge([collected]));
  return f.finish(signature: _returnsReference);
}

/// Moves the cursor and limit to the first run of lines without marked
/// objects that starts at or after its argument, or to the heap's end when
/// there is none. Its argument is a line boundary, except that collecting
/// before every allocation passes a limit inside a line, which this rounds
/// up to the next.
LirFunction _hole({required bool everyAllocation}) {
  final f = WordBuilder(_nextHole);
  final entry = f.block(1), scan = f.block(1), line = f.block();
  final run = f.block(1), open = f.block(), found = f.block(1);
  final heap = entry.add(DataAddress(heapState, pageStart: true));
  final start = entry.add(LoadWord(heap, .word, _start));
  final end = entry.add(LoadWord(heap, .word, _end));
  final lines = entry.offset(start, _marks - 1);
  final from = entry.parameters.single;
  entry.end = Jump(
    scan.edge([
      if (everyAllocation)
        entry.add(
          AddI64(
            start,
            entry.add(
              MulI64(
                _line(entry, start, entry.offset(from, _lineBytes - 1)),
                entry.number(_lineBytes),
              ),
            ),
          ),
        )
      else
        from,
    ]),
  );

  final at = scan.parameters.single;
  scan.end = Branch(
    scan.add(SignedLessI64(at, end)),
    line.edge(),
    found.edge([end]),
  );
  final next = line.offset(at, _lineBytes);
  line.end = Branch(
    line.add(LoadWord(line.add(SubI64(lines, _line(line, start, at))), .byte)),
    scan.edge([next]),
    run.edge([next]),
  );
  final past = run.parameters.single;
  run.end = Branch(
    run.add(SignedLessI64(past, end)),
    open.edge(),
    found.edge([past]),
  );
  open.end = Branch(
    open.add(
      LoadWord(open.add(SubI64(lines, _line(open, start, past))), .byte),
    ),
    found.edge([past]),
    run.edge([open.offset(past, _lineBytes)]),
  );
  final stop = found.parameters.single;
  found.add(
    StoreWord(
      heap,
      found.add(SelectI64(found.add(SignedLessI64(at, end)), at, end)),
      .word,
      _cursor,
    ),
  );
  found.add(StoreWord(heap, stop, .word, _limit));
  found.end = Return(found.number(0));
  return f.finish();
}

/// Adds a marked object, which a young collection does not visit, to the
/// remembered list once after a reference is stored into it.
LirFunction _remember() {
  final f = WordBuilder(rememberStore);
  final start = f.block(2), add = f.block(), done = f.block();
  final [object, _] = start.parameters;
  final heap = start.add(DataAddress(heapState, pageStart: true));
  final base = start.add(LoadWord(heap, .word, _start));
  final granule = start.add(
    UnsignedDivideI64(start.add(SubI64(object, base)), start.number(_granule)),
  );
  final address = start.add(AddI64(start.offset(base, _marks), granule));
  start.end = Branch(
    start.add(EqualI64(start.add(LoadWord(address, .byte)), start.number(1))),
    add.edge(),
    done.edge(),
  );
  add.add(StoreWord(address, add.number(_remembered), .byte));
  _push(add, heap, object);
  add.end = Jump(done.edge());
  done.end = Return(done.number(0));
  return f.finish();
}

/// Pushes [object] on the work stack.
void _push(WordBlock block, ValueId heap, ValueId object) {
  final top = block.add(LoadWord(heap, .word, _workTop));
  block.add(StoreWord(top, object, .word));
  block.add(StoreWord(heap, block.offset(top, 8), .word, _workTop));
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
