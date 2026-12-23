part of '../dartc_driver.dart';

/// Managed results must remain visible to the collector across later calls.
enum HeapResult() {
  none,
  word,
  reference,
}

/// Word calls available to SDK intrinsics and selectors. A declaration
/// supplies both the symbol at a use and the definition selected at link.
enum HeapEntry(
  final Declaration declaration,
  final int words, [
  final HeapResult result = .word,
]) {
  reserve(allocateInitialized, 2, .reference),
  storage(allocateObject, 2, .reference),
  reserveUnset(allocateUnset, 2, .reference),
  reserveBytes(allocateBytes, 2, .reference),
  reserveReferences(allocateReferences, 2, .reference),
  clonePayload(copyPayload, 2, .reference),
  rememberOwner(rememberStore, 1, .none),
  growArray(growStorage, 6, .reference),
  releaseArray(releaseStorage, 1, .none),
  frameInfo(lookupFrame, 1),
  containsObject(inArena, 1),
  revealReference(wordOfReference, 1),
  restoreReference(referenceOfWord, 1, .reference),
  instanceBytes(sizeOfInstance, 1),
  edgeCount(numberOfPointers, 2),
  edgeOffset(pointerOffset, 2),
  watchNative(registerResource, 1, .none),
  chargeExternal(accountExternal, 1, .none),
  takeCollected(nextAttachment, 0, .reference),
  inFinalizer(runningFinalizer, 0),
  collectionCount(countCollections, 0),
  closeResources(closeResourcesAtExit, 0, .none),
  disposeArena(disposeHeap, 0, .none);

  String get symbol => _serviceSymbol(declaration);
}

/// All code in an image uses one tag table. Each instance of the
/// program needs its own writable storage. Closed commands can specialize
/// the frame reader to the roots in their machine code. A library's
/// [release] unmaps the heap when its image is unloaded.
final class ManagedHeap(
  final Map<int, HeapLayout> classes, {
  final bool everyAllocation = false,
  final String? release,
  final HeapRoots roots = const HeapRoots(),
}) {
  static const format = heapFormat;
  static const storage = heapState;
  static const bindings = bindingData;
  late HeapPlan _plan = _planFor(null, const {}, overcommits: true);

  HeapPlan _planFor(
    FrameUses? frames,
    Set<Declaration> calls, {
    required bool overcommits,
  }) => HeapPlan(
    classes.values,
    everyAllocation: everyAllocation,
    roots: roots,
    frames: frames,
    counted: calls.contains(countCollections),
    overcommits: overcommits,
  );

  int get bytes => _plan.bytes;

  PageServices _pagesOf(Target target) {
    final host = hostOf(target);
    // An image of the other systems has an entry for its end.
    return _pages(host, release: host == .darwin ? release : null);
  }

  static Set<Declaration> _entries(Set<String> used) => {
    for (final e in HeapEntry.values)
      if (used.contains(e.symbol)) e.declaration,
  };

  Iterable<LirFunction> _services(
    Target target,
    Set<String> used,
    String anchor,
    FrameUses? frames, {
    InitialGrant? grant,
    FeatureSpace? modules,
  }) {
    final calls = _entries(used);
    final pages = _pagesOf(target);
    _plan = _planFor(frames, calls, overcommits: pages.commit == null);
    if (calls.isEmpty) return const [];
    final functions = _plan.services(
      pages,
      anchor: anchor,
      instructionBytes: target.architecture == .arm64 ? 4 : 1,
      entries: calls,
      grant: grant,
      ownsCursor: !used.contains(heapState),
      modules: modules,
    );
    assert(_verifiedHeap(functions, pages));
    final bodies = {for (final f in functions) f.declaration: f};
    final work = calls.where(bodies.containsKey).toList();
    while (work.isNotEmpty) {
      final f = bodies[work.removeLast()]!;
      for (final b in f.blocks) {
        for (final (_, op) in b.definitions) {
          if (op case CallDirect(:final target)
              when bodies.containsKey(target) && calls.add(target)) {
            work.add(target);
          }
        }
      }
    }
    return functions.where((f) => calls.contains(f.declaration));
  }

  Map<String, Uint8List> _constants(TextSection text, FrameTable frames) => {
    if (text.relocations.any((r) => r.symbol == heapLayouts))
      heapLayouts: HeapLayout.encode(classes),
    if (text.relocations.any((r) => r.symbol == heapSafepoints))
      heapSafepoints: frames.finish(),
  };
}

final _requests = {
  for (final e in HeapEntry.values) e.symbol,
  linuxOnlineFile,
  x64.fusedProbeSymbol,
  heapState,
};

/// The code of a program with where it starts, and what else it needs.
typedef ProgramImage = ({
  TextSection text,
  String? entry,
  Map<String, Uint8List> constants,
  Map<String, int> zeroFill,
});

/// Consume the selected functions, including any startup and library
/// helpers. Place all code once, then encode return PCs in the final layout.
ProgramImage _assembleProgram(
  Target target,
  CompiledCode code, {
  required String anchor,
  String? entry,
  ManagedHeap? heap,
  InitialGrant? grant,
  Map<String, int> isolated = const {},
  Set<String> privateFunctions = const {},
  SsaCodeContract? contract,
  bool hostLinked = false,
  _Split? split,
}) {
  final fragments = code.fragments;
  final all = split == null ? fragments : [...fragments, ...split.functions];
  final private = split?.onlyCalled(privateFunctions) ?? privateFunctions;
  final uses = _frameUses(all), used = _requested(all, code.imports);
  final unwinding = _throws(all) ? UnwindTable(anchor) : null;
  split?.assemble(private, heap == null ? null : uses, unwinding != null);
  // Threads share the work of a large move in a program that has them for it.
  final mover = _serviceSymbol(moveMemory);
  final divides = fragments.any((f) => f.symbol == mover);
  for (final service in [
    if (unwinding != null) _unwinding(target, anchor, fragments, split),
    if (heap != null)
      ...heap._services(
        target,
        used,
        anchor,
        uses,
        grant: grant,
        modules: split?.space,
      ),
  ]) {
    fragments.add(
      _compileService(
        target,
        service,
        code.imports,
        (id) => divides && id == moveBytes ? mover : _serviceSymbol(id),
        isolated: isolated,
        hostLinked: hostLinked,
      ),
    );
  }
  if (unwinding != null) fragments.add(_throwEntry(target));
  if (used.contains(x64.fusedProbeSymbol)) fragments.add(x64.fusedProbe());
  final wrapper = _startup(target, entry, fragments);
  late final frames = FrameTable(
    target.architecture == .arm64 ? 4 : 1,
    uses: uses,
  );
  final text = TextSection.assemble(
    fragments,
    frames: heap == null ? null : (anchor: anchor, add: frames.add),
    unwinding: unwinding?.output,
    privateFunctions: private,
  );
  fragments.clear();
  final constants = {
    if (used.contains(linuxOnlineFile)) linuxOnlineFile: linuxOnlinePath(),
    if (heap != null) ...heap._constants(text, frames),
    unwindEntries: ?unwinding?.finish(text.symbols, text.bytes.length),
  };
  final storage = _programStorage(
    [text, ...?split?.overlays.map((o) => o.code.text)],
    heap,
    isEmbedded: isolated.containsKey(heapState),
    hasWorkers: wrapper != null,
  );
  contract?._recordHeap(constants, storage.heap);
  return (
    text: text,
    entry: wrapper ?? entry,
    constants: constants,
    zeroFill: storage.zeroFill,
  );
}

/// The bytes of the heap's state, and the storage that the [parts] of a program
/// need. An isolate has that state [isEmbedded] in what is its own.
({int heap, Map<String, int> zeroFill}) _programStorage(
  List<TextSection> parts,
  ManagedHeap? heap, {
  required bool isEmbedded,
  required bool hasWorkers,
}) {
  bool names(String symbol) =>
      parts.any((part) => part.relocations.any((r) => r.symbol == symbol));
  final state = isEmbedded || names(heapState) ? heap!.bytes : 0;
  return (
    heap: state,
    zeroFill: {
      if (!isEmbedded && state != 0) heapState: state,
      if (hasWorkers) threadPool: threadPoolBytes,
      // A handler can outlive all that threw to it.
      if (names(caughtObject)) caughtObject: 8,
      if (names(_serviceSymbol(sharedWord))) _serviceSymbol(sharedWord): 24,
      if (names(x64.fusedState)) x64.fusedState: 4,
      ...transferStorage(parts.first.relocations),
    },
  );
}

bool _throws(List<Fragment> fragments) {
  final entry = _serviceSymbol(throwObject);
  return fragments.any((f) => f.relocations.any((r) => r.symbol == entry));
}

LirFunction _unwinding(
  Target target,
  String anchor,
  List<Fragment> fragments,
  _Split? split,
) {
  final report = _serviceSymbol(uncaughtObject);
  return handlerSearch(
    _preservedBank(target),
    anchor,
    reports: fragments.any((f) => f.symbol == report),
    features: split?.space,
  );
}

PreservedBank _preservedBank(Target target) => switch (target.architecture) {
  .arm64 => arm64Bank,
  .x64 => x64AbiOf(target).bank,
};

Fragment _throwEntry(Target target) {
  final symbol = _serviceSymbol(throwObject);
  final search = _serviceSymbol(findHandler);
  return switch (target.architecture) {
    .arm64 => arm64Throw(symbol, search: search),
    .x64 => x64.x64Throw(symbol, search: search, abi: x64AbiOf(target)),
  };
}

/// The runtime services that [fragments] and their [imports] name.
Set<String> _requested(List<Fragment> fragments, Set<String> imports) => {
  ..._requests.intersection(imports),
  for (final fragment in fragments)
    for (final r in fragment.relocations)
      if (_requests.contains(r.symbol)) r.symbol,
};

bool _verifiedHeap(List<LirFunction> functions, PageServices pages) {
  final signatures = {
    for (final fn in functions) fn.declaration: fn.parameters.length,
    pages.map: 6,
    ?pages.commit: 3,
    pages.abort: 0,
    (library: 'libc', name: 'memcpy'): 3,
    moveBytes: 3,
    fillBytes: 3,
    (library: 'libc', name: 'munmap'): 2,
    releaseAtUnload: 1,
  };
  for (final fn in functions) {
    for (final entry in HeapEntry.values) {
      if (entry.declaration != fn.declaration) continue;
      if (entry.words != fn.parameters.length ||
          (entry.result == .reference) != fn.signature.returnsReference) {
        throw StateError('Wrong heap signature for ${entry.symbol}');
      }
    }
    verifyLir(fn, signatures);
  }
  return true;
}
