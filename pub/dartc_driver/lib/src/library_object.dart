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

bool _direct(ForeignPrototype abi) {
  bool same(ForeignValue p) =>
      p.storage.bytes == 8 && p.storage.format != .aggregate && p.stack == null;
  return same(abi.result) && abi.arguments.every(same);
}

/// How C enters each export of a closed library.
final class _ExportPlan(
  Map<Declaration, MirFunction> bodies,
  Map<Declaration, ForeignPrototype> abis, {
  required bool heap,
  required bool bindings,
  required bool allReturn,
  required bool linux,
  required Set<Declaration> pure,
}) {
  /// A call that never returns can keep subsequent host calls from
  /// returning, even in a library with no mutable bindings.
  late final bool serialized;
  late final Set<Declaration> ordered;

  /// C can enter a body no Dart code calls directly in one frame.
  final entered = <Declaration, CEntry>{};

  /// Only a body with an internal caller and a different external
  /// convention (including a lock) needs a separate C entry.
  final adapters = <Declaration, (CEntry, CallSignature)>{};

  LirFunction order(LirFunction f, {Declaration? adapter}) {
    final id = adapter ?? f.declaration;
    final boundary = adapter != null || entered.containsKey(id);
    return boundary && ordered.contains(id) ? _publishResult(f) : f;
  }

  this {
    final roots = abis.keys;
    serialized = bindings || !allReturn || heap;
    final shared = heap ? _collecting(bodies, const []) : const <Declaration>{};
    final rewinds = {
      if (heap)
        for (final MapEntry(key: id, value: stored) in storedParameters(
          bodies,
        ).entries)
          if (stored.isEmpty && abis.containsKey(id) && shared.contains(id)) id,
    };
    final independent = pure.difference(shared);
    ordered = linux && !allReturn && roots.any(independent.contains)
        ? _wordResults(bodies, abis, independent)
        : const {};
    final called = {for (final body in bodies.values) ...body.callees};
    for (final MapEntry(key: id, value: abi) in abis.entries) {
      final observe = ordered.contains(id);
      final exclusive = serialized && !(allReturn && independent.contains(id));
      final CEntry entry = (
        prototype: _direct(abi) ? null : abi,
        mutex: exclusive && !observe ? exportMutex : null,
        rewinds: rewinds.contains(id),
      );
      if (entry.prototype == null &&
          entry.mutex == null &&
          !entry.rewinds &&
          !observe) {
        continue;
      }
      if (called.contains(id)) {
        adapters[id] = (entry, bodies[id]!.signature);
      } else {
        entered[id] = entry;
      }
    }
  }
}

/// The same entry lowering handles both a standalone export and one
/// that calls an internal Dart body with the original Dart signature.
final class _CEntries(
  final Target platform,
  final Map<Declaration, String> exports,
  final Map<Declaration, String> symbols,
  final Map<Declaration, ForeignPrototype> abis,
  final _ExportPlan plan,
) {
  final names = <String, String>{};
  final wrappers = <Fragment>[];

  void standalone() {
    if (plan.ordered.isNotEmpty) {
      wrappers.add(
        linuxPublishWord(
          elfMachineFor(platform)!,
          name: _serviceSymbol(_publish),
          lock: exportMutex,
          wait: _serviceSymbol(_waitToPublish),
        ),
      );
      wrappers.add(_waitForOrder(platform));
    }
    for (final MapEntry(key: target, value: name) in exports.entries) {
      final adapter = plan.adapters[target];
      if (adapter == null) {
        names[name] = symbols[target]!;
        continue;
      }
      final (entry, signature) = adapter;
      final symbol = 'dartc.export.$name';
      final count = abis[target]!.arguments.length;
      final args = List.generate(count, ValueId.new);
      final call = StaticCall(target, args, signature: signature);
      final result = ValueId(count);
      final body = MirFunction(
        (library: 'dartc:export', name: name),
        [
          BasicBlock(const BlockId(0), args, [(result, call)], Return(result)),
        ],
        signature: signature,
      );
      final lir = plan.order(body.lower(entry: entry), adapter: target);
      assert(_verifyEntry(lir, target, count));
      wrappers.add(
        _compileFunction(
          platform,
          lir,
          symbol,
          (d) => symbols[d] ?? _serviceSymbol(d),
          hostLinked: true,
        ),
      );
      names[name] = symbol;
    }
  }

  bool _verifyEntry(LirFunction lir, Declaration target, int count) {
    verifyLir(lir, {
      target: count,
      exportLock: 1,
      exportUnlock: 1,
      _publish: 1,
    });
    return true;
  }
}

NativeObject _libraryObject(
  CompiledCode code,
  _CEntries entries, {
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
  elfMachineFor(entries.platform)?.packFunctions(code.fragments);
  final image = assembleProgram(
    entries.platform,
    code,
    anchor: code.fragments.first.symbol,
    heap: heap,
    contract: contract,
    hostLinked: true,
  );
  final object = NativeObject(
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
          entries.platform.system == .linux
              ? Uint8List(4)
              : mutexFor(entries.platform),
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
  return _closedObject(object, entries.platform);
}
