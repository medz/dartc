part of '../dartc_driver.dart';

typedef _Callbacks = ({
  int count,
  int words,
  ({Declaration sender, Declaration body})? single,
});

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
    final grant = simplifies && !collectsAlways && heap.isNotEmpty
        ? InitialGrant(root, symbols[root]!)
        : null;
    final (code, mode, frames) = await _compile(
      [root],
      bodies,
      persistent: true,
      mode: _argumentsOf(bodies.values, needsCount),
      everyAllocation: collectsAlways,
      contract: contract,
      bindings: bindings.offsets,
      usesHeap: heap.isNotEmpty,
      grant: grant,
      listener: callbacks.single,
    );
    contract?._checkBodies(symbols, code.fragments, aliases);
    return _linkCommand(
      target,
      code,
      root,
      (id) => symbols[id] ?? _serviceSymbol(id),
      mode: mode,
      grant: grant,
      lineBytes: lineBytes,
      identifier: identifier,
      namesFunctions: namesFunctions,
      literals: _literals,
      constants: constants,
      callbacks: callbacks,
      general: general,
      bindings: bindings,
      contract: contract,
      layouts: heap.isEmpty || frames ? null : heap,
      collectsAlways: collectsAlways,
    );
  };
}
