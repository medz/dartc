part of '../dartc_driver.dart';

_ManagedHeap? _managedHeap(
  Map<int, HeapLayout>? layouts,
  Set<String> called,
  _Bindings bindings, {
  required bool always,
}) => layouts == null
    ? null
    : _ManagedHeap(
        layouts,
        everyAllocation: always,
        roots: HeapRoots(
          suspended: called.contains(_serviceSymbol(enterC))
              ? suspendedFrames
              : null,
          globals: bindings.roots,
        ),
      );

Map<String, int> _runtimeStorage(Set<String> called) => {
  if (called.contains(suspendedFrames)) suspendedFrames: 8,
  if (called.contains(callbackOwner)) callbackOwner: 8,
  if (called.contains(isolateKey)) isolateKey: 8,
  if (called.contains(signalStack)) signalStack: signalStackBytes,
};

/// Consumes the selected bodies once, without retaining source units.
typedef EmitCommand = Future<CommandImage> Function();

/// Refuses to make a library of [kind], or an executable without one, for a
/// [target] that has none.
void checkOutput(Target target, LibraryKind? kind) {
  if (target.makes(kind)) return;
  final output = kind == null ? 'an executable' : 'a ${kind.name} library';
  throw Refusal('$output for ${target.label.replaceAll('_', '-')}');
}

extension on _Codegen {
  String _symbol(Declaration id) => symbols[id] ?? _serviceSymbol(id);

  /// The most bytes that a line of the program has, if that is known.
  int? _lineBytes(Iterable<MirFunction> bodies) =>
      simplifies && bodies.any((f) => f.callees.contains(consoleLine))
      ? maxUtf8Argument(bodies, consoleLine, 0)
      : null;

  CallbackThread _callbackThread(Iterable<MirFunction> bodies) =>
      target.kernel == .darwin
      ? .darwin
      : target.kernel == .windows
      ? .windows
      : bodies.any(_entersC) || (_foreignCode?.needsSystem ?? false)
      ? .linuxHost
      : .linuxKernel;

  /// Whether [body] looks up a function of C, so that the C library starts the
  /// program and has to know its threads.
  bool _entersC(MirFunction body) =>
      body.callees.any((id) => id == openLibrary || _assets.owns(id));

  /// Where an executable of Linux has its only word for each thread, from the
  /// thread pointer on. The ABI puts the words of an executable right after the
  /// two of the system on ARM64, and right before the pointer on x64.
  int? _threadWord(Iterable<MirFunction> bodies) =>
      target.kernel == .linux &&
          bodies.any((f) => f.callees.contains(setThreadValue))
      ? switch (target.architecture) {
          .arm64 => 16,
          .x64 => -8,
        }
      : null;

  IsolateLayout _isolateLayout(
    _Bindings bindings,
    CallbackThread thread, {
    bool isLibrary = false,
  }) => IsolateLayout(bindings.length, host: thread, isLibrary: isLibrary);

  _AssetImage _emitAssets(_CompiledCode code, AssetDemands? demands) =>
      _assets.emit(
        code,
        demands,
        target,
        _literal,
        (fn) => _compileService(target, fn, code.imports, _symbol),
      );

  InitialGrant _grant(Declaration root) => InitialGrant(root, symbols[root]!);

  _Pool get _pool =>
      (literals: _literals, constants: constants, tables: _tables);

  _Split? _split(Features? features) => features == null
      ? null
      : _Split(target, features, symbols, _pool, _functionLabels);

  EmitCommand _command(
    Declaration root,
    Map<Declaration, MirFunction> bodies, {
    required bool hasIsolates,
    required bool callsBack,
    required Map<Declaration, CEntry> entered,
    required AssetDemands? demands,
    required String identifier,
    required bool namesFunctions,
    required bool collectsAlways,
    required Features? features,
  }) => () async {
    await _prepare([root], bodies, features: features);
    final heap = _heapLayouts(bodies.values);
    if (heap.isNotEmpty && callsBack) _nativeExits(bodies);
    final bindings = _bindingLayout(bodies.values);
    final thread = _callbackThread(bodies.values);
    final threadWord = _threadWord(bodies.values);
    final isolates = hasIsolates ? _isolateLayout(bindings, thread) : null;
    final lineBytes = _lineBytes(bodies.values);
    if (simplifies) bodies.addAll(decimalOutputs(bodies.values));
    final grants = simplifies && !collectsAlways && isolates == null;
    final grant = grants && heap.isNotEmpty ? _grant(root) : null;
    final watches = _nestsWithoutLimit(bodies);
    final arguments = _argumentsOf(bodies[root]!);
    final (code, mode, frames) = await _compile(
      [root],
      bodies,
      persistent: true,
      watches: watches,
      mode: arguments,
      everyAllocation: collectsAlways,
      bindings: bindings.offsets,
      usesHeap: heap.isNotEmpty,
      grant: grant,
      thread: thread,
      threadWord: threadWord,
      isolates: isolates,
      entered: entered,
    );
    final split = _split(features), labels = _functionLabels;
    final (object, main) = _commandObject(
      target,
      code,
      root,
      _symbol,
      assets: _emitAssets(code, demands),
      mode: mode,
      isolates: isolates,
      grant: grant,
      lineBytes: lineBytes,
      pool: _pool,
      general: general,
      labels: labels,
      bindings: bindings,
      watches: watches,
      split: split,
      layouts: heap.isEmpty || frames ? null : heap,
      collectsAlways: collectsAlways,
      tracers: _tracers,
      runtime: await _runtimeFor(
        thread == .linuxHost ? .hostedCommand : .command,
        code,
        heap,
        isolates,
      ),
    );
    final (closed, entry) = _started(object, target, main, arguments, thread);
    return linkNativeExecutable(
      _foreignCode?.joinedTo(closed) ?? closed,
      target,
      entry: entry,
      identifier: identifier,
      namesFunctions: namesFunctions,
      hasThreadWord: threadWord != null,
      assets: demands,
      modules: split?.files,
      debugFile: labels?.fileFor(target),
    );
  };
}

/// The program with all its services, and where the system starts it. Windows
/// gives no arguments and expects a program to end the process.
(NativeObject, String) _started(
  NativeObject object,
  Target target,
  String main,
  _Arguments arguments,
  CallbackThread thread,
) {
  if (target.kernel != .windows) {
    final isHosted = thread == .linuxHost;
    return (
      _closedObject(object, target, isCommand: true, isHosted: isHosted),
      main,
    );
  }
  final readsArguments = arguments == .vector;
  const called = Declaration(library: 'dartc', name: 'command');
  final body = startWindows(called, readsArguments: readsArguments);
  final entry = _serviceSymbol(windowsStart);
  final imports = <String>{};
  final code = emitNativeFunction(target, body, entry, (id) {
    if (id == called) return main;
    imports.add(_serviceSymbol(id));
    return _serviceSymbol(id);
  });
  final started = object.including([code], imports: imports);
  return (_closedObject(started, target, isCommand: true), entry);
}
