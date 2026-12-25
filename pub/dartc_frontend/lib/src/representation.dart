part of '../dartc_frontend.dart';

/// The one place that decides how a static type is held. A function, method
/// or field that needs a kind asks here, and adds only facts.
extension on LibraryMir {
  /// The kind of every value of [type], or null for a family this front end
  /// does not build. A function names no targets yet.
  _Kind? _declared(DartType? type) {
    if (type == null) return null;
    final facts = _Types.of(_system).at(type);
    return _kinds[facts] ??= _kindFor(facts.type);
  }

  _Kind? _kindFor(DartType type) => switch (type) {
    DynamicType() || VoidType() => _Value.managed,
    NeverType() => _Value.nullValue,
    FunctionType() => _functionType(type),
    RecordType() => _recordKind(type),
    InterfaceType() => _interfaceKind(type),
    TypeParameterType(:final element) => _variableKind(element, type),
    _ => null,
  };

  /// A type parameter that code shares never stands for a scalar.
  _Kind _variableKind(TypeParameterElement v, DartType type) {
    final nullable = type.nullabilitySuffix != .none;
    return switch (v.bound) {
      final bound? => switch (_declared(bound)) {
        final _Instances kind => nullable ? kind.orNull : kind,
        final _Functions kind => nullable ? kind.orNull : kind,
        _ => _Value.managed,
      },
      null => _Value.managed,
    };
  }

  _Kind? _interfaceKind(InterfaceType type) {
    final nullable = type.nullabilitySuffix != .none;
    if (type.isDartCoreNull) return _Value.nullValue;
    if (type.isDartCoreObject || type.isDartCoreRecord) return _Value.managed;
    if (type.isDartAsyncFutureOr) return _Value.managed;
    if (type.isDartCoreInt) {
      return nullable
          ? const _Numbers(none: true, integer: true)
          : _Value.integer;
    }
    if (type.isDartCoreDouble) {
      return nullable
          ? const _Numbers(none: true, floating: true)
          : _Value.floating;
    }
    if (type.isDartCoreNum) {
      return _Numbers(none: nullable, integer: true, floating: true);
    }
    if (type.isDartCoreBool) {
      return nullable ? _Value.optionalBoolean : _Value.boolean;
    }
    if (type.isDartCoreString) {
      return nullable ? _Value.optionalString : _Value.string;
    }
    if (type.isDartCoreFunction) {
      return _Functions(const [], type: _plainType(type), nullable: nullable);
    }
    if (_objects.elements.contains(type.element)) {
      if (_admitsText(type)) return _Value.managed;
      return _objects.declared(type);
    }
    if (_isPrimitive(type.element)) {
      if (type.element.name == 'Storage') {
        return nullable
            ? null
            : _Storage.of(_declared(_objectShape(type).typeArguments.single));
      }
      if (type.element.name == 'Suspended') {
        final [passed, result] = type.typeArguments;
        return nullable
            ? null
            : _Suspended(_passedKind(passed), _passedKind(result));
      }
      final memory = _MemoryType.named(type.element.name);
      return memory == null ? null : _Memory(memory, nullable: nullable);
    }
    return null;
  }

  /// The kind of a value of [type] that a suspended body takes or gives. Code
  /// that knows more of the type arguments holds it in the same way.
  _Kind _passedKind(DartType type) {
    if (type is! InterfaceType || !_objects.elements.contains(type.element)) {
      return _declared(type)!;
    }
    final kind = _objects.declared(_objectShape(type))!;
    return type.nullabilitySuffix == .none ? kind : kind.orNull;
  }

  /// Whether a String is a value of the class type [type], as of Pattern.
  bool _admitsText(InterfaceType type) =>
      type.element.library.isDartCore &&
      type.element.library.typeProvider.stringType.element.allSupertypes.any(
        (t) => t.element == type.element,
      );

  _Kind? _recordKind(RecordType type) {
    final fields = <_Kind>[];
    for (final t in _fieldTypes(type)) {
      final kind = _declared(t);
      if (kind == null) return null;
      fields.add(kind);
    }
    return _Record(
      type.positionalFields.length,
      [for (final f in type.namedFields) f.name],
      fields,
      nullable: type.nullabilitySuffix != .none,
    );
  }

  _Kind _functionType(FunctionType type) => _Functions(
    const [],
    type: _plainType(type),
    nullable: type.nullabilitySuffix != .none,
  );

  DartType _plainType(DartType type) =>
      _system.promoteToNonNull(_closureOf(type));

  /// What [method] takes as its receiver, or null if it has none. Only objects
  /// of its own shape run the code of a class, though a static type with the
  /// same arguments admits others.
  _Kind? _receiverKind(_Routine method) {
    final code = method.canonical;
    return switch (method.element.enclosingElement) {
      ExtensionElement(:final extendedType) => _declared(
        code.resolve(extendedType),
      ),
      InstanceElement(:final thisType) => switch (code.resolve(thisType)) {
        final InterfaceType type => _objects.receivers(type) ?? _declared(type),
        final type => _declared(type),
      },
      _ => null,
    };
  }

  /// Whether a parameter or local of [kind] keeps the facts of its argument,
  /// so that a body is built for each.
  bool _specializes(_Kind kind) =>
      kind is _Instances ||
      kind is _Functions ||
      kind is _Box ||
      kind is _Numbers ||
      kind == _Value.managed;

  /// What a call of [routine] gives. A cast may observe the object returned even
  /// through a void result.
  /// [Function execution](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12713-L12714)
  /// [Void](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L22873-L22880)
  _Kind _resultOf(_Routine routine) {
    final e = routine.element, type = routine.returnType;
    if (routine.isBody) return _Value.nothing;
    if (e is ConstructorElement &&
        !e.isFactory &&
        e.enclosingElement is! ExtensionTypeElement) {
      return _objects.at(type as InterfaceType).kind;
    }
    final kind = _declared(type);
    return switch (_creationIn(routine)) {
      final made? when kind is _Instances => _objects.at(made).kind,
      _ => kind ?? (throw const _OutsideSlice()),
    };
  }

  /// What the new object is that is all [routine] gives. Its callers then know
  /// the class behind a declared interface.
  InterfaceType? _creationIn(_Routine routine) => switch (routine.element) {
    GetterElement(isOriginVariable: true, :final variable) => _creationOf(
      variable,
      routine,
    ),
    final e => switch (_bodyOf(e)) {
      ExpressionFunctionBody(isAsynchronous: false, :final expression) =>
        _creationBy(expression, routine),
      _ => null,
    },
  };

  /// What the new object is that [variable] always holds.
  InterfaceType? _creationOf(PropertyInducingElement variable, _Scope scope) =>
      variable.isFinal
      ? _creationBy(_declarations.variables[variable]?.initializer, scope)
      : null;

  /// The class and the type arguments in [scope] of the new object that [e]
  /// gives, if it tells them.
  InterfaceType? _creationBy(Expression? e, _Scope scope) {
    final type = switch (e) {
      ListLiteral(isConst: false, :final InterfaceType staticType) =>
        _objects.ownType('_GrowableList', staticType.typeArguments),
      SetOrMapLiteral(isConst: false, :final InterfaceType staticType) =>
        _objects.ownType(
          e.isMap ? '_HashMap' : '_HashSet',
          staticType.typeArguments,
        ),
      InstanceCreationExpression(
        :final constructorName,
        :final InterfaceType staticType,
      )
          when constructorName.element?.isFactory == false &&
              staticType.element is! ExtensionTypeElement =>
        staticType,
      DotShorthandConstructorInvocation(
        :final element,
        :final InterfaceType staticType,
      )
          when element?.isFactory == false &&
              staticType.element is! ExtensionTypeElement =>
        staticType,
      _ => null,
    };
    return type == null ? null : scope.resolve(type) as InterfaceType;
  }

  /// What a field or a captured variable of [type] holds, or a field that
  /// always holds the object [made].
  _Kind? _heldKind(DartType type, {required bool late, InterfaceType? made}) {
    final declared = _declared(type);
    if (declared == null) return null;
    final kind = made != null && declared is _Instances
        ? _objects.at(made).kind
        : declared;
    return late ? _Late(kind) : kind;
  }

  /// Whether [routine] has parameters and a result this front end builds.
  bool _supports(_Routine routine, {bool resultUnused = false}) {
    final e = routine.element;
    if (e is ConstructorElement && !e.isFactory) return true;
    return (resultUnused || _declared(routine.returnType) != null) &&
        e.formalParameters.every((p) => _declared(routine.typeOf(p)) != null);
  }

  /// The kinds that [e] is built for with no caller here: those of its
  /// declaration. Other parameters acquire theirs at ordinary call sites.
  List<_Kind>? _entryKinds(ExecutableElement e) {
    final kinds = <_Kind>[];
    for (final p in e.formalParameters) {
      final kind = _isArguments(p.type)
          ? _Value.arguments
          : _isForeignObject(p.type)
          ? _Value.address
          : _declared(p.type);
      if (kind == null || _specializes(kind)) return null;
      kinds.add(kind);
    }
    return _declared(e.returnType) is _Functions ? null : kinds;
  }

  /// The first parameter without a representation, or the whole function [e].
  AstNode _signatureFault(ExecutableElement e) {
    final node = _declarations.functions[e]!;
    return node.functionExpression.parameters!.parameters
            .where((p) => _declared(p.declaredFragment!.element.type) == null)
            .firstOrNull ??
        node;
  }
}

/// The type of the argument that the process gives a command.
bool _isArguments(DartType type) =>
    type is InterfaceType &&
    type.isDartCoreList &&
    type.nullabilitySuffix == .none &&
    type.typeArguments.single.isDartCoreString &&
    type.typeArguments.single.nullabilitySuffix == .none;

/// The native entry supplies either no argument or the process argument list.
bool _commandSignature(TopLevelFunctionElement element) {
  if (element.typeParameters.isNotEmpty) return false;
  return switch (element.formalParameters) {
    [] => true,
    [FormalParameterElement(isRequiredPositional: true, :final type)] =>
      _isArguments(type),
    _ => false,
  };
}

/// The signatures of the functions of the program. Those that agree share one.
extension on LibraryMir {
  /// The lanes that hold objects follow from the kinds a body was specialized
  /// for. A function value counts even where its context is a frame address,
  /// which the collector passes over.
  CallSignature _callSignature(List<_Kind> parameters, _Kind result) =>
      _signatureOf([
        for (final kind in parameters) ...kind.lanes,
      ], result.lanes);

  CallSignature _signatureOf(List<Lane> parameters, List<Lane> results) {
    CallSignature shared() {
      final signature = CallSignature.lanes(parameters, results);
      return _signatures[signature] ??= signature;
    }

    if (parameters.length + results.length > 18) return shared();
    var key = 1;
    for (final lane in parameters) {
      key = key << 3 | lane.index + 1;
    }
    key <<= 3;
    for (final lane in results) {
      key = key << 3 | lane.index + 1;
    }
    return _shortSignatures[key] ??= shared();
  }
}
