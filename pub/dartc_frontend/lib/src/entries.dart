part of '../dartc_frontend.dart';

extension on _FunctionSources {
  Iterable<List<_Kind>> _entries(
    TopLevelFunctionElement e,
    bool executable,
  ) sync* {
    final kinds = signature(e, executable) ? _declaredKinds(e, objects) : null;
    if (kinds != null) yield kinds;
    if (_referenceEntry(e, kinds) case final shared?) yield shared;
  }
}

/// The representations that [e] is built for with no caller here: those of
/// its declaration, where an object parameter takes every object its type
/// allows. Other parameters acquire theirs at ordinary call sites.
List<_Kind>? _declaredKinds(ExecutableElement e, _Objects objects) {
  if (_valueType(e.returnType) == _Value.function) return null;
  final kinds = <_Kind>[];
  for (final p in e.formalParameters) {
    final value = _valueType(p.type);
    final kind = value == _Value.instance ? objects.closed(p.type) : value;
    if (kind == null || kind is _Value && _specialized(kind)) return null;
    kinds.add(kind);
  }
  return kinds;
}

/// The ABI has three unboxed types. Every other value crosses as a single
/// traced word, including a record or a closure used only as a value.
_Value _representation(DartType type) {
  final erased = type.extensionTypeErasure;
  if (erased.nullabilitySuffix == .none) {
    if (erased.isDartCoreInt) return .integer;
    if (erased.isDartCoreDouble) return .floating;
    if (erased.isDartCoreBool) return .boolean;
  }
  return .managed;
}

/// Closed classes already have a shared representation. For other references
/// build a distinct entry so a local caller can still use its specialization.
List<_Kind>? _referenceEntry(TopLevelFunctionElement e, List<_Kind>? local) {
  if (e.typeParameters.isNotEmpty ||
      e.returnType is VoidType ||
      e.returnType is NeverType ||
      _representation(e.returnType) != .managed ||
      e.formalParameters.any((p) => !p.isRequiredPositional)) {
    return null;
  }
  final types = [for (final p in e.formalParameters) _representation(p.type)];
  if (!types.contains(_Value.managed)) return null;
  if (local != null &&
      local.every(
        (t) =>
            t is _Instances ||
            t == _Value.integer ||
            t == _Value.floating ||
            t == _Value.boolean,
      )) {
    return null;
  }
  return types;
}

/// A bridge entry must use the representation its callers know.
bool _hasBridgeAbi(
  ExecutableElement e,
  MirFunction body,
  _Objects objects,
  List<_Kind> types,
) {
  bool passes(DartType type) =>
      _representation(type) != .managed || objects.closed(type) != null;
  return e.enclosingElement is LibraryElement &&
      !e.library.isInSdk &&
      body.parameters.length == e.formalParameters.length &&
      e.formalParameters.every((p) => p.isRequiredPositional) &&
      (types.contains(_Value.managed) ||
          passes(e.returnType) &&
              e.formalParameters.every((p) => passes(p.type))) &&
      body.blocks.every(
        (b) => b.definitions.every((d) => isNonthrowingScalarOp(d.$2)),
      );
}

extension on _Builder {
  bool _sharedWords(TopLevelFunctionElement e, List<_Kind> types) {
    final words = _referenceEntry(e, null);
    return words != null &&
        types.length == words.length &&
        sources.objects.closed(e.returnType) != null &&
        types.indexed.every(
          (p) => words[p.$1] == _Value.managed
              ? p.$2 is _Instances
              : p.$2 == words[p.$1],
        );
  }

  /// Use a normal direct call when both signatures describe the same
  /// machine words. No implicit conversion or hidden type argument may be
  /// needed at this boundary.
  ValueId _managedCall(
    TopLevelFunctionElement target,
    ArgumentList list,
    List<_Kind> kinds,
  ) {
    if (list.arguments.length != kinds.length ||
        _catchBits != 0 ||
        target.library.isInSdk) {
      throw const _OutsideSlice();
    }
    final args = <ValueId>[];
    for (final (i, argument) in list.arguments.indexed) {
      if (argument is! Expression) throw const _OutsideSlice();
      final kind = _kind(argument);
      final type = target.formalParameters[i].type;
      if (kind != kinds[i] &&
              !(kinds[i] == _Value.managed && kind is _Instances) ||
          !element.library.typeSystem.isSubtypeOf(argument.staticType!, type)) {
        throw const _OutsideSlice();
      }
      args.add(_expression(argument, passing: true));
    }
    final id = request(target, kinds);
    sources.managedCalls[id] = target;
    return _define(
      StaticCall(id, args, signature: _callSignature(target, kinds)),
    );
  }
}
