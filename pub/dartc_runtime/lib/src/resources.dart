part of '../dartc_runtime.dart';

const registerResource = (library: 'dartc:runtime', name: 'registerResource');
const accountExternal = (library: 'dartc:runtime', name: 'accountExternal');
const nextAttachment = (library: 'dartc:runtime', name: 'nextAttachment');
const runningFinalizer = (library: 'dartc:runtime', name: 'runningFinalizer');
const closeResourcesAtExit = (library: 'dartc:runtime', name: 'closeResources');

/// An attachment has at least eight words. Even if the entire heap were
/// attachments, a vector of references to them fits in a further eighth of
/// the address space. Only populated pages occupy physical memory.
const _pendingArea = _work + _reserve;
const _resourceArea = _pendingArea + _reserve ~/ 8;
const _pendingCount = 104, _resourceCount = 112;
const _calling = 120, _external = 128, _weakTop = 136;
const _releaseNative = (library: 'dartc:runtime', name: 'retire');

extension _Vector on WordBlock {
  void append(
    ValueId heap,
    ValueId start,
    int area,
    int count,
    ValueId object,
  ) {
    final n = add(LoadWord(heap, .word, count));
    add(StoreWord(advance(offset(start, area), n, 8), object, .word));
    add(StoreWord(heap, offset(n, 1), .word, count));
  }
}

LirFunction _watch() {
  final f = WordBuilder(registerResource);
  final entry = f.block(1);
  final heap = entry.add(DataAddress(heapState));
  final start = entry.add(LoadWord(heap, .word, _start));
  entry.append(
    heap,
    start,
    _resourceArea,
    _resourceCount,
    entry.parameters.single,
  );
  entry.end = Return(entry.number(0));
  return f.finish();
}

/// Dequeue for event delivery. Never execute Dart callbacks during a walk.
LirFunction _take() {
  final f = WordBuilder(nextAttachment);
  final entry = f.block(), pop = f.block(), empty = f.block();
  final heap = entry.add(DataAddress(heapState));
  final count = entry.add(LoadWord(heap, .word, _pendingCount));
  entry.end = Branch(count, pop.edge(), empty.edge());
  empty.end = Return(empty.number(0));
  final n = pop.offset(count, -1);
  pop.add(StoreWord(heap, n, .word, _pendingCount));
  final start = pop.add(LoadWord(heap, .word, _start));
  final item = pop.advance(pop.offset(start, _pendingArea), n, 8);
  pop.end = Return(pop.add(LoadReference(item)));
  return f.finish(signature: _returnsReference);
}

/// Native attachments outlive the Dart finalizer itself. Compact the active
/// set while retiring entries. Clear ownership before passing the token to C.
LirFunction _retireResources(HeapLayout layout) {
  final f = WordBuilder(_releaseNative);
  final entry = f.block(1), loop = f.block(2), inspect = f.block();
  final active = f.block(), keep = f.block(), release = f.block();
  final done = f.block();
  final [callback, token, charge] = layout.resources
      .map(heapFormat.offsetOf)
      .toList();
  final target = heapFormat.offsetOf(layout.deferred.first);
  final all = entry.parameters.single;
  final heap = entry.add(DataAddress(heapState));
  final start = entry.add(LoadWord(heap, .word, _start));
  final count = entry.add(LoadWord(heap, .word, _resourceCount));
  final vector = entry.offset(start, _resourceArea);
  final end = entry.advance(vector, count, 8);
  entry.end = Jump(loop.edge([vector, vector]));

  final [read, write] = loop.parameters;
  loop.end = Branch(
    loop.add(SignedLessI64(read, end)),
    inspect.edge(),
    done.edge(),
  );
  final e = inspect.add(LoadWord(read, .word));
  final next = inspect.offset(read, 8);
  final function = inspect.add(LoadWord(e, .word, callback));
  inspect.end = Branch(function, active.edge(), loop.edge([next, write]));
  final value = active.add(LoadWord(e, .word, target));
  final retain = active.add(SelectI64(all, active.number(0), value));
  active.end = Branch(retain, keep.edge(), release.edge());
  keep.add(StoreWord(write, e, .word));
  keep.end = Jump(loop.edge([next, keep.offset(write, 8)]));

  final zero = release.number(0);
  release.add(StoreWord(e, zero, .word, callback));
  final bytes = release.add(LoadWord(e, .word, charge));
  final total = release.add(LoadWord(heap, .word, _external));
  release.add(
    StoreWord(heap, release.add(SubI64(total, bytes)), .word, _external),
  );
  release.add(StoreWord(e, zero, .word, charge));
  release.add(StoreWord(heap, release.number(1), .word, _calling));
  release.add(CallAddress(function, [release.add(LoadWord(e, .word, token))]));
  release.add(StoreWord(heap, zero, .word, _calling));
  release.end = Jump(loop.edge([next, write]));

  final kept = done.add(
    UnsignedDivideI64(done.distance(vector, write), done.number(8)),
  );
  done.add(StoreWord(heap, kept, .word, _resourceCount));
  done.end = Return(done.number(0));
  return f.finish();
}

LirFunction _resourceCall(Declaration service, _Features features) {
  final f = WordBuilder(service);
  final entry = f.block(service == accountExternal ? 1 : 0);
  final heap = entry.add(DataAddress(heapState));
  if (service == runningFinalizer) {
    entry.end = Return(entry.add(LoadWord(heap, .word, _calling)));
  } else {
    if (service == accountExternal) {
      final delta = entry.parameters.single;
      final previous = entry.add(LoadWord(heap, .word, _external));
      entry.add(
        StoreWord(heap, entry.add(AddI64(previous, delta)), .word, _external),
      );
    } else if (features.native) {
      entry.add(CallDirect(_releaseNative, [entry.number(1)]));
    }
    entry.end = Return(entry.number(0));
  }
  return f.finish();
}

extension _Resources on _Collector {
  WordBlock _vector(int offset, int length, WordBlock next) {
    final entry = f.block(), loop = f.block(1), visit = f.block();
    final n = entry.add(LoadWord(heap, .word, length));
    final base = entry.offset(start, offset);
    final end = entry.advance(base, n, 8);
    entry.end = Jump(loop.edge([base]));
    final item = loop.parameters.single;
    loop.end = Branch(
      loop.add(SignedLessI64(item, end)),
      visit.edge(),
      next.edge(),
    );
    _visit(visit, item, loop.edge([visit.offset(item, 8)]));
    return entry;
  }

  WordBlock _rootVectors(WordBlock next) {
    if (features.native) next = _vector(_resourceArea, _resourceCount, next);
    if (features.dartEvents) next = _vector(_pendingArea, _pendingCount, next);
    return next;
  }
}
