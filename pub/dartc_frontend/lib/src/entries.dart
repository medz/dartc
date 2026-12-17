part of '../dartc_frontend.dart';

extension on LibraryMir {
  Iterable<List<_Kind>> _entries(ExecutableElement e, bool executable) sync* {
    if (!_declaration(e)) return;
    final kinds = _canBuild(e, executable) ? _declaredKinds(e, _objects) : null;
    if (kinds != null) {
      if (!_hasReceiver(e)) {
        yield kinds;
      } else if (_objects.closed(
            (e.enclosingElement as InterfaceElement).thisType,
          )
          case final receiver?) {
        yield [receiver, ...kinds];
      }
    }
    if (e is TopLevelFunctionElement) {
      if (_referenceEntry(e, kinds) case final shared?) yield shared;
    }
  }

  /// Only a physical argument with its declared representation may cross.
  /// In particular a frame closure, a native address and an exception result
  /// area are not general Dart references.
  bool _shared(ExecutableElement e, List<_Kind> actual) {
    if (!_declaration(e)) return false;
    final offset = _hasReceiver(e) ? 1 : 0;
    if (actual.length != offset + e.formalParameters.length ||
        offset != 0 && actual.first is! _Instances) {
      return false;
    }
    for (final (i, p) in e.formalParameters.indexed) {
      final kind = actual[i + offset];
      if ((kind is _Instances ? _Value.managed : kind) !=
          _representation(p.type)) {
        return false;
      }
    }
    final result = e.returnType;
    return result is VoidType ||
        _representation(result) != .managed ||
        actual.contains(_Value.managed) ||
        _objects.closed(result) != null;
  }
}

/// A concrete method takes one receiver, after the caller has dispatched.
/// Runtime type arguments and covariant entry checks need a different entry.
bool _declaration(ExecutableElement e) {
  if (e.library.isInSdk || e.isExternal || e.typeParameters.isNotEmpty) {
    return false;
  }
  if (e is TopLevelFunctionElement) return true;
  if (e.enclosingElement case final ClassElement owner) {
    return e is! ConstructorElement &&
        !e.isAbstract &&
        owner.typeParameters.isEmpty &&
        !e.formalParameters.any((p) => p.isCovariant) &&
        !(e is PropertyAccessorElement && e.isOriginVariable);
  }
  return false;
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
      e.returnType is NeverType ||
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

extension on _Builder {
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
    return _define(
      StaticCall(
        request(target, kinds),
        args,
        signature: _callSignature(target, kinds),
      ),
    );
  }
}
