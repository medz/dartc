part of '../dartc_driver.dart';

/// The result of trying to build an executable entirely with SSA.
sealed class SsaCommandResult();

/// Emission no longer retains the resolver, its elements or source nodes.
final class SsaCommand(final Future<CommandImage> Function() emit)
    extends SsaCommandResult;

final class SsaCommandFallback(
  final String reason, [
  final ({String path, int line, int column})? position,
]) extends SsaCommandResult;

extension on _Codegen {
  SsaCommand _command(
    Declaration root,
    Map<Declaration, MirFunction> bodies,
    Map<int, HeapLayout> heap, {
    required bool needsCount,
    required String identifier,
    required bool namesFunctions,
    required bool collectsAlways,
    required SsaCodeContract? contract,
    required Map<Declaration, String> aliases,
  }) => SsaCommand(() async {
    final lineBytes =
        simplifies && bodies.values.any((f) => f.callees.contains(consoleLine))
        ? maxUtf8Argument(bodies.values, consoleLine, 0)
        : null;
    final bindings = _bindingLayout(bodies.values);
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
      bindings: bindings,
      usesHeap: heap.isNotEmpty,
      grant: grant,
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
      bindingBytes: bindings.length * 8,
      contract: contract,
      layouts: heap.isEmpty || frames ? null : heap,
      collectsAlways: collectsAlways,
    );
  });
}
