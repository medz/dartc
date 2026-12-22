part of '../dartc_driver.dart';

typedef _Callbacks = ({
  CallbackThread thread,
  int count,
  int words,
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
    if (called.contains(callbackScalars)) callbackScalars: words * 8,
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
    required bool needsCount,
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
    _batchCallback(root, bodies, callbacks);
    final grant = simplifies && !collectsAlways && heap.isNotEmpty
        ? InitialGrant(root, symbols[root]!)
        : null;
    final watches = _nestsWithoutLimit(bodies);
    final (code, mode, frames) = await _compile(
      [root],
      bodies,
      persistent: true,
      watches: watches,
      transfers: parallel.maximum != 0 && bodies.values.any(_canSplitSlice),
      mode: _argumentsOf(bodies.values, needsCount),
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
    Declaration root,
    Map<Declaration, MirFunction> bodies,
    _Callbacks callbacks,
  ) {
    if (callbacks.single?.body case final body?) {
      final batch = deliverBatch(bodies[body]!);
      bodies[body] = simplifies && callbacks.count == 1
          ? promoteListenerCaptures(batch, root, bodies, maxValues: _maxInlined)
          : batch;
    }
  }
}

/// A unit takes at most two bytes. Two full transfer grains are necessary
/// even for a wide source. This excludes indexing and bounded short copies
/// before linking any thread support. Larger copies still decide at runtime.
bool _canSplitSlice(MirFunction body) {
  if (!body.callees.contains(sliceString)) return false;
  final ops = body.indexDefinitions();
  for (final op in ops.values) {
    if (op is! StaticCall || op.target != sliceString) continue;
    final [text, start, end] = op.arguments;
    if (ops[text] case ConstantReference(text: final s?)
        when s.length < _transferBytes) {
      continue;
    }
    final bound = switch (ops[end]) {
      IntLiteral(:final value) => value,
      IntAdd(:final left, :final right) when left == start =>
        switch (ops[right]) {
          IntLiteral(:final value) => value,
          _ => null,
        },
      _ => null,
    };
    if (bound == null || bound >= _transferBytes) return true;
  }
  return false;
}
