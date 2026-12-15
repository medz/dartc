part of '../dartc_driver.dart';

/// Managed results must remain visible to the collector across later calls.
enum HeapResult() {
  none,
  word,
  reference,
}

typedef HeapCall = ({
  String symbol,
  Declaration declaration,
  int words,
  HeapResult result,
});

/// Word calls available to SDK intrinsics and selectors. A declaration
/// supplies both the symbol at a use and the definition selected at link.
enum HeapEntry(
  final Declaration declaration,
  final int words, [
  final HeapResult result = .word,
]) {
  reserve(allocateInitialized, 2, .reference),
  storage(allocateObject, 2, .reference),
  reserveBytes(allocateBytes, 2, .reference),
  reserveReferences(allocateReferences, 2, .reference),
  clonePayload(copyPayload, 2, .reference),
  rememberOwner(rememberStore, 1, .none),
  frameInfo(lookupFrame, 1),
  objectHash(hashAddress, 1),
  containsObject(inArena, 1),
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
  closeResources(closeResourcesAtExit, 0, .none),
  disposeArena(disposeHeap, 0, .none);

  String get symbol => _serviceSymbol(declaration);

  static final _fixed = {
    for (final MapEntry(:key, :value) in fixedAllocations.entries)
      key: (
        symbol: _serviceSymbol(value),
        declaration: value,
        words: 1,
        result: HeapResult.reference,
      ),
  };
  static final _array = reserveReferences.symbol;
  static final _references = {
    for (final MapEntry(:key, :value) in referenceAllocations.entries)
      key: _serviceSymbol(value),
  };

  static final entries = <HeapCall>[
    for (final e in values)
      (
        symbol: e.symbol,
        declaration: e.declaration,
        words: e.words,
        result: e.result,
      ),
    ..._fixed.values,
  ];

  static HeapCall allocation(int fixed, {required bool? references}) =>
      switch (references) {
        null => _fixed[fixed] ?? entries[reserve.index],
        true => entries[reserveReferences.index],
        false => entries[reserveBytes.index],
      };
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
  Uint8List get initialState => Uint8List(heapStateBytes);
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
    List<({bool reference, bool weak, bool integer})> fields, {
    required bool? references,
    required bool registrations,
  }) {
    final strong = <int>[], observers = <int>[], nativeWords = <int>[];
    for (final (i, field) in fields.indexed) {
      if (field.weak) {
        observers.add(i);
      } else if (field.reference) {
        strong.add(i);
      } else if (registrations && field.integer) {
        nativeWords.add(i);
      }
    }
    classes[tag] = HeapLayout(
      fields.length,
      strong,
      stride: switch (references) {
        null => 0,
        true => 8,
        false => 1,
      },
      weak: switch ((observers, nativeWords)) {
        ([], []) => null,
        ([final target], []) => WeakFields.reference(target),
        ([final key, final value], []) => WeakFields.property(key, value),
        (
          [final target, final detach, final owner],
          [final callback, final token, final charge],
        ) =>
          WeakFields.attachment(
            target: target,
            detach: detach,
            owner: owner,
            callback: callback,
            token: token,
            charge: charge,
          ),
        _ => throw StateError('Invalid observer fields for tag $tag'),
      },
    );
  }
}

/// The target supplies physical locations. Both selectors use the same
/// register ordinals and measure stack offsets downwards from FP.
final class ManagedFrame._(
  final List<Safepoint> _points,
  final List<int> _bank,
  int frameBytes,
  int outgoingWords,
  Map<int, int> saved,
) {
  final int _spillBase = frameBytes - outgoingWords * 8;
  final Map<int, int> _saves = {
    for (final (i, reg) in _bank.indexed)
      if (saved[reg] case final offset?) i: frameBytes - offset,
  };

  void safepoint(int pc, [List<Location> live = const []]) {
    final (:slots, :registers) = rootLocations(live, _bank);
    _points.add(
      Safepoint(
        pc,
        [for (final i in slots.reversed) _spillBase - i * 8],
        registers: registers,
        saved: _saves,
      ),
    );
  }
}

/// Select the required services after the final call graph is known. The
/// addresses used by the collector include the complete prefix and all
/// fragments, after the instruction selectors have relaxed branch widths.
final class ProgramAssembly(
  final Target target, {
  final BridgeCompiler? compiler,
}) {
  final _points = <Safepoint>[];
  late final _fixed = {
    ...ManagedHeap._services,
    linuxMainStack,
    ...?compiler?._symbols.values,
  };

  /// Emit the call using its declared word or platform convention.
  void call<S>(
    Assembler code,
    String symbol,
    S signature,
    void Function(String, S) invoke,
  ) {
    if (!_fixed.contains(symbol)) {
      invoke(symbol, signature);
    } else if (symbol == HeapEntry._array) {
      code.callWithLength(symbol, HeapEntry._references);
    } else {
      code.call(symbol);
    }
  }

  void beforeFrame(int pc) => _points.add(Safepoint(pc, const []));

  ManagedFrame frame(int bytes, int outgoingWords, Map<int, int> saved) =>
      ManagedFrame._(
        _points,
        target.architecture == .arm64 ? preservedWords : x64.preservedWords,
        bytes,
        outgoingWords,
        saved,
      );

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
    SsaCodeContract? contract,
    void Function(int)? onBodies,
  }) {
    final bridge = compiler?.compile(
      imports,
      everyAllocation: heap?.collectsAlways ?? false,
      isolated: isolated,
      contract: contract,
      callers: prefix.relocations,
    );
    final fragments = [...?bridge?.fragments];
    onBodies?.call(fragments.length);
    imports.addAll(bridge?.imports ?? const {});
    final used = {
      ...imports,
      for (final r in prefix.relocations) r.symbol,
      for (final f in fragments)
        for (final r in f.relocations) r.symbol,
    };
    final stack = used.contains(linuxMainStack) ? linuxMainStackQuery() : null;
    if (stack != null) constants.addAll(stack.data);
    final services = [
      ?stack?.body,
      ..._managedServices(target, heap, used, anchor),
    ];
    final leaves = <String>{};
    for (final fn in services) {
      final name = _serviceSymbol(fn.declaration);
      if (_leaf(fn)) leaves.add(name);
      fragments.add(
        _compileService(
          target,
          fn,
          imports,
          _serviceSymbol,
          isolated: isolated,
        ),
      );
    }
    final text = TextSection.assemble(
      fragments,
      prefix: prefix,
      // Branch relaxation preserves the order of the emitted calls.
      prefixMaps: finalOffset == null
          ? _points
          : _points.map((p) => p.at(finalOffset(p.offset))),
      leaves: leaves,
    );
    if (heap != null) {
      constants.addAll(
        _heapConstants(text, target, heap.classes, null, anchor),
      );
    }
    contract?._recordHeap(constants, heap == null ? 0 : heapStateBytes);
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
  InitialGrant? grant,
}) {
  final calls = {
    if (used.contains(_serviceSymbol(settleResources))) settleResources,
    for (final e in HeapEntry.entries)
      if (used.contains(e.symbol)) e.declaration,
    for (final id in referenceAllocations.values)
      if (used.contains(_serviceSymbol(id))) id,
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
    layouts: heap?.classes.values ?? layouts,
    entries: calls,
    grant: grant,
    ownsCursor: heap == null && !used.contains(heapState),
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
    (library: 'libc', name: 'memset'): 3,
    (library: 'libc', name: 'munmap'): 2,
  };
  for (final fn in functions) {
    verifyLir(fn, signatures);
  }
  return true;
}
