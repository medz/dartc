part of '../dartc_driver.dart';

ManagedHeap? _managedHeap(
  Map<int, HeapLayout>? layouts,
  Set<String> called,
  _Bindings bindings, {
  required bool always,
}) => layouts == null
    ? null
    : ManagedHeap(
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

final class SsaRefusal(
  final String reason, [
  final ({String path, int line, int column})? position,
]) implements Exception;

/// Refuses to make a library of [kind], or an executable without one, for a
/// [target] that has none.
void checkOutput(Target target, LibraryKind? kind) {
  if (target.makes(kind)) return;
  final output = kind == null ? 'an executable' : 'a ${kind.name} library';
  throw SsaRefusal('$output for ${target.label.replaceAll('_', '-')}');
}

extension on _Codegen {
  String _symbol(Declaration id) => symbols[id] ?? _serviceSymbol(id);

  EmitCommand _command(
    Declaration root,
    Map<Declaration, MirFunction> bodies,
    Map<int, HeapLayout> heap, {
    required CallbackThread thread,
    required IsolateLayout? isolates,
    required Map<Declaration, CEntry> entered,
    required _Bindings bindings,
    required AssetDemands? demands,
    required String identifier,
    required bool namesFunctions,
    required bool collectsAlways,
    required SsaCodeContract? contract,
    required Map<Declaration, String> aliases,
  }) => () async {
    final lineBytes =
        simplifies && bodies.values.any((f) => f.callees.contains(consoleLine))
        ? maxUtf8Argument(bodies.values, consoleLine, 0)
        : null;
    if (simplifies) bodies.addAll(decimalOutputs(bodies.values));
    final grant =
        simplifies && !collectsAlways && heap.isNotEmpty && isolates == null
        ? InitialGrant(root, symbols[root]!)
        : null;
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
      contract: contract,
      bindings: bindings.offsets,
      usesHeap: heap.isNotEmpty,
      grant: grant,
      thread: thread,
      isolates: isolates,
      entered: entered,
    );
    contract?._checkBodies(symbols, code.fragments, aliases);
    final assets = _assets.emit(
      code,
      demands,
      target,
      _literal,
      (fn) => _compileService(target, fn, code.imports, _symbol),
    );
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
      literals: _literals,
      constants: constants,
      general: general,
      labels: _functionLabels,
      bindings: bindings,
      contract: contract,
      watches: watches,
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
  if (target.kernel != .windows) return (_closedObject(object, target), main);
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
  return (_closedObject(started, target), entry);
}

/// Whether [body] moves a range that a worker could share. A bounded copy
/// needs no thread support. Others still decide when they run.
bool _movesMuch(MirFunction body) {
  final ops = body.indexDefinitions();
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
