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
Fragment _releaseHeap(
  Target target,
  _ExportPlan plan,
  Map<Declaration, String> symbols,
) {
  final isolates = plan.isolates;
  final builder = WordBuilder(_release);
  final entry = builder.block(), acquired = builder.block();
  final done = builder.block();
  done.end = Return(done.number(0));
  var tries = entry, finish = done;
  if (isolates != null) {
    tries = builder.block();
    finish = builder.block();
    final slot = entry.add(DataAddress(_serviceSymbol(libraryRootIsolate)));
    final root = entry.add(LoadWord(slot, .word));
    entry.end = Branch(root, tries.edge(), done.edge());
    final outer = tries.add(SwapIsolate(root));
    finish
      ..add(SwapIsolate(outer))
      ..end = Jump(done.edge());
  }
  final lock = tries.add(DataAddress(_exportMutex));
  final status = tries.add(CallDirect(_tryLock, [lock]));
  tries.end = Branch(
    tries.add(ZeroExtendI32(status)),
    finish.edge(),
    acquired.edge(),
  );
  var dispose = acquired;
  if (plan.reentrant) {
    final active = builder.block();
    dispose = builder.block();
    final link = acquired.add(DataAddress(suspendedFrames));
    acquired.end = Branch(
      acquired.add(LoadWord(link, .word)),
      active.edge(),
      dispose.edge(),
    );
    active
      ..add(CallDirect(exportUnlock, [lock]))
      ..end = Jump(finish.edge());
  }
  if (plan.cleanup case final cleanup?) {
    dispose.add(CallDirect(cleanup, []));
  }
  if (plan.reentrant) {
    final link = dispose.add(DataAddress(suspendedFrames));
    dispose.add(StoreWord(link, dispose.number(releasedFrames), .word));
  }
  dispose
    ..add(
      CallDirect(isolates == null ? disposeHeap : disposeLibraryIsolates, []),
    )
    ..end = Jump(finish.edge());
  return emitNativeFunction(
    target,
    builder.finish(),
    _releaseSymbol,
    (id) => symbols[id] ?? plan.service(id),
    isolated: isolates?.offsets ?? const {},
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
  required final bool heap,
  required bool bindings,
  required bool allReturn,
  required final Host host,
  required final bool inlineLocks,
  required Set<Declaration> pure,
  required final IsolateLayout? isolates,
  required final Declaration? cleanup,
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

  Iterable<String> get imports sync* {
    if (serialized) {
      yield service(wordLocks ? linuxContend : exportLock);
      yield service(wordLocks ? linuxWakeContender : exportUnlock);
    }
    if (heap) yield service(_tryLock);
    if (isolates != null || heap && reentrant) yield abortProcess.name;
  }

  /// The lock of [service] before its first use.
  Uint8List lock() => host.hasOwnServices
      ? Uint8List(reentrant ? systemRecursiveBytes : _lockBytes)
      : darwinMutex(recursive: reentrant);

  LirFunction order(LirFunction f, {Declaration? adapter}) {
    final id = adapter ?? f.declaration;
    final boundary = adapter != null || entered.containsKey(id);
    return boundary && ordered.contains(id) ? _publishResult(f) : f;
  }

  this {
    final rootIsolate = isolates != null;
    final roots = abis.keys;
    reentrant = bodies.values.any((f) => _hasOp(f, (op) => op is ForeignCall));
    serialized = rootIsolate || bindings || !allReturn || heap;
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
        !rootIsolate &&
            host == .linux &&
            !reentrant &&
            !allReturn &&
            roots.any(independent.contains)
        ? _wordResults(bodies, abis, independent)
        : const {};
    CEntry enter(
      Declaration id,
      ForeignPrototype? prototype, {
      bool context = false,
    }) {
      // Every export of a library that starts isolates enters its root isolate
      // under the lock, which also orders who opens it first.
      return (
        prototype: prototype,
        mutex:
            rootIsolate ||
                (serialized &&
                    !(allReturn && independent.contains(id)) &&
                    !ordered.contains(id))
            ? _exportMutex
            : null,
        wordLock: wordLocks,
        reentrantHeap: heap && reentrant,
        rewinds: rewinds.contains(id),
        isolate: !rootIsolate
            ? .current
            : context
            ? .ofContext
            : .libraryRoot,
      );
    }

    for (final MapEntry(key: id, value: abi) in callbacks.entries) {
      entered[id] = enter(id, abi, context: abi.context);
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
      final lir = plan.order(
        body.lower(entry: entry, symbol: (d) => symbols[d] ?? plan.service(d)),
        adapter: target,
      );
      assert(_verifyEntry(lir, target, count));
      wrappers.add(
        emitNativeFunction(
          platform,
          lir,
          symbol,
          (d) => symbols[d] ?? plan.service(d),
          isolated: plan.isolates?.offsets ?? const {},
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
      openIsolate: 1,
      joinLibraryIsolates: 0,
    });
    return true;
  }
}

extension on _Codegen {
  _ManagedHeap? _libraryHeap(
    Map<int, HeapLayout> layouts,
    _Bindings bindings,
    _ExportPlan plan,
    bool collectsAlways,
  ) => layouts.isEmpty
      ? null
      : _ManagedHeap(
          layouts,
          everyAllocation: collectsAlways,
          roots: HeapRoots(
            suspended: plan.reentrant ? suspendedFrames : null,
            globals: bindings.roots,
          ),
          release: _releaseSymbol,
        );

  NativeObject _libraryObject(
    _CompiledCode code,
    _CEntries entries, {
    required _Bindings bindings,
    required Map<int, HeapLayout> layouts,
    required bool collectsAlways,
  }) {
    final isolates = entries.plan.isolates;
    final isolated = isolates?.offsets ?? const <String, int>{};
    final heap = _libraryHeap(layouts, bindings, entries.plan, collectsAlways);
    entries.standalone();
    final names = entries.names.keys.toList()..sort();
    code.fragments.addAll(entries.wrappers);
    if (heap != null) {
      code.fragments.add(_releaseHeap(target, entries.plan, symbols));
    }
    final (called, places) = _serveLibrary(code, isolates);
    isaOf(target).pack(code.fragments);
    final image = _assembleProgram(
      target,
      code,
      anchor: code.fragments.first.symbol,
      heap: heap,
      hostLinked: true,
      isolated: isolated,
    );
    final initial = isolates == null
        ? (bindings.length > 0 ? bindings.storage() : null)
        : bindings.template;
    called.addAll(initial?.references.values ?? const []);
    final (plain, pointers) = _constantData(target, called, _pool, {
      ...image.constants,
      ...?_functionLabels?.data(called, image.text),
    });
    final object = NativeObject(
      image.text,
      exports: {for (final name in names) name: entries.names[name]!},
      finalizer: heap != null && hostOf(target).hasOwnServices
          ? _releaseSymbol
          : null,
      constants: plain,
      tables: _tables,
      zeroFill: {
        ...image.zeroFill,
        ...places,
        ..._runtimeStorage(called),
        if (isolates != null) _serviceSymbol(libraryRootIsolate): 8,
      },
      objects: {
        isolates == null ? bindingData : bindingTemplate: ?initial,
        ...pointers,
        if (entries.plan.serialized)
          _exportMutex: DataFragment(
            entries.plan.lock(),
            const {},
            alignment: 8,
            writable: true,
          ),
      },
      externals: {...code.imports, ...entries.plan.imports}.toList(),
      alignment: heap == null ? 4 : 8,
    );
    return _closedObject(object, target, isCommand: false);
  }

  /// Adds what the code of a library calls in the runtime and in others. Gives
  /// the symbols that it refers to and the storage that this needs.
  (Set<String>, Map<String, int>) _serveLibrary(
    _CompiledCode code,
    IsolateLayout? isolates,
  ) {
    final isolated = isolates?.offsets ?? const <String, int>{};
    Fragment compile(LirFunction f) => _compileService(
      target,
      f,
      code.imports,
      (id) => symbols[id] ?? _serviceSymbol(id),
      isolated: isolated,
      hostLinked: true,
    );
    final places = _assets.emit(code, null, target, _literal, compile).storage;
    final called = _calledIn(code);
    if (called.contains(_serviceSymbol(registerResource))) {
      called.add(_serviceSymbol(closeResourcesAtExit));
    }
    _addIsolates(
      code,
      called,
      target,
      compile,
      isolates,
      library: true,
      watches: false,
    );
    _addHelpers(
      code,
      called,
      target,
      compile,
      lineBytes: null,
      direct: false,
      general: general,
      isolates: isolates,
    );
    return (called, places);
  }
}
