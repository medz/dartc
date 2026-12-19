part of '../dartc_driver.dart';

const exportMutex = 'dartc.export.mutex';
const _release = (library: 'dartc', name: 'release');
const _tryLock = (library: 'libc', name: 'pthread_mutex_trylock');
final _releaseSymbol = _serviceSymbol(_release);

/// Unmaps the heap when the image is unloaded or its process exits. A call
/// still running holds the lock, and with it the heap. A release that takes
/// the lock keeps it, so no later entry reaches the unmapped heap. On
/// Darwin a host exit handler that runs after it and calls a locking export
/// never returns.
Fragment _releaseHeap(Target target) {
  final builder = WordBuilder(_release);
  final entry = builder.block(), release = builder.block();
  final done = builder.block();
  final busy = entry.add(
    CallDirect(_tryLock, [entry.add(DataAddress(exportMutex))]),
  );
  entry.end = Branch(busy, Edge(done.id), Edge(release.id));
  release
    ..add(CallDirect(disposeHeap, []))
    ..end = Jump(Edge(done.id));
  done.end = Return(done.add(ConstI64(0)));
  return _compileFunction(
    target,
    builder.finish(),
    _releaseSymbol,
    _serviceSymbol,
    hostLinked: true,
  );
}

/// How C enters each export of a closed scalar library.
final class _ExportPlan(
  Map<Declaration, MirFunction> bodies,
  Map<Declaration, NativeSignature> abis, {
  required bool heap,
  required bool bindings,
  required bool allReturn,
  required Set<Declaration> pure,
}) {
  /// A call that never returns can keep subsequent host calls from
  /// returning, even in a library with no mutable bindings.
  late final bool serialized;

  /// Exports that allocate, and so take the lock, and whose call retains
  /// nothing reuse its young memory.
  late final Set<Declaration> rewinds;

  /// Allocation reads and writes the shared heap state, so an entry that
  /// can reach it is never ordered without the export lock. A bounded,
  /// state-independent result can be ordered at entry when every host call
  /// is known to return.
  late final Set<Declaration> locks;

  /// C enters a body no Dart code calls directly, in one frame.
  late final Map<Declaration, CEntry> entered;

  this {
    final roots = abis.keys;
    serialized = bindings || !allReturn || heap;
    final shared = heap ? _collecting(bodies, const []) : const <Declaration>{};
    rewinds = {
      if (heap)
        for (final MapEntry(key: id, value: stored) in storedParameters(
          bodies,
        ).entries)
          if (stored.isEmpty && abis.containsKey(id) && shared.contains(id)) id,
    };
    locks = {
      for (final id in roots)
        if (serialized && !(allReturn && pure.difference(shared).contains(id)))
          id,
    };
    final called = {for (final body in bodies.values) ...body.callees};
    entered = {
      for (final id in roots)
        if (!called.contains(id) &&
            abis[id]!.parameters.every((p) => p.size == 8) &&
            abis[id]!.result.size == 8 &&
            (locks.contains(id) || rewinds.contains(id)))
          id: (
            mutex: locks.contains(id) ? exportMutex : null,
            rewinds: rewinds.contains(id),
          ),
    };
  }
}

/// C entries for scalar Dart functions. Internal calls name the unadapted
/// body. An entered body takes its own lock and rewinds on its own.
final class _ScalarEntries(
  final Target platform,
  final Map<Declaration, String> exports,
  final Map<Declaration, String> symbols,
  final Map<Declaration, NativeSignature> abis,
  final _ExportPlan plan,
) {
  final names = <String, String>{};
  final wrappers = <Fragment>[];

  static bool supports(NativeSignature signature) {
    bool scalar(NativeType t) => switch (t) {
      NativeInteger(isSigned: true, size: 4 || 8) ||
      NativeFloating(size: 8) => true,
      _ => false,
    };
    return scalar(signature.result) && signature.parameters.every(scalar);
  }

  /// A closed scalar library has no host callbacks or event sources.
  void standalone() {
    for (final MapEntry(key: target, value: name) in exports.entries) {
      names[name] = plan.entered.containsKey(target)
          ? symbols[target]!
          : _adapter(target, name, lock: plan.locks.contains(target));
    }
  }

  String _adapter(Declaration target, String name, {bool lock = false}) {
    final abi = abis[target]!;
    final rewind = plan.rewinds.contains(target);
    if (!lock &&
        !rewind &&
        abi.result.size == 8 &&
        abi.parameters.every((p) => p.size == 8)) {
      return symbols[target]!;
    }
    final symbol = 'dartc.export.$name';
    final signature = CallSignature(
      returnsDouble: abi.result is NativeFloating,
      doubles: {
        for (final (i, p) in abi.parameters.indexed)
          if (p is NativeFloating) i,
      },
    );
    final builder = WordBuilder(target),
        block = builder.block(abi.parameters.length);
    final mutex = lock ? block.add(DataAddress(exportMutex)) : null;
    if (mutex != null) block.add(CallDirect(exportLock, [mutex]));
    // What a call that retains nothing allocates is garbage once it returns
    // a scalar. Unless a refill or collection replaced the grant meanwhile,
    // the next call reuses the same young memory.
    final heap = rewind ? block.add(DataAddress(heapState)) : null;
    final cursor = heap == null
        ? null
        : block.add(LoadWord(heap, .word, youngCursor));
    final grant = heap == null
        ? null
        : block.add(LoadWord(heap, .word, youngGrant));
    final args = [
      for (final (i, p) in abi.parameters.indexed)
        if (p.size == 4)
          block.add(SignExtendI32(block.parameters[i]))
        else
          block.parameters[i],
    ];
    final result = block.add(CallDirect(target, args, signature: signature));
    var exit = block;
    if (heap != null) {
      // Store only the cursor read on entry, so the next call does not
      // wait for what this one allocated.
      final reuse = builder.block();
      exit = builder.block();
      block.end = Branch(
        block.add(
          EqualI64(grant!, block.add(LoadWord(heap, .word, youngGrant))),
        ),
        Edge(reuse.id),
        Edge(exit.id),
      );
      reuse
        ..add(StoreWord(heap, cursor!, .word, youngCursor))
        ..end = Jump(Edge(exit.id));
    }
    if (mutex != null) exit.add(CallDirect(exportUnlock, [mutex]));
    // A C int32_t result consumes only the low word.
    exit.end = Return(
      abi.result.size == 4 ? exit.add(ZeroExtendI32(result)) : result,
    );
    wrappers.add(
      _compileFunction(
        platform,
        builder.finish(signature: signature),
        symbol,
        (d) => symbols[d] ?? d.name,
        hostLinked: true,
      ),
    );
    return symbol;
  }
}

NativeObject _libraryObject(
  CompiledCode code,
  _ScalarEntries entries, {
  required _Bindings bindings,
  required Map<int, HeapLayout> layouts,
  required bool collectsAlways,
  SsaObjectContract? contract,
}) {
  final heap = layouts.isEmpty
      ? null
      : ManagedHeap(
          layouts,
          everyAllocation: collectsAlways,
          frames: _frameUses(code.fragments),
          release: _releaseSymbol,
        );
  entries.standalone();
  final names = entries.names.keys.toList()..sort();
  final imports = code.imports;
  code.fragments.addAll(entries.wrappers);
  if (heap != null) code.fragments.add(_releaseHeap(entries.platform));
  final image = assembleProgram(
    entries.platform,
    code,
    anchor: code.fragments.first.symbol,
    heap: heap,
    contract: contract,
    hostLinked: true,
  );
  return NativeObject(
    image.text,
    exports: {for (final name in names) name: entries.names[name]!},
    finalizer: heap != null && entries.platform.system == .linux
        ? _releaseSymbol
        : null,
    constants: image.constants,
    zeroFill: image.zeroFill,
    objects: {
      if (bindings.bytes.isNotEmpty) bindingData: bindings.storage(),
      if (entries.plan.serialized)
        exportMutex: DataFragment(
          mutexFor(entries.platform),
          const {},
          alignment: 8,
          writable: true,
        ),
    },
    // An entered body calls the lock functions itself.
    externals: {
      ...imports,
      if (entries.plan.serialized) ...[exportLock.name, exportUnlock.name],
      if (heap != null) _tryLock.name,
    }.toList(),
    alignment: heap == null ? 4 : 8,
  );
}
