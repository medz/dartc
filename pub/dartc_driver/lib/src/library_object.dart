part of '../dartc_driver.dart';

const _exportMutex = 'dartc.export.mutex';

// A slim lock of Windows is a word, of which a futex takes half.
const _lockBytes = 8;
const _release = Declaration(library: 'dartc', name: 'release');
const _tryLock = Declaration(library: 'libc', name: 'pthread_mutex_trylock');
final _releaseSymbol = _serviceSymbol(_release);

/// Unmaps the heap when the image is unloaded or its process exits. A call
/// still running holds the lock, and with it the heap. With a recursive
/// mutex an exit handler may run on that very thread, inside a C call.
/// Only an empty chain permits releasing the heap.
Fragment _releaseHeap(Target target, _ExportPlan plan) {
  final builder = WordBuilder(_release);
  final entry = builder.block(), acquired = builder.block();
  final done = builder.block();
  final lock = entry.add(DataAddress(_exportMutex));
  final status = entry.add(CallDirect(_tryLock, [lock]));
  entry.end = Branch(
    entry.add(ZeroExtendI32(status)),
    done.edge(),
    acquired.edge(),
  );
  var release = acquired;
  if (plan.reentrant) {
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
    plan.service,
    hostLinked: true,
  );
}

bool _direct(ForeignPrototype abi) {
  bool same(ForeignValue p) =>
      p.storage.bytes == 8 && p.storage.format != .aggregate && p.stack == null;
  return same(abi.result) && abi.arguments.every(same);
}

/// How C enters each export of a closed library, and each of its callbacks
/// that takes a turn as the exports do.
final class _ExportPlan(
  Map<Declaration, MirFunction> bodies,
  Map<Declaration, ForeignPrototype> abis,
  Map<Declaration, ForeignPrototype> callbacks, {
  required bool heap,
  required bool bindings,
  required bool allReturn,
  required final Host host,
  required final bool inlineLocks,
  required Set<Declaration> pure,
}) {
  /// A call that never returns can keep subsequent host calls from
  /// returning, even in a library with no mutable bindings.
  late final bool reentrant;
  late final bool serialized;
  late final Set<Declaration> ordered;

  /// On x64 each entry takes and releases the plain Linux word lock itself.
  bool get wordLocks => host == .linux && inlineLocks && !reentrant;

  /// C can enter a body no Dart code calls directly in one frame.
  final entered = <Declaration, CEntry>{};

  /// Only a body with an internal caller and a different external
  /// convention (including a lock) needs a separate C entry.
  final adapters = <Declaration, (CEntry, CallSignature)>{};

  /// Only export boundaries own a recursive mutex. Helpers such as a
  /// parallel worker pool keep their ordinary locks and wait queues.
  String service(Declaration id) => _serviceSymbol(
    host.hasOwnServices && reentrant
        ? switch (id) {
            exportLock => systemRecursiveLock,
            exportUnlock => systemRecursiveUnlock,
            _tryLock => systemRecursiveTry,
            _ => id,
          }
        : id,
  );

  /// The lock of [service] before its first use.
  Uint8List lock(Target target) => host.hasOwnServices
      ? Uint8List(reentrant ? systemRecursiveBytes : _lockBytes)
      : reentrant
      ? recursiveMutexFor(target)
      : mutexFor(target);

  LirFunction order(LirFunction f, {Declaration? adapter}) {
    final id = adapter ?? f.declaration;
    final boundary = adapter != null || entered.containsKey(id);
    return boundary && ordered.contains(id) ? _publishResult(f) : f;
  }

  this {
    final roots = abis.keys;
    reentrant = bodies.values.any(
      (f) => f.blocks.any((b) => b.definitions.any((d) => d.$2 is ForeignCall)),
    );
    serialized = bindings || !allReturn || heap;
    final shared = heap ? _collecting(bodies) : const <Declaration>{};
    final rewinds = {
      if (heap)
        for (final MapEntry(key: id, value: stored) in storedParameters(
          bodies,
        ).entries)
          if (stored.isEmpty &&
              shared.contains(id) &&
              (abis.containsKey(id) || callbacks.containsKey(id)))
            id,
    };
    final independent = pure.difference(shared);
    // A nested call must recognize the current owner. Waiting for an
    // outer call on this very thread to finish would deadlock.
    ordered =
        host == .linux &&
            !reentrant &&
            !allReturn &&
            roots.any(independent.contains)
        ? _wordResults(bodies, abis, independent)
        : const {};
    CEntry enter(Declaration id, ForeignPrototype? prototype) => (
      prototype: prototype,
      mutex:
          serialized &&
              !(allReturn && independent.contains(id)) &&
              !ordered.contains(id)
          ? _exportMutex
          : null,
      wordLock: wordLocks,
      reentrantHeap: heap && reentrant,
      rewinds: rewinds.contains(id),
      isolate: .current,
    );
    for (final MapEntry(key: id, value: abi) in callbacks.entries) {
      entered[id] = enter(id, abi);
    }
    final called = {for (final body in bodies.values) ...body.callees};
    for (final MapEntry(key: id, value: abi) in abis.entries) {
      final observe = ordered.contains(id);
      final entry = enter(id, _direct(abi) ? null : abi);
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
      wrappers.add(_waitForOrder(platform, wordLock: plan.wordLocks));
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
        Declaration(library: 'dartc:export', name: name),
        [
          BasicBlock(const BlockId(0), args, [(result, call)], Return(result)),
        ],
        signature: signature,
      );
      final lir = plan.order(body.lower(entry: entry), adapter: target);
      assert(_verifyEntry(lir, target, count));
      wrappers.add(
        emitNativeFunction(
          platform,
          lir,
          symbol,
          (d) => symbols[d] ?? plan.service(d),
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
      linuxContend: 1,
      linuxWakeContender: 1,
      _waitToPublish: 1,
      abortProcess: 0,
    });
    return true;
  }
}

extension on _Codegen {
  NativeObject _libraryObject(
    _CompiledCode code,
    _CEntries entries, {
    required _Bindings bindings,
    required Map<int, HeapLayout> layouts,
    required bool collectsAlways,
  }) {
    final heap = layouts.isEmpty
        ? null
        : _ManagedHeap(
            layouts,
            everyAllocation: collectsAlways,
            roots: HeapRoots(
              suspended: entries.plan.reentrant ? suspendedFrames : null,
              globals: bindings.roots,
            ),
            release: _releaseSymbol,
          );
    entries.standalone();
    final names = entries.names.keys.toList()..sort();
    code.fragments.addAll(entries.wrappers);
    if (heap != null) code.fragments.add(_releaseHeap(target, entries.plan));
    final (called, places) = _serveLibrary(code);
    isaOf(target).pack(code.fragments);
    final image = _assembleProgram(
      target,
      code,
      anchor: code.fragments.first.symbol,
      heap: heap,
      hostLinked: true,
    );
    final initial = bindings.length > 0 ? bindings.storage() : null;
    called.addAll(initial?.references.values ?? const []);
    final (plain, pointers) = _constantData(
      target,
      called,
      constants,
      _literals,
      {...image.constants, ...?_functionLabels?.data(called, image.text)},
    );
    final object = NativeObject(
      image.text,
      exports: {for (final name in names) name: entries.names[name]!},
      finalizer: heap != null && hostOf(target).hasOwnServices
          ? _releaseSymbol
          : null,
      constants: plain,
      tables: _tables,
      zeroFill: {...image.zeroFill, ...places, ..._runtimeStorage(called)},
      objects: {
        bindingData: ?initial,
        ...pointers,
        if (entries.plan.serialized)
          _exportMutex: DataFragment(
            entries.plan.lock(target),
            const {},
            alignment: 8,
            writable: true,
          ),
      },
      // An entered body calls the lock functions itself.
      externals: {
        ...code.imports,
        if (entries.plan.serialized) ...[
          if (entries.plan.wordLocks) ...[
            entries.plan.service(linuxContend),
            entries.plan.service(linuxWakeContender),
          ] else ...[
            entries.plan.service(exportLock),
            entries.plan.service(exportUnlock),
          ],
        ],
        if (heap != null) entries.plan.service(_tryLock),
        if (heap != null && entries.plan.reentrant) abortProcess.name,
      }.toList(),
      alignment: heap == null ? 4 : 8,
    );
    return _closedObject(object, target, isCommand: false);
  }

  /// Adds what the code of a library calls in the runtime and in others. Gives
  /// the symbols that it refers to and the storage that this needs.
  (Set<String>, Map<String, int>) _serveLibrary(_CompiledCode code) {
    Fragment compile(LirFunction f) => _compileService(
      target,
      f,
      code.imports,
      (id) => symbols[id] ?? _serviceSymbol(id),
      hostLinked: true,
    );
    final places = _assets.emit(code, null, target, _literal, compile).storage;
    final called = _calledIn(code);
    _addHelpers(
      code,
      called,
      target,
      compile,
      lineBytes: null,
      direct: false,
      general: general,
      isolates: null,
    );
    return (called, places);
  }
}
