part of '../dartc_frontend.dart';

extension on LibraryMir {
  Declaration _request(ExecutableElement e, List<_Kind> args) {
    final id = _instance(e, args);
    signatures?[id] = args.length;
    // An integer leaf has the same body in both ABIs. Other functions
    // can select different calls or inspect a private heap layout.
    final private =
        _closed &&
        !(args.every((k) => k == _Value.integer) &&
            _int(e.returnType) &&
            _nonthrowingLeaf(e));
    if (_requested.add((id, private))) {
      declarations[id] = e;
      _representations(id, args, e, listParameters, scalarFunctions);
      _pending.add((id, args));
    }
    if (!_closed && _shared(e, args)) _external[id] = e;
    return id;
  }

  Iterable<List<_Kind>> _entries(
    ExecutableElement e,
    bool executable,
    bool exported,
  ) sync* {
    if (!_declaration(e)) return;
    final kinds = exported || _canBuild(e, executable)
        ? _declaredKinds(e, _objects)
        : null;
    final receiver = _hasReceiver(e)
        ? _objects.closed((e.enclosingElement as InterfaceElement).thisType)
        : null;
    if (_hasReceiver(e) && receiver == null) return;
    if (kinds != null) yield [?receiver, ...kinds];
    if (exported) return;
    if (_referenceEntry(e, kinds) case final shared?) {
      yield [?receiver, ...shared];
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
    if (kind == null ||
        kind is _Value && _specialized(kind) && kind != _Value.stringList) {
      return null;
    }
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
List<_Kind>? _referenceEntry(ExecutableElement e, List<_Kind>? local) {
  if (e.typeParameters.isNotEmpty || e.returnType is NeverType) {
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
  /// A cast may observe the object returned even through a void result.
  /// [Function execution](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12713-L12714)
  /// [Void](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L22873-L22880)
  void _voidReturn(Expression expression) {
    final kind = _kind(expression);
    final result = _expression(expression, passing: true);
    if (_inspects && _representable(kind)) {
      _exit(_toGeneral(result, kind));
    } else if (kind == _Value.integer) {
      _exit(_asObject(result));
    } else if (kind is _Instances ||
        kind == _Value.managed ||
        kind == _Value.nullValue ||
        expression.staticType is VoidType) {
      _exit(result);
    } else {
      throw const _OutsideSlice();
    }
  }

  /// Use a normal direct call when both signatures describe the same
  /// machine words. No implicit conversion or hidden type argument may be
  /// needed at this boundary.
  ValueId _managedCall(
    ExecutableElement target,
    ArgumentList list,
    List<_Kind> kinds,
  ) {
    if (_catchBits != 0 || target.library.isInSdk) throw const _OutsideSlice();
    final args = <_Argument>[];
    for (final argument in list.arguments) {
      final value = argument.argumentExpression;
      final type = argument.correspondingParameter!.type;
      final offered = _kind(value), required = _representation(type);
      if (offered != required &&
              !(required == _Value.managed &&
                  (offered is _Instances || offered == _Value.nullValue)) ||
          !element.library.typeSystem.isSubtypeOf(value.staticType!, type)) {
        throw const _OutsideSlice();
      }
      args.add((
        name: argument is NamedArgument ? argument.name.lexeme : null,
        kind: required,
        value: _expression(value, passing: true),
      ));
    }
    // The declared entry takes exactly the words checked above. An opaque
    // reference cannot establish assignability at any other call site.
    final bound = _orderedArguments(target, args);
    return _define(
      StaticCall(request(target, kinds), [
        for (final a in bound) a.value,
      ], signature: _callSignature(target, kinds, closed: sources._closed)),
    );
  }
}
