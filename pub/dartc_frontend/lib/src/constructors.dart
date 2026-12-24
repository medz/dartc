part of '../dartc_frontend.dart';

/// The fields of an object that does not exist yet, and what runs on it once
/// it does, from the last superclass to the class itself.
final class _Construction(final Map<_FieldOf, _Field> places) {
  final fields = <_FieldOf, _Typed>{};
  final bodies = <void Function(_Typed object)>[];
}

extension on _Builder {
  _Typed _construct(InstanceCreationExpression node) {
    _checkTypeLoaded(node.constructorName.type);
    return _constructed(
      node.constructorName.element,
      node,
      node.argumentList,
      constant: node.isConst,
    );
  }

  _Typed _constructed(
    ConstructorElement? named,
    Expression node,
    ArgumentList list, {
    required bool constant,
  }) {
    var c = named?.baseElement;
    if (c == null) throw const _OutsideSlice();
    if (constant) return _constant(node.computeConstantValue()?.value);
    if (_isForeign(c) && c.name == 'codeAsset') {
      final id = list.arguments.single.argumentExpression;
      if (_codeAsset(node.staticType!, id) case final known?) return known;
    }
    if (_isForeign(c) && c.isExternal) {
      final made = scope.resolve(node.staticType!) as InterfaceType;
      return _foreignCall(c, made.typeArguments, list);
    }
    if (_declared(node.staticType) case final _Storage kind) {
      final args = [for (final a in _arguments(list)) a.value];
      return _createStorage(kind, c.name, args);
    }
    if (_MemoryType.named(c.enclosingElement.name) case final type?
        when _isPrimitive(c)) {
      final args = [for (final a in _arguments(list)) a.value];
      return _newMemory(type, c.name, args);
    }
    if (c.isExternal && _Observer.of(c.enclosingElement) != null) {
      final type = scope.resolve(node.staticType!) as InterfaceType;
      return _observe(type, [for (final a in _arguments(list)) a.value]);
    }
    final target = _Routine(c, [
      for (final t in (node.staticType as InterfaceType).typeArguments)
        scope.resolve(t),
    ]);
    return _instantiate(target, _bindArguments(target, _arguments(list)));
  }

  /// The constructor that a redirecting factory hands its arguments to.
  /// [Redirecting factories](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L4738-L4751)
  _Routine _redirection(_Routine factory, ConstructorElement next) => _Routine(
    next.baseElement,
    [for (final t in next.returnType.typeArguments) factory.resolve(t)],
  );

  /// Direct calls and constructor tear-offs build the same object. A small
  /// one is built where it is wanted.
  _Typed _instantiate(_Routine target, List<_Typed> args) {
    final c = target.element as ConstructorElement;
    if (c.isFactory) {
      final next = c.redirectedConstructor;
      if (next == null) return _staticCall(target, args);
      final to = _redirection(target, next);
      final passed = [
        for (final (i, p) in c.formalParameters.indexed)
          (name: p.isNamed ? p.name : null, value: args[i]),
      ];
      return _instantiate(to, _bindArguments(to, passed));
    }
    if (c.enclosingElement case ClassElement(isDartCoreObject: true)) {
      return _newObject(
        objects.at(target.returnType as InterfaceType),
        const {},
      );
    }
    // What uses the object is built before its constructor is.
    if (target.returnType case final InterfaceType type
        when c.enclosingElement is! ExtensionTypeElement) {
      sources._note(objects.at(type), type.typeArguments);
    }
    return sources._isPlain(c)
        ? _createObject(target, args)
        : _staticCall(target, args);
  }

  /// Builds the function that [_instantiate] calls.
  MirFunction constructor(Declaration id, List<_Kind> types) {
    final values = _begin(types);
    final args = values.sublist(0, element.formalParameters.length);
    _exit(
      (element as ConstructorElement).isFactory
          ? _instantiate(routine, args)
          : _createObject(routine, args),
    );
    return _finish(id);
  }

  /// Every initializer runs before the object exists, so no collection sees
  /// part of one and no store needs a barrier.
  /// [Execution](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L4473-L4511)
  _Typed _createObject(_Routine target, List<_Typed> args) {
    final type = target.returnType, owner = target.element.enclosingElement;
    final cls = owner is ExtensionTypeElement
        ? null
        : objects.at(type as InterfaceType);
    final parts = _Construction(cls?.fields ?? _representation(target));
    _within(target, () => _initializeWith(target, args, parts));
    final object = cls == null
        ? parts.fields.values.single
        : _newObject(cls, parts.fields, (type as InterfaceType).typeArguments);
    for (final body in parts.bodies) {
      body(object);
    }
    return object;
  }

  /// The representation variable of an extension type, as its only field.
  Map<_FieldOf, _Field> _representation(_Routine target) {
    final owner = target.element.enclosingElement as ExtensionTypeElement;
    final kind = _declared(target.returnType);
    if (kind == null) throw const _OutsideSlice();
    return {
      (field: owner.representation, nth: 0): (slot: 0, kind: kind, size: 0),
    };
  }

  /// Reads source of [inner] while [run] does.
  T _within<T>(_Scope inner, T Function() run) {
    final outer = (routine, scope, declaring);
    scope = inner;
    if (inner is _Routine) {
      routine = inner;
      declaring = inner.element;
    }
    try {
      return run();
    } finally {
      routine = outer.$1;
      scope = outer.$2;
      declaring = outer.$3;
    }
  }

  void _initializeWith(
    _Routine target,
    List<_Typed> args,
    _Construction parts,
  ) {
    final c = target.element as ConstructorElement;
    final source = sources._declarations.constructors[c];
    _connect(c);
    closures.plan(c);
    for (final (i, p) in c.formalParameters.indexed) {
      _initialize(p, args[i]);
    }
    final initializers = source?.initializers ?? const [];
    if (initializers.firstOrNull
        case RedirectingConstructorInvocation(:final argumentList) &&
            final at) {
      return _building(at, () {
        final next = _Routine(at.element!.baseElement, target.types);
        final bound = _bindArguments(next, _arguments(argumentList));
        _within(next, () => _initializeWith(next, bound, parts));
      });
    }
    _initializeFields(c.enclosingElement, 0, parts);
    for (final p
        in c.formalParameters.whereType<FieldFormalParameterElement>()) {
      _setField(parts, _own(p.field!), _readVariable(p));
    }
    final superArgs = <_Argument>[
      for (final p in c.formalParameters)
        if (c.isOriginMixinApplication || p is SuperFormalParameterElement)
          (name: p.isNamed ? p.name : null, value: _readVariable(p)),
    ];
    for (final init in initializers) {
      _building(init, () => _initializer(init, parts, superArgs));
    }
    if (c.enclosingElement is! ExtensionTypeElement) {
      final type = target.returnType as InterfaceType;
      _initializeSuper(c, type, superArgs, parts);
    }
    if (source?.body case BlockFunctionBody(:final block)
        when block.statements.isNotEmpty) {
      final words = [
        for (final p in sources._bodyParameters(target)) _locals[p]!,
      ];
      parts.bodies.add(
        (object) => _staticCall(target.body, [object, ...words]),
      );
    }
  }

  void _initializer(
    ConstructorInitializer init,
    _Construction parts,
    List<_Argument> superArgs,
  ) {
    switch (init) {
      case ConstructorFieldInitializer(:final fieldName, :final expression):
        _assignField(
          parts,
          _own(fieldName.element as FieldElement),
          expression,
        );
      case SuperConstructorInvocation(:final argumentList):
        superArgs.insertAll(0, _arguments(argumentList));
      case AssertInitializer():
        _assert(init);
      default:
        throw const _OutsideSlice();
    }
  }

  /// A mixin application initializes the fields of its mixin, then calls the
  /// constructor of the same name in the class that it extends.
  /// [Mixin application](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L6112-L6198)
  void _initializeSuper(
    ConstructorElement c,
    InterfaceType type,
    List<_Argument> args,
    _Construction parts,
  ) {
    if (type.mixins.isNotEmpty) {
      final cls = objects.at(type), layers = cls.layers;
      for (final (type: mixin, :nth) in layers.sublist(
        1,
        type.mixins.length + 1,
      )) {
        _within(
          _ClassScope(
            _withArguments(mixin, cls._given(mixin, type.typeArguments)),
          ),
          () => _initializeFields(mixin.element, nth, parts),
        );
      }
    }
    final parent = c.superConstructor?.baseElement, base = type.superclass;
    if (parent == null || base == null) throw const _OutsideSlice();
    if (base.isDartCoreObject) return;
    final next = _Routine(parent, base.typeArguments);
    final bound = _bindArguments(next, args);
    _within(next, () => _initializeWith(next, bound, parts));
  }

  /// The initializing expressions of the fields that [e] itself declares.
  void _initializeFields(InterfaceElement e, int nth, _Construction parts) {
    for (final v
        in sources._declarations.fields[e] ?? const <VariableDeclaration>[]) {
      final field = v.declaredFragment!.element as FieldElement;
      if (v.initializer case final init? when !field.isLate) {
        closures.plan(field);
        final outer = declaring;
        declaring = field;
        _building(
          init,
          () => _assignField(parts, (field: field, nth: nth), init),
        );
        declaring = outer;
      }
    }
  }

  void _assignField(_Construction parts, _FieldOf field, Expression value) =>
      _setField(parts, field, _evaluated(value, field.field.type));

  void _setField(_Construction parts, _FieldOf field, _Typed value) =>
      parts.fields[field] = _as(value, parts.places[field]!.kind);

  /// A [field] that a constructor names, which no mixin has.
  _FieldOf _own(FieldElement field) => (field: field.baseElement, nth: 0);

  /// A fresh object of [cls] with the type arguments [types], if it does not
  /// have those of its class.
  ValueId _allocate(_Class cls, [List<DartType>? types]) {
    final words = _heldTypes(cls, types ?? cls.arguments);
    objects.create(cls);
    if (cls == sources._typeClass) sources._makesTypes = true;
    sources._layOut(cls);
    final (:strong, :weak) = sources.layouts[cls.tag]!;
    final object = _define(
      NewInstance(
        cls.tag,
        cls.size + words.length,
        storage: strong.isEmpty && weak == null ? .unlessEscaping : .heap,
      ),
    );
    for (final (i, word) in words.indexed) {
      _define(WriteField(object, cls.size + i, word, reference: true));
    }
    return object;
  }

  /// An object of [_allocate] with [values], and null in its other fields.
  _Typed _newObject(
    _Class cls,
    Map<_FieldOf, _Typed> values, [
    List<DartType>? types,
  ]) {
    final object = _allocate(cls, types);
    for (final MapEntry(key: field, value: place) in cls.fields.entries) {
      if (values[field] case final value?) {
        _writeField(object, place, value);
      } else if (place.kind.lanes.any((lane) => !lane.traced)) {
        _writeField(object, place, _zero(place.kind));
      }
    }
    final type = _withArguments(cls.type, types ?? cls.arguments);
    return _Typed(cls.kind, [object], type, type);
  }

  // The size lets another field of the same object be read before a test
  // selects it.
  _Typed _readField(ValueId receiver, _Field field) => _Typed(field.kind, [
    for (final (i, lane) in field.kind.lanes.indexed)
      _define(
        ReadField(
          receiver,
          field.slot + i,
          reference: lane.traced,
          size: field.size,
        ),
      ),
  ]);

  void _writeField(ValueId receiver, _Field field, _Typed value) {
    final words = _as(value, field.kind).lanes;
    for (final (i, lane) in field.kind.lanes.indexed) {
      _define(
        WriteField(
          receiver,
          field.slot + i,
          words[i],
          reference: lane.traced,
          size: field.size,
        ),
      );
    }
  }
}

/// A constructor body runs on the object, with the parameters that it names.
extension on _Builder {
  MirFunction constructorBody(Declaration id, List<_Kind> types) {
    final values = _begin(types);
    _receive(values.first);
    closures.plan(element);
    for (final (i, p) in sources._bodyParameters(routine).indexed) {
      final value = values[i + 1];
      value.kind is _Box ? _bind(p, value) : _initialize(p, value);
    }
    final body =
        sources._declarations.constructors[element]!.body as BlockFunctionBody;
    if (!_statement(body.block)) _finishVoid();
    return _finish(id);
  }
}

/// The elements that [node] names.
Set<Element> _names(AstNode node) {
  final names = _Names();
  node.accept(names);
  return names.elements;
}

final class _Names() extends RecursiveAstVisitor<void> {
  final elements = <Element>{};

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.element case final e?) elements.add(e);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    if (node.writeElement case final e?) elements.add(e);
    super.visitAssignmentExpression(node);
  }
}

extension on LibraryMir {
  /// The parameters that the body names. A shared one stays shared.
  List<FormalParameterElement> _bodyParameters(_Routine target) {
    final named = _names(_declarations.constructors[target.element]!.body!);
    return [
      for (final p in target.element.formalParameters)
        if (named.contains(p)) p,
    ];
  }

  /// Whether creating an object with [c] only moves its arguments and
  /// literals into the fields, which takes no more code than a call.
  bool _isPlain(ConstructorElement c) =>
      _objects.plain[c] ??= _movesArguments(c);

  bool _movesArguments(ConstructorElement c) {
    final source = _declarations.constructors[c];
    final fields = _declarations.fields[c.enclosingElement];
    if (fields == null || c.redirectedConstructor != null) return false;
    final parent = c.superConstructor?.baseElement;
    return c.enclosingElement.mixins.isEmpty &&
        fields.length <= 6 &&
        fields.every(
          (f) => f.declaredFragment!.element.isLate || _isMove(f.initializer),
        ) &&
        c.formalParameters.length <= 6 &&
        (source?.initializers ?? const []).every(
          (init) => switch (init) {
            ConstructorFieldInitializer(:final expression) => _isMove(
              expression,
            ),
            SuperConstructorInvocation(:final argumentList) =>
              argumentList.arguments.every(
                (a) => _isMove(a.argumentExpression),
              ),
            _ => false,
          },
        ) &&
        (c.enclosingElement is ExtensionTypeElement ||
            parent != null &&
                (parent.enclosingElement.thisType.isDartCoreObject ||
                    _isPlain(parent)));
  }

  bool _isMove(Expression? e) => switch (e) {
    null ||
    IntegerLiteral() ||
    DoubleLiteral() ||
    BooleanLiteral() ||
    ast.NullLiteral() ||
    SimpleStringLiteral() => true,
    SimpleIdentifier(element: FormalParameterElement()) => true,
    _ => false,
  };
}
