part of '../dartc_driver.dart';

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
      grant: grant,
      lineBytes: lineBytes,
      literals: _literals,
      constants: constants,
      general: general,
      bindings: bindings,
      contract: contract,
      layouts: heap.isEmpty || frames ? null : heap,
      collectsAlways: collectsAlways,
    );
    return linkNativeExecutable(
      object,
      target,
      entry: entry,
      identifier: identifier,
      namesFunctions: namesFunctions,
      opensProcess:
          !assets.namedOnly ||
          bodies.values.any((f) => f.callees.contains(openLibrary)),
    );
  };
}
