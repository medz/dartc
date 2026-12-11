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
