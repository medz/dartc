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
    final (code, mode, frames) = await _compile(
      [root],
      bodies,
      persistent: true,
      watches: watches,
      transfers: parallel.maximum != 0 && bodies.values.any(_movesMuch),
      mode: _argumentsOf(bodies[root]!),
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
    String symbol(Declaration id) => symbols[id] ?? _serviceSymbol(id);
    final assets = _assets.emit(
      code,
      demands,
      target,
      _literal,
      (fn) => _compileService(target, fn, code.imports, symbol),
    );
    final (object, entry) = _commandObject(
      target,
      code,
      root,
      symbol,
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
    return linkNativeExecutable(
      _closedObject(object, target),
      target,
      entry: entry,
      identifier: identifier,
      namesFunctions: namesFunctions,
      assets: demands,
    );
  };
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
