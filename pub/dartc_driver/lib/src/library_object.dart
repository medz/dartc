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
Fragment _releaseHeap(Target target, _ExportPlan plan, Set<String> imports) {
  final builder = WordBuilder(_release);
  final isWindows = plan.host == .windows;
  final first = builder.block(
    // The last argument of DllMain tells why the image goes.
    plan.resources && isWindows && plan.isShared ? 3 : 0,
  );
  final acquired = builder.block(), done = builder.block();
  // What C gave for its objects can be gone at the end of the process.
  var entry = first;
  if (plan.resources) {
    entry = builder.block();
    final reason = first.parameters.lastOrNull ?? first.number(0);
    first.branch(first.call(isUnloaded, [reason]), entry, done);
  }
  final lock = entry.data(_exportMutex);
  entry.branch(entry.status(_tryLock, [lock]), done, acquired);
  var release = acquired;
  if (plan.reentrant) {
    final active = builder.block();
    release = builder.block();
    final link = acquired.data(suspendedFrames);
    acquired.branch(acquired.read(link, 0), active, release);
    active
      ..call(exportUnlock, [lock])
      ..jump(done);
  }
  if (plan.resources) release.call(closeResourcesAtExit, []);
  if (plan.reentrant) {
    release.write(
      release.data(suspendedFrames),
      0,
      release.number(releasedFrames),
    );
  }
  release
    ..call(disposeHeap, [])
    ..jump(done);
  done.end = Return(done.number(0));
  return _compileService(
    target,
    builder.finish(),
    imports,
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
  required final bool heap,
  required bool bindings,
  required bool allReturn,
  required final Host host,
  required final bool inlineLocks,
  required Set<Declaration> pure,
  required final IsolateLayout? isolates,
  required final Declaration? cleanup,

  /// Whether each thread of the host has an isolate.
  required final bool isPerThread,

  /// Whether a loader maps the library alone.
  required final bool isShared,
}) {
  /// A call that never returns can keep subsequent host calls from
  /// returning, even in a library with no mutable bindings.
  late final bool reentrant;

  /// Whether objects hold resources of C.
  late final bool resources;
  late final bool startsWorkers;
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
  String service(Declaration id) => _serviceSymbol(_lockOf(id));

  Declaration _lockOf(Declaration id) => host.hasOwnServices && reentrant
      ? switch (id) {
          exportLock => systemRecursiveLock,
          exportUnlock => systemRecursiveUnlock,
          _tryLock => systemRecursiveTry,
          _ => id,
        }
      : id;

  /// How the isolates of the library live, if there can be more than one.
  LibraryIsolates? get library => isolates == null
      ? null
      : (isShared: isShared, startsWorkers: startsWorkers);

  /// What the runtime names, and what a library with isolates has for it.
  Map<String, String> hosts(Map<Declaration, String> symbols) => {
    if (isolates != null)
      for (final MapEntry(key: name, value: service) in servicesOfHosts(
        lock: _lockOf(exportLock),
        unlock: _lockOf(exportUnlock),
        tryLock: _lockOf(_tryLock),
        cleanup: cleanup,
        hasResources: resources,
        hasHeap: heap,
        startsWorkers: startsWorkers,
        keepsImage: isShared && host != .windows,
      ).entries)
        _serviceSymbol(name): symbols[service] ?? _serviceSymbol(service),
  };

  bool get _watches =>
      host != .windows && (isolates != null || heap && resources);

  List<String> get imports => [
    if (serialized) ...[
      service(wordLocks ? linuxContend : exportLock),
      service(wordLocks ? linuxWakeContender : exportUnlock),
    ],
    if (heap || isolates != null) service(_tryLock),
    if (isolates != null || heap && reentrant) abortProcess.name,
    if (_watches && !isShared) processEndHandler,
  ];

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
    final hasIsolates = isolates != null;
    bool calls(Declaration id) =>
        bodies.values.any((f) => f.callees.contains(id));
    resources = calls(registerResource);
    startsWorkers = calls(startIsolate);
    final roots = abis.keys;
    reentrant = bodies.values.any((f) => _hasOp(f, (op) => op is ForeignCall));
    serialized = hasIsolates || bindings || !allReturn || heap;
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
        !hasIsolates &&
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
      // What touches nothing of an isolate needs none.
      final isFree = independent.contains(id) && (isPerThread || !hasIsolates);
      return (
        prototype: prototype,
        mutex: hasIsolates
            ? (isPerThread ? null : _exportMutex)
            : serialized && !(allReturn && isFree) && !ordered.contains(id)
            ? _exportMutex
            : null,
        wordLock: wordLocks,
        reentrantHeap: heap && reentrant,
        rewinds: rewinds.contains(id),
        isolate: !hasIsolates || isFree
            ? .current
            : context
            ? .ofContext
            : isPerThread
            ? .hostThread
            : .libraryRoot,
        isOfLibrary: hasIsolates && !isFree,
        reaps: startsWorkers,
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
          !entry.isOfLibrary &&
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
      openHost: 0,
      openThreadHost: 0,
      reapWorkers: 0,
      threadValue: 1,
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
          space: _libraryUse(
            isPerThread: plan.isPerThread,
            isShared: plan.isShared,
          ).space,
        );

  NativeObject _libraryObject(
    _CompiledCode code,
    _CEntries entries, {
    required _Bindings bindings,
    required Map<int, HeapLayout> layouts,
    required bool collectsAlways,
    required List<Uint8List> runtime,
  }) {
    final isolates = entries.plan.isolates;
    final isolated = isolates?.offsets ?? const <String, int>{};
    final heap = _libraryHeap(layouts, bindings, entries.plan, collectsAlways);
    entries.standalone();
    final names = entries.names.keys.toList()..sort();
    code.fragments.addAll(entries.wrappers);
    if (heap != null && isolates == null) {
      final imports = entries.plan.resources ? code.imports : <String>{};
      code.fragments.add(_releaseHeap(target, entries.plan, imports));
    }
    final (called, places) = _serveLibrary(code, entries.plan);
    isaOf(target).pack(code.fragments);
    final image = _assembleProgram(
      target,
      code,
      anchor: code.fragments.first.symbol,
      heap: heap,
      hostLinked: true,
      isolated: isolated,
      runtime: runtime,
      hosts: entries.plan.hosts(symbols),
    );
    final initial = isolates == null
        ? (bindings.length > 0 ? bindings.storage() : null)
        : bindings.template(isolates);
    called.addAll(initial?.references.values ?? const []);
    final (plain, pointers) = _constantData(target, called, _pool, {
      ...image.constants,
      ...?_functionLabels?.data(called, image.text),
    });
    final object = NativeObject(
      image.text,
      exports: {for (final name in names) name: entries.names[name]!},
      finalizer:
          (heap != null || isolates != null) && hostOf(target).hasOwnServices
          ? _serviceSymbol(isolates == null ? _release : closeHosts)
          : null,
      constants: plain,
      tables: _tables,
      zeroFill: {...image.zeroFill, ...places, ..._runtimeStorage(called)},
      objects: {
        isolates == null ? bindingData : isolateTemplate: ?initial,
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
    _ExportPlan plan,
  ) {
    final isolates = plan.isolates;
    final isolated = isolates?.offsets ?? const <String, int>{};
    Fragment compile(LirFunction f) => _compileService(
      target,
      f,
      code.imports,
      (id) => symbols[id] ?? _serviceSymbol(id),
      isolated: isolated,
      hostLinked: true,
    );
    if (plan._watches) {
      final body = watchProcessEnd(
        isDarwin: plan.host == .darwin,
        isShared: plan.isShared,
      );
      code.fragments.add(compile(body));
    }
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
      library: plan.library,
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
