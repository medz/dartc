part of '../dartc_driver.dart';

/// Word calls available to SDK intrinsics and selectors. A declaration
/// supplies both the symbol at a use and the definition selected at link.
enum HeapEntry(
  final Declaration declaration,
  final int words, {
  final bool returnsWord = true,
  final bool returnsReference = false,
}) {
  reserve(allocateObject, 2, returnsReference: true),
  clonePayload(copyPayload, 2, returnsReference: true),
  rememberOwner(rememberStore, 1, returnsWord: false),
  frameInfo(lookupFrame, 1),
  objectHash(hashAddress, 1),
  containsObject(inArena, 1),
  instanceBytes(sizeOfInstance, 1),
  strongCount(numberOfPointers, 1),
  strongOffset(pointerOffset, 2),
  weakOffset(deferredOffset, 2),
  hasInlineBytes(hasBytePayload, 1),
  watchNative(registerResource, 1, returnsWord: false),
  chargeExternal(accountExternal, 1, returnsWord: false),
  takeCollected(nextAttachment, 0, returnsReference: true),
  inFinalizer(runningFinalizer, 0),
  closeResources(closeResourcesAtExit, 0, returnsWord: false),
  disposeArena(disposeHeap, 0, returnsWord: false);

  String get symbol => _serviceSymbol(declaration);

  static final _fixed = {
    for (final MapEntry(:key, :value) in fixedAllocations.entries)
      key: (
        symbol: _serviceSymbol(value),
        declaration: value,
        words: 1,
        returnsWord: true,
        returnsReference: true,
      ),
  };
  static final entries = [
    for (final e in values)
      (
        symbol: e.symbol,
        declaration: e.declaration,
        words: e.words,
        returnsWord: e.returnsWord,
        returnsReference: e.returnsReference,
      ),
    ..._fixed.values,
  ];

  static ({String symbol, int words}) allocation(
    int fixed, {
    required int? length,
    required bool references,
  }) {
    final bytes = length == null
        ? null
        : heapFormat.instanceBytes(fixed, length, references: references);
    final entry = _fixed[bytes] ?? entries[reserve.index];
    return (symbol: entry.symbol, words: entry.words);
  }
}

/// A single heap per isolate, including the roots held by the SDK.
final class ManagedHeap._({
  required String globals,
  required int first,
  required int count,
  required String? suspended,
  required final bool collectsAlways,
}) {
  final HeapRoots roots = HeapRoots(
    globals: globals,
    untyped: true,
    first: first,
    count: count,
    suspended: suspended,
  );

  final classes = <int, HeapLayout>{};
  static const format = heapFormat;
  static const storage = heapState;
  static const bytes = heapStateBytes;
  static final _services = {for (final e in HeapEntry.entries) e.symbol};

  static ManagedHeap? forCalls(
    Iterable<String> calls,
    void Function(ManagedHeap) describe, {
    required String globals,
    required int first,
    required int count,
    required String? suspended,
    required bool collectsAlways,
    required bool sharedClasses,
  }) {
    if (!sharedClasses && !calls.any(_services.contains)) {
      return null;
    }
    final heap = ManagedHeap._(
      globals: globals,
      first: first,
      count: count,
      suspended: suspended,
      collectsAlways: collectsAlways,
    );
    describe(heap);
    return heap;
  }

  void describeClass(
    int tag,
    int fields,
    List<int> references, {
    required int stride,
    required List<int> deferred,
    required List<int> resources,
  }) {
    classes[tag] = HeapLayout(
      fields,
      references,
      stride: stride,
      deferred: deferred,
      resources: resources,
    );
  }
}

/// Select the required services after the final call graph is known. The
/// addresses used by the collector include the complete prefix and all
/// fragments, after the instruction selectors have relaxed branch widths.
final class ProgramAssembly(final Target target) {
  final _points = <Safepoint>[];

  void safepoint(
    int offset,
    List<int> slots, {
    List<int> registers = const [],
    Map<int, int> saved = const {},
  }) {
    _points.add(Safepoint(offset, slots, registers: registers, saved: saved));
  }

  NativeObject finish(
    TextSection prefix, {
    required int Function(int)? finalOffset,
    required Set<String> imports,
    required Map<String, Uint8List> constants,
    required Map<String, List<String>> tables,
    required Map<String, DataFragment> objects,
    required Map<String, int> isolated,
    required Map<String, String> exports,
    required String anchor,
    required String? buildId,
    ManagedHeap? heap,
    BridgeCompiler? compiler,
    SsaCodeContract? contract,
    void Function(int)? onBodies,
  }) {
    final bridge = compiler?.compile(
      imports,
      everyAllocation: heap?.collectsAlways ?? false,
      isolated: isolated,
      contract: contract,
    );
    final fragments = [...?bridge?.fragments];
    onBodies?.call(fragments.length);
    imports.addAll(bridge?.imports ?? const {});
    final used = {
      ...imports,
      for (final f in fragments)
        for (final r in f.relocations) r.symbol,
    };
    final services = _managedServices(target, heap, used, anchor);
    String symbol(Declaration id) {
      if (id.library == 'libc') imports.add(id.name);
      return _serviceSymbol(id);
    }

    final leaves = <String>{};
    for (final fn in services) {
      final name = symbol(fn.declaration);
      if (_leaf(fn)) leaves.add(name);
      fragments.add(
        _compileFunction(target, fn, name, symbol, isolated: isolated),
      );
    }
    final text = TextSection.assemble(
      fragments,
      prefix: prefix.withSafepoints(
        finalOffset == null
            ? _points
            : [for (final p in _points) p.at(finalOffset(p.offset))],
        leaves: leaves,
      ),
    );
    final needed = {for (final r in text.relocations) r.symbol};
    if (needed.contains(heapLayouts)) {
      constants[heapLayouts] = HeapLayout.encode(heap!.classes);
    }
    if (needed.contains(heapSafepoints)) {
      constants[heapSafepoints] = _safepointTable(
        text,
        target,
        text.symbols[anchor]!,
      );
    }
    return NativeObject(
      text,
      externals: imports,
      constants: constants,
      tables: tables,
      objects: objects,
      buildIdSymbol: buildId,
      textSymbol: anchor,
      exports: exports,
    );
  }
}

bool _leaf(LirFunction fn) => fn.blocks.every(
  (b) =>
      b.definitions.every((d) => d.$2 is! CallDirect && d.$2 is! CallAddress),
);

Iterable<LirFunction> _managedServices(
  Target target,
  ManagedHeap? heap,
  Set<String> used,
  String anchor, {
  FrameUses? frames,
  Iterable<HeapLayout> layouts = const [],
  bool collectsAlways = false,
}) {
  final calls = {
    for (final e in HeapEntry.entries)
      if (used.contains(e.symbol)) e.declaration,
  };
  if (calls.isEmpty) return const [];
  final pages = _pages(linux: target.system == .linux);
  final functions = heapServices(
    pages,
    anchor: anchor,
    everyAllocation: heap?.collectsAlways ?? collectsAlways,
    instructionBytes: target.architecture == .arm64 ? 4 : 1,
    frames: frames,
    roots: heap?.roots ?? const HeapRoots(),
    remembers: calls.contains(rememberStore),
    initializes: heap != null,
    layouts: heap?.classes.values ?? layouts,
    entries: calls,
  );
  assert(_verifiedHeap(functions, pages));
  final bodies = {for (final f in functions) f.declaration: f};
  final work = calls.toList();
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

bool _verifiedHeap(List<LirFunction> functions, PageServices pages) {
  final signatures = {
    for (final fn in functions) fn.declaration: fn.parameters.length,
    pages.map: 6,
    pages.abort: 0,
    (library: 'libc', name: 'munmap'): 2,
  };
  for (final fn in functions) {
    verifyLir(fn, signatures);
  }
  return true;
}
