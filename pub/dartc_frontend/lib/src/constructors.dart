part of '../dartc_frontend.dart';

/// The fields of an object that does not exist yet, and what runs on it once
/// it does, from the last superclass to the class itself.
final class _Construction(final Map<FieldElement, _Field> places) {
  final fields = <FieldElement, _Typed>{};
  final bodies = <void Function(_Typed object)>[];
}

extension on _Builder {
  _Typed _construct(InstanceCreationExpression node) {
    if (!_directConstructor(node.constructorName)) throw const _OutsideSlice();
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
    if (executable) {
      switch (_declared(node.staticType)) {
        case final _WeakHandle kind:
          return _createHandle(kind, list);
        case _Value.nativeLibrary when node is InstanceCreationExpression:
          return _newLibrary(node);
        default:
          break;
      }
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
    final target = _constructor(c, [
      for (final t in (node.staticType as InterfaceType).typeArguments)
        scope.resolve(t),
    ]);
    return _instantiate(target, _bindArguments(target, _arguments(list)));
  }

  bool _directConstructor(ConstructorName node) {
    final prefix = node.type.importPrefix?.element;
    return prefix == null ||
        prefix is PrefixElement && !prefix.fragments.any((f) => f.isDeferred);
  }

  /// What a call of [c] for a class with [arguments] runs. A redirecting factory
  /// hands its arguments on, and the defaults are those of its target.
  /// [Redirecting factories](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L4738-L4751)
  _Routine _constructor(ConstructorElement c, List<DartType> arguments) {
    while (c.isFactory) {
      final next = c.redirectedConstructor;
      if (next == null) break;
      final target = substitute(
        next.returnType,
        c.enclosingElement.typeParameters,
        arguments,
      );
      arguments = (target as InterfaceType).typeArguments;
      c = next.baseElement;
    }
    return _Routine(c, arguments);
  }

  /// Direct calls and constructor tear-offs build the same object. A small
  /// one is built where it is wanted.
  _Typed _instantiate(_Routine target, List<_Typed> args) {
    final c = target.element as ConstructorElement;
    if (c.isFactory) return _staticCall(target, args);
    if (c.enclosingElement case ClassElement(isDartCoreObject: true)) {
      return _newObject(
        objects.at(target.returnType as InterfaceType),
        const {},
      );
    }
    return sources._isPlain(c)
        ? _createObject(target, args)
        : _staticCall(target, args);
  }

  /// Builds the function that [_instantiate] calls.
  MirFunction constructor(Declaration id, List<_Kind> types) {
    final values = _begin(types);
    final count = element.formalParameters.length;
    _exit(_createObject(routine, values.sublist(0, count)));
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
        : _newObject(cls, parts.fields);
    for (final body in parts.bodies) {
      body(object);
    }
    return object;
  }

  /// The representation variable of an extension type, as its only field.
  Map<FieldElement, _Field> _representation(_Routine target) {
    final owner = target.element.enclosingElement as ExtensionTypeElement;
    final kind = _declared(target.returnType);
    if (kind == null) throw const _OutsideSlice();
    return {
      owner.representation: (
        slot: 0,
        kind: kind,
        type: target.returnType,
        size: 0,
      ),
    };
  }

  /// Reads source of [inner] while [run] does.
  T _within<T>(_Scope inner, T Function() run) {
    final outer = (routine, scope), contexts = (_context, _enclosingContext);
    scope = inner;
    if (inner is _Routine) {
      routine = inner;
      _context = _enclosingContext = null;
    }
    try {
      return run();
    } finally {
      routine = outer.$1;
      scope = outer.$2;
      _context = contexts.$1;
      _enclosingContext = contexts.$2;
    }
  }

  void _initializeWith(
    _Routine target,
    List<_Typed> args,
    _Construction parts,
  ) {
    final c = target.element as ConstructorElement;
    final source = sources._declarations.constructors[c];
    if (c.isExternal) throw const _OutsideSlice();
    final plan = closures.plan(target);
    if (plan.slots.isNotEmpty) {
      _bindContext(plan, _context = _newContext(plan));
    }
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
    _initializeFields(c.enclosingElement, parts);
    for (final p
        in c.formalParameters.whereType<FieldFormalParameterElement>()) {
      _setField(parts, p.field!, _readVariable(p));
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
      final words = [for (final p in _bodyParameters(target)) _readVariable(p)];
      final context = _contextArgument(plan);
      parts.bodies.add(
        (object) => _staticCall(target.body, [object, ...words, ?context]),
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
        _assignField(parts, fieldName.element as FieldElement, expression);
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
    for (final mixin in type.mixins.reversed) {
      _within(
        _ClassScope(mixin),
        () => _initializeFields(mixin.element, parts),
      );
    }
    final parent = c.superConstructor?.baseElement, base = type.superclass;
    if (parent == null || base == null) throw const _OutsideSlice();
    if (base.isDartCoreObject) return;
    final next = _Routine(parent, base.typeArguments);
    final bound = _bindArguments(next, args);
    _within(next, () => _initializeWith(next, bound, parts));
  }

  /// The initializing expressions of the fields that [e] itself declares.
  void _initializeFields(InterfaceElement e, _Construction parts) {
    for (final v
        in sources._declarations.fields[e] ?? const <VariableDeclaration>[]) {
      final field = v.declaredFragment!.element as FieldElement;
      if (v.initializer case final init? when !field.isLate) {
        _building(init, () => _assignField(parts, field, init));
      }
    }
  }

  void _assignField(
    _Construction parts,
    FieldElement field,
    Expression value,
  ) => _setField(
    parts,
    field,
    _evaluated(value, parts.places[field.baseElement]!.type),
  );

  void _setField(_Construction parts, FieldElement field, _Typed value) {
    final base = field.baseElement;
    parts.fields[base] = _as(value, parts.places[base]!.kind);
  }

  /// A fresh object with [values], and null in its other fields.
  _Typed _newObject(_Class cls, Map<FieldElement, _Typed> values) {
    sources.layouts[cls.tag] = (strong: cls.references, weak: null);
    objects.created.add(cls);
    final object = _define(
      NewInstance(
        cls.tag,
        cls.size,
        storage: cls.references.isEmpty ? .unlessEscaping : .heap,
      ),
    );
    for (final MapEntry(key: field, value: place) in cls.fields.entries) {
      if (values[field] case final value?) {
        _writeField(object, place, value);
      } else if (place.kind.lanes.any((lane) => !lane.traced)) {
        _writeField(object, place, _zero(place.kind));
      }
    }
    return .of(cls.kind, object);
  }
}

/// A constructor body runs on the object, with the parameters that it names.
extension on _Builder {
  MirFunction constructorBody(Declaration id, List<_Kind> types) {
    final values = _begin(types);
    _receive(values.first);
    final plan = closures.plan(routine);
    if (plan.slots.isNotEmpty) {
      final index = types.last;
      _bindContext(plan, _context = values[types.indexOf(index)].word);
    }
    for (final (i, p) in _bodyParameters(routine).indexed) {
      _initialize(p, values[i + 1]);
    }
    final body =
        sources._declarations.constructors[element]!.body as BlockFunctionBody;
    if (!_statement(body.block)) _finishVoid();
    return _finish(id);
  }

  _Typed? _contextArgument(_CapturePlan plan) => switch (_context) {
    final area? when plan.slots.isNotEmpty => .of(
      plan.traced ? _Value.heapContext : _Value.context,
      area,
    ),
    _ => null,
  };

  /// A captured parameter is in the context already.
  List<FormalParameterElement> _bodyParameters(_Routine target) {
    final named = _names(
      sources._declarations.constructors[target.element]!.body!,
    );
    final captured = closures.plan(target).slots;
    return [
      for (final p in target.element.formalParameters)
        if (named.contains(p) && !captured.containsKey(p)) p,
    ];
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
  /// Whether creating an object with [c] only moves its arguments and
  /// literals into the fields, which takes no more code than a call.
  bool _isPlain(ConstructorElement c) =>
      _declarations.complete(c.library) &&
      (_objects.plain[c] ??= _movesArguments(c));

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
