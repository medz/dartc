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
          suspended: called.contains(_serviceSymbol(suspendNative))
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

final class Refusal(
  final String reason, [
  final ({String path, int line, int column})? position,
]) implements Exception;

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
      : bodies.any((f) => f.callees.contains(openLibrary))
      ? .linuxHost
      : .linuxKernel;

  IsolateLayout _isolateLayout(_Bindings bindings, CallbackThread thread) =>
      IsolateLayout(
        bindings.length,
        hasTemplate: bindings.template != null,
        host: thread,
      );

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
    required Set<Declaration> requiredBodies,
    required Map<Declaration, String> aliases,
    required Set<Declaration> named,
    required Features? features,
  }) => () async {
    _prepare([root], bodies, named: named, features: features);
    entered.removeWhere((id, _) => !bodies.containsKey(id));
    final heap = _heapLayouts(bodies.values);
    if (heap.isNotEmpty && callsBack) _nativeExits(bodies);
    final bindings = _bindingLayout(bodies.values);
    final thread = _callbackThread(bodies.values);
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
      transfers: parallel.maximum != 0 && bodies.values.any(_movesMuch),
      mode: arguments,
      everyAllocation: collectsAlways,
      requiredBodies: requiredBodies,
      bindings: bindings.offsets,
      usesHeap: heap.isNotEmpty,
      grant: grant,
      thread: thread,
      isolates: isolates,
      entered: entered,
    );
    _checkBodies(requiredBodies, symbols, code.fragments, aliases);
    final assets = _emitAssets(code, demands);
    final split = _split(features);
    final (object, main) = _commandObject(
      target,
      code,
      root,
      _symbol,
      assets: assets,
      mode: mode,
      isolates: isolates,
      grant: grant,
      lineBytes: lineBytes,
      pool: _pool,
      general: general,
      labels: _functionLabels,
      bindings: bindings,
      watches: watches,
      split: split,
      layouts: heap.isEmpty || frames ? null : heap,
      collectsAlways: collectsAlways,
    );
    final (closed, entry) = _started(object, target, main, arguments);
    return linkNativeExecutable(
      closed,
      target,
      entry: entry,
      identifier: identifier,
      namesFunctions: namesFunctions,
      assets: demands,
      modules: split?.files,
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
) {
  if (target.kernel != .windows) {
    return (_closedObject(object, target, isCommand: true), main);
  }
  final readsArguments = arguments == .vector;
  const called = (library: 'dartc', name: 'command');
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

/// Whether [body] moves a range that a worker could share. A bounded copy
/// needs no thread support. Others still decide when they run.
bool _movesMuch(MirFunction body) {
  final ops = body.operations;
  return ops.values.any(
    (op) => switch (op) {
      CopySpan(:final count) => switch (ops[count]) {
        IntLiteral(:final value) => value >= 2 * _transferBytes,
        _ => true,
      },
      _ => false,
    },
  );
}

/// Throws unless [fragments] have each of the [requiredBodies].
void _checkBodies(
  Set<Declaration> requiredBodies,
  Map<Declaration, String> symbols,
  Iterable<Fragment> fragments,
  Map<Declaration, String> aliases,
) {
  final emitted = {for (final fragment in fragments) fragment.symbol};
  for (final body in requiredBodies) {
    if (emitted.contains(symbols[body] ?? aliases[body])) continue;
    throw StateError(
      'The code has no body for ${body.name} in ${body.library}.',
    );
  }
}
