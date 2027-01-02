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

  /// A C library starts the program if it is there, and has to know its threads.
  CallbackThread _callbackThread({required bool hasCLibrary}) =>
      switch (target.kernel) {
        .darwin => .darwin,
        .windows => .windows,
        .linux => hasCLibrary ? .linuxHost : .linuxKernel,
      };

  /// Whether [body] looks up a function that the C library of Linux can have.
  bool _entersC(MirFunction body) =>
      body.callees.any((id) => id == openLibrary || _assets.owns(id));

  int? _threadWord(Iterable<MirFunction> bodies) => _threadWordOf(
    setsThread: bodies.any((f) => f.callees.contains(setThreadValue)),
  );

  /// Where an executable of Linux has its only word for each thread, from the
  /// thread pointer on. The ABI puts the words of an executable right after the
  /// two of the system on ARM64, and right before the pointer on x64.
  int? _threadWordOf({required bool setsThread}) =>
      target.kernel == .linux && setsThread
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
    final thread = _callbackThread(
      hasCLibrary: _needsCLibrary(
        _calledBy(bodies.values),
        demands,
        isCommand: true,
      ),
    );
    final threadWord = _threadWord(bodies.values);
    final isolates = hasIsolates ? _isolateLayout(bindings, thread) : null;
    final lineBytes = _lineBytes(bodies.values);
    if (simplifies) bodies.addAll(decimalOutputs(bodies.values));
    final grants = simplifies && !collectsAlways && isolates == null;
    final grant = grants && heap.isNotEmpty ? _grant(root) : null;
    // That takes a handler of signals, which a program without the runtime has
    // for itself.
    final watches = !_marked.contains(root) && _nestsWithoutLimit(bodies);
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
    return _image(
      root,
      code,
      heap: heap,
      usesHeap: heap.isNotEmpty && !frames,
      mode: mode,
      arguments: arguments,
      bindings: bindings,
      isolates: isolates,
      thread: thread,
      hasThreadWord: threadWord != null,
      watches: watches,
      grant: grant,
      lineBytes: lineBytes,
      features: features,
      demands: demands,
      identifier: identifier,
      namesFunctions: namesFunctions,
      collectsAlways: collectsAlways,
    );
  };

  /// The program that starts with [root] and has all of this [code]. Those in the
  /// [heap] are only in frames unless it [usesHeap]. With [onLinked] it soon gives
  /// way to the next one, so it is there quickly.
  Future<CommandImage> _image(
    Declaration root,
    _CompiledCode code, {
    required Map<int, HeapLayout> heap,
    required bool usesHeap,
    required _Arguments mode,
    required _Arguments arguments,
    required _Bindings bindings,
    required IsolateLayout? isolates,
    required CallbackThread thread,
    required bool hasThreadWord,
    required bool watches,
    InitialGrant? grant,
    int? lineBytes,
    Features? features,
    required AssetDemands? demands,
    required String identifier,
    required bool namesFunctions,
    required bool collectsAlways,
    LinkedOutput? onLinked,
  }) async {
    final _RuntimeUse use = thread == .linuxHost ? .hostedCommand : .command;
    final split = _split(features), labels = _functionLabels;
    final own = await _runtimeFor(use, code, heap, isolates, watches: watches);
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
      layouts: usesHeap ? heap : null,
      collectsAlways: collectsAlways,
      tracers: _tracers,
      runtime: own,
      quickly: onLinked != null,
    );
    final (closed, entry) = _started(object, target, main, arguments, thread);
    return linkNativeExecutable(
      _foreignCode?.joinedTo(closed) ?? closed,
      target,
      entry: entry,
      identifier: identifier,
      namesFunctions: namesFunctions,
      hasThreadWord: hasThreadWord,
      assets: demands,
      modules: split?.files,
      debugFile: labels?.fileFor(target),
      onLinked: onLinked,
    );
  }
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
