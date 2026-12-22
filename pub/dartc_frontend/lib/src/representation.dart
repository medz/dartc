part of '../dartc_frontend.dart';

/// The one place that decides how a static type is held. A function, method
/// or field that needs a kind asks here, and adds only facts.
extension on LibraryMir {
  /// The kind of every value of [type], or null for a family this front end
  /// does not build. A function names no targets yet.
  _Kind? _declared(DartType? type) => switch (type) {
    null => null,
    DynamicType() || VoidType() => _Value.managed,
    NeverType() => _Value.nullValue,
    FunctionType() => _functionType(type),
    RecordType() => _recordKind(type),
    InterfaceType() when !_isOpen(type) => _interfaceKind(type),
    _ => null,
  };

  _Kind? _interfaceKind(InterfaceType type) {
    final nullable = type.nullabilitySuffix != .none;
    if (type.isDartCoreNull) return _Value.nullValue;
    if (type.isDartCoreObject || type.isDartCoreRecord) return _Value.managed;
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
    if (_objects.elements.contains(type.element)) {
      if (_admitsText(type)) return _Value.managed;
      final base = type.element.supertype;
      if (!nullable && (_ffi(base, 'Struct') || _ffi(base, 'Union'))) {
        return _Value.aggregate;
      }
      return _objects.declared(type);
    }
    if (_isPrimitive(type.element)) {
      final memory = _MemoryType.named(type.element.name);
      return memory == null ? null : _Memory(memory, nullable: nullable);
    }
    return nullable ? null : _libraryKind(type);
  }

  /// Whether a String is a value of the class type [type], as of Pattern.
  bool _admitsText(InterfaceType type) =>
      type.element.library.isDartCore &&
      type.element.library.typeProvider.stringType.element.allSupertypes.any(
        (t) => t.element == type.element,
      );

  _Kind? _libraryKind(InterfaceType type) {
    if (_ffi(type, 'Pointer')) {
      return _nativeCallback(type.typeArguments.single)
          ? _Value.nativeCallback
          : _Value.nativeAddress;
    }
    if (_ffi(type, 'DynamicLibrary')) return _Value.nativeLibrary;
    if (_ffi(type, 'NativeFinalizer')) return _WeakHandle(type);
    if (!type.element.library.isDartCore) return null;
    if (type.isDartCoreList) return entry == null ? null : _listOf(type);
    return switch (type.element.name) {
      'WeakReference' || 'Expando' || 'Finalizer' =>
        _objects.declared(type.typeArguments.single) == null
            ? null
            : _WeakHandle(type),
      'Function' => const _Functions([]),
      'Symbol' => _Value.symbol,
      'Invocation' => _Value.invocation,
      _ => null,
    };
  }

  _Kind? _recordKind(RecordType type) {
    final fields = <_Kind>[];
    for (final t in _fieldTypes(type)) {
      final kind = _declared(t);
      if (kind == null ||
          !_representable(kind) &&
              kind is! _ListOf &&
              kind is! _Memory &&
              kind is! _Record) {
        return null;
      }
      fields.add(kind);
    }
    return _Record(
      type.positionalFields.length,
      [for (final f in type.namedFields) f.name],
      fields,
      nullable: type.nullabilitySuffix != .none,
    );
  }

  _Kind? _functionType(FunctionType type) {
    if (type.nullabilitySuffix != .none) return null;
    if (type.typeParameters.isNotEmpty) return null;
    final result = type.returnType;
    if (type.formalParameters case [
      FormalParameterElement(isRequiredPositional: true, type: final arg),
    ]) {
      if (_voidPointer(result) && _int(arg)) return _Value.allocate;
      if (result is VoidType && _voidPointer(arg)) return _Value.free;
    }
    bool simple(DartType t) => t is! FunctionType && _declared(t) != null;
    return simple(result) && type.formalParameters.every((p) => simple(p.type))
        ? const _Functions([])
        : null;
  }

  _ListOf? _listOf(DartType type) {
    if (type is! InterfaceType || !type.isDartCoreList) return null;
    if (type.nullabilitySuffix != .none) return null;
    final item = _declared(type.typeArguments.single);
    return item is _ListOf || item != null && _representable(item)
        ? _ListOf(type, item!)
        : null;
  }

  /// Whether a parameter or local of [kind] keeps the facts of its argument,
  /// so that a body is built for each.
  bool _specializes(_Kind kind) =>
      kind is _Instances ||
      kind is _WeakHandle ||
      kind is _Functions ||
      kind is _ListOf ||
      kind == _Value.invocation ||
      kind == _Value.managed;

  /// What a call of [e] gives. A cast may observe the object returned even
  /// through a void result, which a library has no general words for.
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
    if (kind is _Functions) return _Functions([_closures.factory(routine)]);
    if (kind == _Value.managed && entry == null) {
      if (type is VoidType) return _Value.nullValue;
      if (e is MethodElement) return _Value.integer;
      throw const _OutsideSlice();
    }
    return kind ?? (throw const _OutsideSlice());
  }

  /// The word or words a field holds. A library has no general words, text
  /// or lists, so its objects hold ints and other objects.
  _Kind? _fieldKind(DartType type, {required bool late}) {
    final kind = _fieldValue(type);
    return late && kind != null ? _Late(kind) : kind;
  }

  _Kind? _fieldValue(DartType type) {
    final kind = _declared(type);
    if (kind == _Value.integer || kind is _Instances) return kind;
    return entry != null &&
            kind != null &&
            (kind is _ListOf ||
                kind is _Memory ||
                kind is _Record ||
                _representable(kind))
        ? kind
        : null;
  }

  /// What a captured variable of [type] holds in the shared environment. A
  /// library has only scalars there.
  _Kind? _captureKind(DartType type, {required bool late}) {
    final kind = _declared(type);
    if (kind == null) return null;
    final scalar = kind.lanes.every((lane) => !lane.traced);
    final held =
        _representable(kind) && (scalar || entry != null) ||
        kind is _ListOf ||
        kind is _Memory ||
        kind is _Record;
    if (!held) return null;
    return late ? _Late(kind) : kind;
  }

  /// Whether [routine] has parameters and a result this front end builds.
  bool _supports(_Routine routine, {bool resultUnused = false}) {
    final command = entry != null, e = routine.element;
    if (e is ConstructorElement && !e.isFactory) return true;
    final type = routine.returnType;
    bool parameter(FormalParameterElement p) =>
        switch (_declared(routine.typeOf(p))) {
          null => false,
          _ when command => true,
          _Value.integer => true,
          _Value.floating ||
          _Value.invocation ||
          _Value.managed ||
          _Functions() ||
          _Instances() => p.isRequired,
          final kind => p.isRequired && kind is _Record,
        };
    bool result() => switch (_declared(type)) {
      null => false,
      _Record() => true,
      final kind when command =>
        _representable(kind) ||
            kind is _ListOf ||
            kind is _Memory ||
            kind is _WeakHandle ||
            kind is _Functions,
      _Value.integer ||
      _Value.floating ||
      _Value.boolean ||
      _Functions() ||
      _Instances() => true,
      _Value.managed => type is VoidType || e is MethodElement,
      _ => false,
    };
    return (resultUnused || result()) && e.formalParameters.every(parameter);
  }

  /// The kinds that [e] is built for with no caller here: those of its
  /// declaration. Other parameters acquire theirs at ordinary call sites.
  List<_Kind>? _entryKinds(ExecutableElement e) {
    final kinds = <_Kind>[];
    for (final p in e.formalParameters) {
      final kind = _isArguments(p.type) ? _Value.stringList : _declared(p.type);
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
  final result = element.returnType;
  if (result is! VoidType && result is! DynamicType ||
      element.typeParameters.isNotEmpty) {
    return false;
  }
  return switch (element.formalParameters) {
    [] => true,
    [FormalParameterElement(isRequiredPositional: true, :final type)] =>
      _isArguments(type),
    _ => false,
  };
}

/// The lanes that hold objects follow from the kinds a body was specialized
/// for. A function value counts even where its context is a frame address,
/// which the collector passes over.
CallSignature _callSignature(List<_Kind> parameters, _Kind result) =>
    .lanes([for (final kind in parameters) ...kind.lanes], result.lanes);
