part of '../dartc_driver.dart';

typedef _Callbacks = ({
  CallbackThread thread,
  int count,
  ({Declaration sender, Declaration body})? single,
});

extension on _Callbacks {
  LirFunction? sender(Declaration id) => single?.sender == id
      ? postMessage(linux: thread.linux, sender: id)
      : null;

  HeapRoots roots(Set<String> called, _Bindings bindings) => HeapRoots(
    suspended: called.contains(suspendedFrames) ? suspendedFrames : null,
    globals: [
      ...bindings.roots,
      if (called.contains(callbackRoots))
        (symbol: callbackRoots, first: 0, count: count),
    ],
  );

  Map<String, int> storage(Set<String> called) => {
    if (called.contains(suspendedFrames)) suspendedFrames: 8,
    if (called.contains(callbackRoots)) callbackRoots: count * 8,
    if (called.contains(_serviceSymbol(openCallback)))
      callbackState: callbackBytes(count)
    else if (called.contains(callbackState))
      callbackState: 8,
    if (called.contains(callbackInbox)) callbackInbox: callbackInboxBytes,
    if (called.contains(_hwcap)) _hwcap: 8,
    if (called.contains(signalStack)) signalStack: signalStackBytes,
  };
}

/// Consumes the selected bodies once, without retaining source units.
typedef EmitCommand = Future<CommandImage> Function();

final class SsaRefusal(
  final String reason, [
  final ({String path, int line, int column})? position,
]) implements Exception;

extension on _Codegen {
  EmitCommand _command(
    Declaration root,
    Map<Declaration, MirFunction> bodies,
    Map<int, HeapLayout> heap, {
    required _Callbacks callbacks,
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
    _batchCallback(bodies, callbacks);
    final grant = simplifies && !collectsAlways && heap.isNotEmpty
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
      callbacks: callbacks,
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
    final (object, entry, capabilities) = _commandObject(
      target,
      code,
      root,
      symbol,
      assets: assets,
      mode: mode,
      grant: grant,
      lineBytes: lineBytes,
      literals: _literals,
      constants: constants,
      callbacks: callbacks,
      general: general,
      labels: _functionLabels,
      bindings: bindings,
      contract: contract,
      watches: watches,
      layouts: heap.isEmpty || frames ? null : heap,
      collectsAlways: collectsAlways,
    );
    return linkNativeExecutable(
      _closedObject(object, target, command: true),
      target,
      entry: entry,
      capabilities: capabilities,
      identifier: identifier,
      namesFunctions: namesFunctions,
      assets: demands,
    );
  };

  /// A listener's body takes a whole batch of messages at a time.
  void _batchCallback(
    Map<Declaration, MirFunction> bodies,
    _Callbacks callbacks,
  ) {
    if (callbacks.single?.body case final body?) {
      bodies[body] = deliverBatch(bodies[body]!);
    }
  }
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
