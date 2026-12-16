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

  static HeapCall _call(Declaration id, int words, HeapResult result) => (
    symbol: _serviceSymbol(id),
    declaration: id,
    words: words,
    result: result,
  );

  // A known width or element count leaves only the tag to pass.
  static final _fixed = {
    for (final MapEntry(:key, :value) in fixedAllocations.entries)
      key: _call(value, 1, .reference),
  };
  static final _array = reserveReferences.symbol;
  static final _references = {
    for (final MapEntry(:key, :value) in referenceAllocations.entries)
      key: _serviceSymbol(value),
  };

  static final entries = <HeapCall>[
    for (final e in values) _call(e.declaration, e.words, e.result),
    ..._fixed.values,
    for (final id in referenceAllocations.values) _call(id, 1, .reference),
  ];

  static HeapCall allocation(int fixed, {required bool? references}) =>
      switch (references) {
        null => _fixed[fixed] ?? entries[reserve.index],
        true => entries[reserveReferences.index],
        false => entries[reserveBytes.index],
      };
}

/// A single heap per isolate, including the roots held by the SDK.
final class ManagedHeap._(final HeapRoots _roots, final bool _collectsAlways) {
  final _classes = <int, HeapLayout>{};
  static const format = heapFormat;
  static const storage = heapState;
  Uint8List get initialState => Uint8List(heapStateBytes);

  HeapPlan get _plan => HeapPlan(
    _classes.values,
    everyAllocation: _collectsAlways,
    roots: _roots,
  );

  static ManagedHeap? forCalls(
    Set<String> calls,
    void Function(ManagedHeap) describe, {
    required String globals,
    required int first,
    required int count,
    required String? suspended,
    required bool collectsAlways,
    required bool sharedClasses,
  }) {
    if (!sharedClasses &&
        !HeapEntry.entries.any((e) => calls.contains(e.symbol))) {
      return null;
    }
    final roots = HeapRoots(
      globals: globals,
      first: first,
      count: count,
      suspended: suspended,
    );
    final heap = ManagedHeap._(roots, collectsAlways);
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
    _classes[tag] = HeapLayout(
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

/// Select the required services after the final call graph is known. The
/// addresses used by the collector include the complete prefix and all
/// fragments, after the instruction selectors have relaxed branch widths.
final class ProgramAssembly(
  final Target target, {
  final BridgeCompiler? compiler,
}) {
  final _points = <Safepoint>[];
  static final _services = {
    for (final e in HeapEntry.entries) e.symbol,
    linuxMainStack,
  };
  static final _requests = {
    ..._services,
    heapState,
    _serviceSymbol(settleResources),
  };
  late final _fixed = {..._services, ...?compiler?._symbols.values};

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

  ManagedFrame frame(int bytes, int outgoingWords, Map<int, int> saved) {
    final bank = target.architecture == .arm64
        ? preservedWords
        : x64.preservedWords;
    final base = bytes - outgoingWords * 8;
    return ManagedFrame(_points, bank, {
      for (final (i, reg) in bank.indexed)
        if (saved[reg] case final offset?) i: bytes - offset,
    }, (slot) => base - 8 * slot);
  }

  // Bound the set by the runtime interface, not the application symbol count.
  static Set<String> _requested(
    Set<String> imports,
    TextSection prefix,
    List<Fragment> fragments,
  ) {
    final used = _requests.intersection(imports);
    final references = prefix.relocations.followedBy(
      fragments.expand((f) => f.relocations),
    );
    for (final r in references) {
      if (_requests.contains(r.symbol)) used.add(r.symbol);
    }
    return used;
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
    SsaCodeContract? contract,
    void Function(int)? onBodies,
  }) {
    final bridge = compiler?.compile(
      imports,
      everyAllocation: heap?._collectsAlways ?? false,
      isolated: isolated,
      contract: contract,
      callers: prefix.relocations,
    );
    final fragments = [...?bridge?.fragments];
    onBodies?.call(fragments.length);
    imports.addAll(bridge?.imports ?? const {});
    final used = _requested(imports, prefix, fragments);
    final stack = used.contains(linuxMainStack) ? linuxMainStackQuery() : null;
    if (stack != null) constants.addAll(stack.data);
    final services = [
      ?stack?.body,
      if (heap != null) ..._managedServices(target, heap._plan, used, anchor),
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
    late final frames = _frameTable(target, null);
    final text = TextSection.assemble(
      fragments,
      prefix: prefix,
      frames: heap == null ? null : (anchor: anchor, add: frames.add),
      // Branch relaxation preserves the order of the emitted calls.
      prefixMaps: finalOffset == null
          ? _points
          : _points.map((p) => p.at(finalOffset(p.offset))),
      leaves: leaves,
    );
    if (heap != null) {
      constants.addAll(_heapConstants(text, heap._classes, frames));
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
  HeapPlan plan,
  Set<String> used,
  String anchor, {
  InitialGrant? grant,
}) {
  final calls = {
    if (used.contains(_serviceSymbol(settleResources))) settleResources,
    for (final e in HeapEntry.entries)
      if (used.contains(e.symbol)) e.declaration,
  };
  if (calls.isEmpty) return const [];
  final pages = _pages(linux: target.system == .linux);
  final functions = plan.services(
    pages,
    anchor: anchor,
    instructionBytes: target.architecture == .arm64 ? 4 : 1,
    entries: calls,
    grant: grant,
    ownsCursor: !used.contains(heapState),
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
