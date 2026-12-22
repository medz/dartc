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
  releaseArray(releaseStorage, 1, .none),
  frameInfo(lookupFrame, 1),
  objectHash(hashAddress, 1),
  containsObject(inArena, 1),
  revealReference(wordOfReference, 1),
  restoreReference(referenceOfWord, 1, .reference),
  instanceBytes(sizeOfInstance, 1),
  edgeCount(numberOfPointers, 2),
  edgeOffset(pointerOffset, 2),
  weakOffset(deferredOffset, 2),
  selfContainedMessage(selfContained, 1),
  attachment(hasAttachment, 1),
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
  linuxMainStack,
  linuxOnlineFile,
  heapState,
};

/// Consume the selected functions, including any startup and library
/// helpers. Place all code once, then encode return PCs in the final layout.
({
  TextSection text,
  String? entry,
  Map<String, Uint8List> constants,
  Map<String, int> zeroFill,
})
assembleProgram(
  Target target,
  CompiledCode code, {
  required String anchor,
  String? entry,
  TextSection? prefix,
  ManagedHeap? heap,
  InitialGrant? grant,
  Map<String, int> isolated = const {},
  Set<String> privateFunctions = const {},
  SsaCodeContract? contract,
  bool hostLinked = false,
}) {
  final fragments = code.fragments;
  final place = (
    hosted: prefix != null,
    hostLinked: hostLinked,
    isolated: isolated,
  );
  // The frames of a prefix are not known here.
  final uses = prefix == null ? _frameUses(fragments) : null;
  final used = _requested(code, prefix);
  final stack = used.contains(linuxMainStack)
      ? linuxMainStackQuery(target)
      : null;
  final unwinding = _throws(fragments) ? UnwindTable(anchor) : null;
  final leaves = _appendServices(target, code, [
    ...?stack?.bodies,
    if (unwinding != null) _unwinding(target, anchor, fragments),
    if (heap != null)
      ...heap._services(target, used, anchor, uses, grant: grant),
  ], place);
  if (unwinding != null) fragments.add(_throwEntry(target));
  final wrapper = _startup(target, entry, fragments);
  late final frames = FrameTable(
    target.architecture == .arm64 ? 4 : 1,
    uses: uses,
  );
  final text = TextSection.assemble(
    fragments,
    prefix: prefix,
    frames: heap == null ? null : (anchor: anchor, add: frames.add),
    unwinding: unwinding?.output,
    leaves: leaves,
    privateFunctions: privateFunctions,
  );
  fragments.clear();
  final constants = {
    ...?stack?.data,
    if (used.contains(linuxOnlineFile)) linuxOnlineFile: linuxOnlinePath(),
    if (heap != null) ...heap._constants(text, frames),
    unwindEntries: ?unwinding?.finish(text.symbols, text.bytes.length),
  };
  final embedded = isolated.containsKey(heapState);
  bool names(String symbol) => text.relocations.any((r) => r.symbol == symbol);
  final state = embedded || names(heapState) ? heap!.bytes : 0;
  contract?._recordHeap(constants, state);
  return (
    text: text,
    entry: wrapper ?? entry,
    constants: constants,
    zeroFill: {
      if (!embedded && state != 0) heapState: state,
      if (wrapper != null) threadPool: threadPoolBytes,
      // A handler can outlive all that threw to it.
      if (names(caughtObject)) caughtObject: 8,
      if (names(_serviceSymbol(sharedWord))) _serviceSymbol(sharedWord): 16,
      ...transferStorage(text.relocations),
    },
  );
}

bool _throws(List<Fragment> fragments) {
  final entry = _serviceSymbol(throwObject);
  return fragments.any((f) => f.relocations.any((r) => r.symbol == entry));
}

LirFunction _unwinding(Target target, String anchor, List<Fragment> fragments) {
  final report = _serviceSymbol(uncaughtObject);
  return handlerSearch(
    _preservedBank(target),
    anchor,
    reports: fragments.any((f) => f.symbol == report),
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

/// Stack discovery and heap management also use the worker's syscall
/// leaves. Only include a shared leaf once in the entire image.
Set<String> _appendServices(
  Target target,
  CompiledCode code,
  List<LirFunction> functions,
  ({bool hosted, bool hostLinked, Map<String, int> isolated}) place,
) {
  final (:hosted, :hostLinked, :isolated) = place;
  final local = hosted && target.kernel == .linux ? <String>{} : null;
  final leaves = <String>{};
  for (final fn in functions) {
    if (hosted && _leaf(fn)) leaves.add(_serviceSymbol(fn.declaration));
    code.fragments.add(
      _compileService(
        target,
        fn,
        code.imports,
        _serviceSymbol,
        isolated: isolated,
        hostLinked: hostLinked,
        local: local,
      ),
    );
  }
  if (local != null && local.isNotEmpty) {
    final labels = {for (final fn in code.fragments) fn.symbol};
    local.removeWhere((name) => labels.contains(_localService(name)));
    code.fragments.addAll(_ownFunctions(target, local, isolated: true));
  }
  return leaves;
}

/// The runtime services that [code] and [prefix] name.
Set<String> _requested(CompiledCode code, TextSection? prefix) {
  final (:fragments, :imports) = code;
  final used = _requests.intersection(imports);
  for (final r in (prefix?.relocations ?? const <Relocation>[]).followedBy(
    fragments.expand((f) => f.relocations),
  )) {
    if (_requests.contains(r.symbol)) used.add(r.symbol);
  }
  return used;
}

bool _leaf(LirFunction fn) =>
    fn.blocks.every((b) => b.definitions.every((d) => d.$2 is! CallOp));

bool _verifiedHeap(List<LirFunction> functions, PageServices pages) {
  final signatures = {
    for (final fn in functions) fn.declaration: fn.parameters.length,
    pages.map: 6,
    ?pages.commit: 3,
    pages.abort: 0,
    (library: 'libc', name: 'memcpy'): 3,
    (library: 'libc', name: 'memset'): 3,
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
