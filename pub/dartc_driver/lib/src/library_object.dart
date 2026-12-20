part of '../dartc_driver.dart';

const exportMutex = 'dartc.export.mutex';
const _release = (library: 'dartc', name: 'release');
const _tryLock = (library: 'libc', name: 'pthread_mutex_trylock');
final _releaseSymbol = _serviceSymbol(_release);

/// Unmaps the heap when the image is unloaded or its process exits. A call
/// still running holds the lock, and with it the heap. With a recursive
/// mutex an exit handler may run on that very thread, inside a C call.
/// Only an empty chain permits releasing the heap.
Fragment _releaseHeap(Target target, {required bool reentrant}) {
  final builder = WordBuilder(_release);
  final entry = builder.block(), acquired = builder.block();
  final done = builder.block();
  final lock = entry.add(DataAddress(exportMutex));
  final status = entry.add(CallDirect(_tryLock, [lock]));
  entry.end = Branch(
    entry.add(ZeroExtendI32(status)),
    done.edge(),
    acquired.edge(),
  );
  var release = acquired;
  if (reentrant) {
    final active = builder.block();
    release = builder.block();
    final link = acquired.add(DataAddress(suspendedFrames));
    acquired.end = Branch(
      acquired.add(LoadWord(link, .word)),
      active.edge(),
      release.edge(),
    );
    active
      ..add(CallDirect(exportUnlock, [lock]))
      ..end = Jump(done.edge());
    release.add(StoreWord(link, release.number(releasedFrames), .word));
  }
  release
    ..add(CallDirect(disposeHeap, []))
    ..end = Jump(done.edge());
  done.end = Return(done.number(0));
  return emitNativeFunction(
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
  required final bool reentrant,
  required bool allReturn,
  required Set<Declaration> pure,
}) {
  /// A call that never returns can keep subsequent host calls from
  /// returning, even in a library with no mutable bindings.
  late final bool serialized;

  /// C can enter a body no Dart code calls directly in one frame.
  final entered = <Declaration, CEntry>{};

  /// Only a body with an internal caller and a different external
  /// convention (including a lock) needs a separate C entry.
  final adapters = <Declaration, (CEntry, CallSignature)>{};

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
    final locks = {
      for (final id in roots)
        if (serialized && !(allReturn && pure.difference(shared).contains(id)))
          id,
    };
    final called = {for (final body in bodies.values) ...body.callees};
    for (final MapEntry(key: id, value: abi) in abis.entries) {
      final CEntry entry = (
        prototype: _direct(abi) ? null : abi,
        mutex: locks.contains(id) ? exportMutex : null,
        reentrantHeap: heap && reentrant,
        rewinds: rewinds.contains(id),
      );
      if (entry.prototype == null && entry.mutex == null && !entry.rewinds) {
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
      final lir = body.lower(entry: entry);
      assert(_verifyEntry(lir, target, count));
      wrappers.add(
        emitNativeFunction(
          platform,
          lir,
          symbol,
          (d) => symbols[d] ?? d.name,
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
      abortProcess: 0,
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
          roots: HeapRoots(
            suspended: entries.plan.reentrant ? suspendedFrames : null,
          ),
          release: _releaseSymbol,
        );
  entries.standalone();
  final names = entries.names.keys.toList()..sort();
  final imports = code.imports;
  code.fragments.addAll(entries.wrappers);
  if (heap != null) {
    code.fragments.add(
      _releaseHeap(entries.platform, reentrant: entries.plan.reentrant),
    );
  }
  elfMachineFor(entries.platform)?.packFunctions(code.fragments);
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
    zeroFill: {
      ...image.zeroFill,
      if (heap != null && entries.plan.reentrant) suspendedFrames: 8,
    },
    objects: {
      if (bindings.bytes.isNotEmpty) bindingData: bindings.storage(),
      if (entries.plan.serialized)
        exportMutex: DataFragment(
          entries.plan.reentrant
              ? recursiveMutexFor(entries.platform)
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
      if (heap != null && entries.plan.reentrant) abortProcess.name,
    }.toList(),
    alignment: heap == null ? 4 : 8,
  );
}
