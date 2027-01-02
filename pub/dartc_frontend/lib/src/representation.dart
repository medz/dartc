part of '../dartc_frontend.dart';

/// The one place that decides how a static type is held. A function, method
/// or field that needs a kind asks here, and adds only facts.
extension on LibraryMir {
  /// The kind of every value of [type], or null for a family this front end
  /// does not build. A function names no targets yet.
  _Kind? _declared(DartType? type) {
    if (type == null) return null;
    final index = type.id.index;
    if (index >= _kinds.length) _kinds.length = model.types.length;
    return _kinds[index] ?? _keptKind(index, type);
  }

  _Kind? _keptKind(int index, DartType type) {
    final kind = _kindFor(type);
    return _kinds[index] = kind;
  }

  _Kind? _kindFor(DartType type) => switch (type) {
    DynamicType() || VoidType() => _Value.managed,
    NeverType() => _Value.nullValue,
    FunctionType() => _functionType(type),
    RecordType() => _recordKind(type),
    InterfaceType() => _interfaceKind(type),
    TypeParameterType(:final element) => _variableKind(element, type),
  };

  /// A type parameter that code shares stands for a scalar only if it says
  /// that it can be any.
  _Kind _variableKind(TypeParameterElement v, DartType type) {
    if (v.isAny && admitsScalars(v.bound)) return _Value.managed;
    final nullable = type.isNullable;
    return switch (_declared(v.bound)) {
      final _Instances kind => nullable ? kind.orNull : kind,
      final _Functions kind => nullable ? kind.orNull : kind,
      _ => _Value.managed,
    };
  }

  _Kind? _interfaceKind(InterfaceType type) {
    final nullable = type.isNullable;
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
      if (_isWholePointer(type)) return _Pointer(type);
      if (_admitsText(type)) return _Value.managed;
      return _objects.declared(type);
    }
    if (_isPrimitive(type.element)) {
      if (type.element.name == 'Storage') {
        // How that holds a value depends on the type.
        return nullable || type.typeArguments.single.isAny
            ? null
            : _Storage.of(_declared(type.objectShape.typeArguments.single));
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
    final kind = _objects.declared(type.objectShape)!;
    return !type.isNullable ? kind : kind.orNull;
  }

  /// Whether a String is a value of the class type [type], as of Pattern.
  bool _admitsText(InterfaceType type) =>
      type.element.library.isDartCore &&
      model.stringType.element.allSupertypes.any(
        (t) => t.element == type.element,
      );

  _Kind? _recordKind(RecordType type) {
    final fields = <_Kind>[];
    for (final t in type.fields) {
      final kind = _declared(t);
      if (kind == null) return null;
      fields.add(kind);
    }
    return _Record(
      type.positionalFields.length,
      [for (final f in type.namedFields) f.name!],
      fields,
      nullable: type.isNullable,
    );
  }

  _Kind _functionType(FunctionType type) =>
      _Functions(const [], type: _plainType(type), nullable: type.isNullable);

  DartType _plainType(DartType type) => model.promoteToNonNull(type.closure);

  /// What [method] takes as its receiver, or null if it has none. Only objects
  /// of its own shape run the code of a class, though a static type with the
  /// same arguments admits others. An extension or an extension type takes
  /// whatever its static type admits.
  _Kind? _receiverKind(_Routine method) {
    final owner = method.element.enclosingElement;
    if (owner is! InstanceElement) return null;
    final type = method.canonical.resolve(
      owner is ExtensionElement ? owner.extendedType : owner.thisType,
    );
    return type is InterfaceType &&
            owner is InterfaceElement &&
            owner is! ExtensionTypeElement
        ? _objects.receivers(type) ?? _declared(type)
        : _declared(type);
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
  /// [Function execution](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L12715-L12716)
  /// [Void](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L22879-L22886)
  _Kind _resultOf(_Routine routine) {
    final e = routine.element, type = routine.returnType;
    if (routine.isBody) return _Value.nothing;
    if (e is ConstructorElement &&
        !e.isFactory &&
        e.enclosingElement is! ExtensionTypeElement) {
      return _objects.at(type as InterfaceType).kind;
    }
    if (e is! LocalFunctionElement && e.library.takesViews && _isView(type)) {
      return _View(_objects.at(type as InterfaceType));
    }
    final kind = _declared(type);
    return switch (_creationIn(routine)) {
      final made? when kind is _Instances => _objects.at(made).kind,
      _ => kind ?? (throw const _OutsideSlice()),
    };
  }

  /// What the new object is that is all [routine] gives. Its callers then know
  /// the class behind a declared interface.
  InterfaceType? _creationIn(_Routine routine, [int depth = 0]) {
    final e = routine.element;
    if (e case GetterElement(isOriginVariable: true, :final variable?)) {
      return _creationOf(variable, routine);
    }
    if (e case ConstructorElement(redirection: (final next, final type))) {
      return _creationFrom(next, type, routine, depth);
    }
    if (e is ConstructorElement && e.id.isNone || e.isAsynchronous) {
      return null;
    }
    final body = e.body;
    if (body.isNone || isSeparate && !e.library.file.isSystem) return null;
    final source = e.source;
    return source.kind(body) == .expressionBody
        ? _creationBy(source, source.left(body), routine, depth)
        : null;
  }

  /// What the new object is that the constructor [c] gives for [type]. A
  /// factory can lead back to itself, so this follows few.
  InterfaceType? _creationFrom(
    ConstructorElement c,
    InterfaceType type,
    _Scope scope,
    int depth,
  ) {
    if (type.element is ExtensionTypeElement) return null;
    final own = scope.resolve(type) as InterfaceType;
    if (!c.isFactory) return _told(own);
    if (depth == 4) return null;
    return _creationIn(_Routine(c, own.typeArguments), depth + 1);
  }

  /// What the new object is that [variable] always holds.
  InterfaceType? _creationOf(PropertyInducingElement variable, _Scope scope) =>
      variable.isFinal && !variable.isConst && variable.hasInitializer
      ? _creationBy(variable.source, variable.initializer, scope)
      : null;

  /// The class and the type arguments in [scope] of the new object that [node]
  /// gives, if it tells them.
  InterfaceType? _creationBy(
    Source source,
    Node node,
    _Scope scope, [
    int depth = 0,
  ]) {
    final kind = source.kind(node);
    if (kind == .cascade || kind == .nullCascade) {
      return _creationBy(source, source.left(node), scope, depth);
    }
    final isCollection = kind == .list || kind == .setOrMap;
    if (!isCollection && !source.isCreation(node)) return null;
    final own = source.type(node);
    if (own is! InterfaceType) return null;
    if (!isCollection) {
      return _creationFrom(source.constructor(node, own), own, scope, depth);
    }
    final name = kind == .list
        ? '_GrowableList'
        : own.isDartCoreMap
        ? '_HashMap'
        : '_HashSet';
    final made = _objects.ownType(name, own.typeArguments);
    return _told(scope.resolve(made) as InterfaceType);
  }

  /// [made], or null if only running code can tell the class that this is.
  InterfaceType? _told(InterfaceType made) =>
      made.typeArguments.any((t) => t.isAny) ? null : made;

  /// What a field or a captured variable of [type] holds, or a field that
  /// always holds the object [made].
  _Kind? _heldKind(DartType type, {required bool late, InterfaceType? made}) {
    final declared = _declared(type);
    if (declared == null) return null;
    final kind = _Lanes.within(
      made != null && declared is _Instances
          ? _objects.at(made).kind
          : declared,
    );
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
  Site _signatureFault(ExecutableElement e) {
    final fault = e.formalParameters
        .where((p) => _declared(p.type) == null && !p.node.isNone)
        .firstOrNull;
    return (source: e.source, node: fault?.node ?? e.body);
  }
}

/// The type of the argument that the process gives a command.
bool _isArguments(DartType type) =>
    type is InterfaceType &&
    type.isDartCoreList &&
    !type.isNullable &&
    type.typeArguments.single.isDartCoreString &&
    !type.typeArguments.single.isNullable;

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
