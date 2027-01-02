part of '../dartc_driver.dart';

/// All code in an image uses one tag table. Each instance of the
/// program needs its own writable storage. Closed commands can specialize
/// the frame reader to the roots in their machine code. A library's
/// [release] unmaps the heap when its image is unloaded.
final class _ManagedHeap(
  final Map<int, HeapLayout> classes, {
  final bool everyAllocation = false,
  final String? release,
  final HeapRoots roots = const HeapRoots(),
  final HeapSpace space = const HeapSpace(),
}) {
  late HeapPlan _plan = _planFor(null, const {}, overcommits: true);

  HeapPlan _planFor(
    FrameUses? frames,
    Set<Declaration> calls, {
    required bool overcommits,
    bool commitsOnUse = false,
    bool large = false,
  }) => HeapPlan(
    classes.values,
    everyAllocation: everyAllocation,
    roots: roots,
    frames: frames,
    counted:
        calls.contains(countCollections) || calls.contains(accountExternal),
    handsOn: calls.contains(dropHeap),
    overcommits: overcommits,
    commitsOnUse: commitsOnUse,
    large: large,
    space: space,
  );

  int get bytes => _plan.bytes;

  PageServices _pagesOf(Target target, Set<Declaration> calls) {
    final host = hostOf(target), isolated = calls.contains(dropHeap);
    final watches = release != null && !isolated && host != .windows;
    // Darwin registers the cleanup once, when the root isolate opens or,
    // in a library without workers, when its one heap first gets memory.
    return _pages(
      host,
      isCommand: release == null,
      hasIsolates: isolated,
      release: host == .darwin && !isolated ? release : null,
      watch: watches && calls.contains(registerResource) ? watchProcess : null,
    );
  }

  static Set<Declaration> _entries(Set<String> used) => {
    for (final service in heapServices.keys)
      if (used.contains(_serviceSymbol(service))) service,
  };

  Iterable<LirFunction> _services(
    Target target,
    Set<String> used,
    String anchor,
    FrameUses? frames, {
    InitialGrant? grant,
    FeatureSpace? modules,
    MarkingThreads? tracers,
    required Iterable<Fragment> program,
  }) {
    final calls = _entries(used);
    final pages = _pagesOf(target, calls);
    _plan = _planFor(
      frames,
      calls,
      overcommits: pages.commit == null,
      commitsOnUse: _commitsOnUse(target, program),
      large: _isLarge(program, tracers),
    );
    if (calls.isEmpty) return const [];
    final functions = _plan.services(
      pages,
      anchor: anchor,
      entries: calls,
      grant: grant,
      ownsCursor: !used.contains(heapState),
      modules: modules,
      threads: _plan.large ? tracers : null,
    );
    assert(_verifiedHeap(functions, pages));
    final bodies = {for (final f in functions) f.declaration: f};
    final work = calls.where(bodies.containsKey).toList();
    while (work.isNotEmpty) {
      final f = bodies[work.removeLast()]!;
      for (final b in f.blocks) {
        for (final (_, op) in b.definitions) {
          if (op is! CallDirect) continue;
          for (final id
              in nurseryFunctions.containsKey(op.target)
                  ? nurseryCalls.values.map((call) => call.$1)
                  : [op.target]) {
            if (bodies.containsKey(id) && calls.add(id)) work.add(id);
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
  for (final service in heapServices.keys) _serviceSymbol(service),
  for (final service in _writtenFunctions) _serviceSymbol(service),
  linuxOnlineFile,
  heapState,
};

/// The code of a program with where it starts, and what else it needs.
typedef _ProgramImage = ({
  TextSection text,
  String? entry,
  Map<String, Uint8List> constants,
  Map<String, int> zeroFill,
});

/// How much code a program has whose collections move new objects and share
/// their work unasked. What does that would add too much to a smaller one.
const _largeBytes = stressesCollector ? 0 : 1 << 17;

/// Whether the program with all the [fragments] is a large one, or gets what
/// those have because it was given a number of threads.
bool _isLarge(Iterable<Fragment> fragments, MarkingThreads? tracers) =>
    tracers?.most != null ||
    fragments.fold(0, (n, f) => n + f.code.length) >= _largeBytes;

/// Whether a program that calls the services [called] has a heap.
bool _hasHeap(Set<String> called) =>
    heapServices.keys.any((id) => called.contains(_serviceSymbol(id)));

/// Whether a handler of Windows commits the work stack of the heap in parts, as
/// they come into use.
bool _commitsOnUse(Target target, Iterable<Fragment> fragments) =>
    target.kernel == .windows &&
    fragments.any(
      (f) =>
          f.symbol == _serviceSymbol(stackExhausted) &&
          f.relocations.any((r) => r.symbol == _serviceSymbol(exhaustHeap)),
    );

/// Threads share the work of a large move in a program that has them for it.
String _mover(List<Fragment> fragments) {
  final shared = _serviceSymbol(moveMemory);
  final divides = fragments.any((f) => f.symbol == shared);
  return divides ? shared : _serviceSymbol(moveBytes);
}

/// What moves or fills few bytes in place of [service], if a program for
/// [target] has that from a library of the system.
String? _few(Target target, Declaration service, {required bool linked}) =>
    linked ||
        target.kernel == .linux ||
        target.architecture != .arm64 ||
        service != moveBytes && service != fillBytes
    ? null
    : 'few.${service.name}';

/// What [_few] names in [fragments]. More bytes go to [mover].
List<Fragment> _fewServices(Iterable<Fragment> fragments, String mover) => [
  for (final service in [moveBytes, fillBytes])
    if ('few.${service.name}' case final name
        when fragments.any((f) => f.relocations.any((r) => r.symbol == name)))
      fewBytesFor(
        name,
        service == moveBytes ? mover : _serviceSymbol(service),
        fill: service == fillBytes,
      ),
];

/// What exchanges a word, if only the threads of a collection do that.
List<Fragment> _exchange(Isa isa, List<Fragment> fragments) {
  final symbol = _serviceSymbol(compareExchange);
  final has = fragments.any((f) => f.symbol == symbol);
  final needs = fragments.any(
    (f) => f.relocations.any((r) => r.symbol == symbol),
  );
  return [if (needs && !has) isa.compareExchange(symbol)!];
}

/// Consume the selected functions, including any startup and library
/// helpers. Place all code once, then encode return PCs in the final layout.
_ProgramImage _assembleProgram(
  Target target,
  _CompiledCode code, {
  required String anchor,
  String? entry,
  _ManagedHeap? heap,
  InitialGrant? grant,
  Map<String, int> isolated = const {},
  Set<String> privateFunctions = const {},
  bool hostLinked = false,
  _Split? split,
  MarkingThreads? tracers,
  required List<Uint8List> runtime,
  Map<String, String> hosts = const {},
  bool quickly = false,
}) {
  final fragments = code.fragments, isa = isaOf(target);
  final all = fragments.followedBy(split?.functions ?? const []);
  final private = split?.onlyCalled(privateFunctions) ?? privateFunctions;
  final mover = _mover(fragments);
  String symbolOf(Declaration id) =>
      _few(target, id, linked: hostLinked) ??
      (id == moveBytes ? mover : _serviceSymbol(id));
  Fragment compiled(LirFunction service) => _compileService(
    target,
    service,
    code.imports,
    symbolOf,
    isolated: isolated,
    hostLinked: hostLinked,
  );
  final used = _requested(isa, all, code.imports, hosts);
  _addRuntime(code, runtime, used, symbolOf, hosts);
  final uses = quickly ? FrameUses.all() : _frameUses(all);
  final unwinding = _unwindingOf(target, anchor, all, isLarge: quickly);
  split?.assemble(private, heap == null ? null : uses, unwinding?.layout);
  final space = split?.space ?? (quickly ? _roomSpace : null);
  _addServices(code, runtime, symbolOf, unwinding, [
    ..._throwServices(unwinding, space, fragments).map(compiled),
    ..._throwEntries(target, all, unwinding, isolated, savesAll: quickly),
    if (heap != null)
      for (final service in heap._services(
        target,
        used,
        anchor,
        uses,
        grant: grant,
        modules: space,
        tracers: tracers,
        program: all,
      ))
        compiled(service),
  ], shares: tracers != null);
  fragments.addAll([..._ownServices(isa, used), ..._fewServices(all, mover)]);
  if (tracers != null) fragments.addAll(_exchange(isa, fragments));
  if (quickly) fragments.add(_roomCode);
  final wrapper = _startup(target, entry, fragments);
  final frames = FrameTable(isa.instructionBytes, uses: uses);
  final text = TextSection.assemble(
    fragments,
    frames: heap == null ? null : (anchor: anchor, add: frames.add),
    unwinding: unwinding?.output,
    privateFunctions: private,
    quickly: quickly,
  );
  fragments.clear();
  return (
    text: text,
    entry: wrapper ?? entry,
    constants: _programData(used, text, heap, frames, unwinding),
    zeroFill: _programStorage(
      target,
      [text, ...?split?.overlays.map((o) => o.code.text)],
      heap,
      isEmbedded: isolated.containsKey(heapState),
      hasWorkers: wrapper != null,
      isLibrary: hostLinked,
    ),
  );
}

/// The table for the throws of a program, if it has any.
UnwindTable? _unwindingOf(
  Target target,
  String anchor,
  Iterable<Fragment> all, {
  required bool isLarge,
}) => _throws(all) ? _unwindTable(target, anchor, all, isLarge: isLarge) : null;

/// The data that the code of a program reads, once its [text] is placed.
Map<String, Uint8List> _programData(
  Set<String> used,
  TextSection text,
  _ManagedHeap? heap,
  FrameTable frames,
  UnwindTable? unwinding,
) => {
  if (used.contains(linuxOnlineFile)) linuxOnlineFile: linuxOnlinePath(),
  if (heap != null) ...heap._constants(text, frames),
  // The room behind the code has a table of its own.
  unwindEntries: ?unwinding?.finish(
    text.symbols,
    text.symbols[_roomSymbol] ?? text.bytes.length,
  ),
};

/// The storage that the [parts] of a program need. An isolate has the state of
/// the heap [isEmbedded] in what is its own.
Map<String, int> _programStorage(
  Target target,
  List<TextSection> parts,
  _ManagedHeap? heap, {
  required bool isEmbedded,
  required bool hasWorkers,
  required bool isLibrary,
}) {
  bool names(String symbol) =>
      parts.any((part) => part.relocations.any((r) => r.symbol == symbol));
  return {
    if (!isEmbedded && names(heapState)) heapState: heap!.bytes,
    if (hasWorkers) threadPool: threadPoolBytes,
    // A handler can outlive all that threw to it.
    if (names(caughtObject)) caughtObject: 8,
    if (names(traceOwner)) traceOwner: 8,
    if (names(processEnds)) processEnds: 8,
    if (names(_serviceSymbol(sharedWord)))
      _serviceSymbol(sharedWord):
          (isLibrary && isEmbedded ? librarySharedWords : sharedWords) * 8,
    if (names(_serviceSymbol(waitPlaces)))
      _serviceSymbol(waitPlaces): waitPlaceBytes,
    for (final MapEntry(key: symbol, value: bytes) in isaOf(
      target,
    ).storage.entries)
      if (names(symbol)) symbol: bytes,
    ...transferStorage(parts.first.relocations),
    for (final part in parts)
      for (final Relocation(:symbol) in part.relocations)
        symbol: ?staticBytes(symbol),
  };
}

/// The runtime services that [fragments] and their [imports] name, and the one
/// that a loader calls at the end of a library with [hosts].
Set<String> _requested(
  Isa isa,
  Iterable<Fragment> fragments,
  Set<String> imports,
  Map<String, String> hosts,
) {
  final requests = {..._requests, ...isa.services.keys};
  return {
    ...requests.intersection(imports),
    if (hosts.isNotEmpty) _serviceSymbol(closeHosts),
    for (final fragment in fragments)
      for (final r in fragment.relocations)
        if (requests.contains(r.symbol)) r.symbol,
  };
}

bool _verifiedHeap(List<LirFunction> functions, PageServices pages) {
  final signatures = {
    for (final fn in functions) fn.declaration: fn.parameters.length,
    pages.map: 6,
    mapMemory: 1,
    ?pages.commit: 3,
    ?pages.discard: 3,
    pages.end: pages.status == null ? 0 : 1,
    const Declaration(library: 'libc', name: 'write'): 3,
    moveBytes: 3,
    fillBytes: 3,
    lookupFrame: 2,
    ...nurseryFunctions,
    ...tracingFunctions,
    Declaration(library: 'libc', name: 'munmap'): 2,
    retirePages: 2,
    ...threadImports(.linux),
    ...threadImports(.darwin),
    compareExchange: 3,
    releaseAtUnload: 1,
    watchProcess: 0,
  };
  for (final fn in functions) {
    verifyLir(fn, signatures);
  }
  return true;
}

/// The services of the instruction set that code has [used].
Iterable<Fragment> _ownServices(Isa isa, Set<String> used) => [
  for (final MapEntry(key: symbol, value: service) in isa.services.entries)
    if (used.contains(symbol)) service(),
];

void _addIsolates(
  _CompiledCode code,
  Set<String> called,
  Target target,
  Fragment Function(LirFunction) compile,
  IsolateLayout? isolates, {
  required LibraryIsolates? library,
  required bool watches,
}) {
  if (isolates != null) {
    final services = isolateServices(
      isolates,
      library: library,
      watches: watches,
      resources: called.contains(_serviceSymbol(closeResourcesAtExit)),
      ends: called.contains(_serviceSymbol(endIsolate)),
      symbol: _serviceSymbol,
    ).map(compile).toList();
    for (final service in services) {
      called.addAll(service.relocations.map((r) => r.symbol));
    }
    code.fragments.addAll(services);
  }
}

FrameUses _frameUses(Iterable<Fragment> functions) {
  final uses = FrameUses();
  for (final f in functions) {
    for (final p in f.safepoints) {
      uses.include(p.slots, p.registers, p.saved);
    }
  }
  return uses;
}
