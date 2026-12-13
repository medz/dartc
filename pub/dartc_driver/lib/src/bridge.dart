part of '../dartc_driver.dart';

/// What a separately owned artifact links from a compilation: the symbols of
/// the entries that share no state with it, by the declarations it calls, and
/// the tag of each class whose objects they take or return. The artifact gives
/// its objects of these classes these tags, and lays out their fields as this
/// compiler does.
typedef Bridge = ({
  Map<Declaration, String> symbols,
  Map<InterfaceElement, int> classTags,
});

/// A compilation that an artifact links nothing from.
const Bridge noBridge = (symbols: {}, classTags: {});

/// Whether [element] takes or returns other than integers.
bool _passesObjects(ExecutableElement element) {
  bool isInt(DartType type) =>
      type.isDartCoreInt && type.nullabilitySuffix == .none;
  return !isInt(element.returnType) ||
      !element.formalParameters.every((p) => isInt(p.type));
}

/// Selects bridge bodies after the mixed caller has eliminated unused calls.
/// The source resolver and the rest of its compilation plan can be released
/// before the caller starts generating machine code.
final class BridgeCompiler._(
  final _Codegen _code,
  final Map<Declaration, MirFunction> _bodies,
  final Iterable<Declaration> _entries,
  final Map<Declaration, String> _symbols,
  final bool _executable,
) {
  CompiledCode compile(Iterable<String> names, {SsaCodeContract? contract}) {
    final imports = names.toSet();
    final roots = _entries.where((id) => imports.contains(_code.symbols[id]));
    final result = _code._compile(
      roots,
      _reachable(_bodies, roots),
      persistent: _executable,
      contract: contract,
      checkBridgeStack: true,
      transfers: imports.contains(_serviceSymbol(moveMemory)),
    );
    contract?._checkBodies(_code.symbols, result.fragments, _symbols);
    return result;
  }
}
