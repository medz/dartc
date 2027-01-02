part of '../dartc_frontend.dart';

/// The fields of an object that does not exist yet, and what runs on it once
/// it does, from the last superclass to the class itself.
final class _Construction(final Map<_FieldOf, _Field> places) {
  final fields = <_FieldOf, _Typed>{};
  final bodies = <void Function(_Typed object)>[];
}

extension on _Builder {
  /// The object that the call [node] of a constructor makes.
  _Typed _construct(Node node) {
    final callee = source.left(node);
    _checkLoaded(callee);
    // What stands before a selector that asks for null has it in its type.
    final type = model.promoteToNonNull(source.type(node)) as InterfaceType;
    final c = source.constructor(node, type);
    if (_isForeign(c) && c.enclosingElement.name == 'DynamicLibrary') {
      if (c.isFactory) sources.foreign!.opens((source: source, node: node));
      if (c.name == 'codeAsset') {
        final id = source.values(node).single;
        if (_codeAsset(type, id) case final known?) return known;
      }
    }
    if (_isForeign(c) && c.isExternal) {
      final made = scope.resolve(type) as InterfaceType;
      return _foreignCall(c, made.typeArguments, node);
    }
    if (_declared(type) case final _Storage kind) {
      final args = [for (final a in _arguments(node)) a.value];
      return _createStorage(kind, c.name, args);
    }
    if (_MemoryType.named(c.enclosingElement.name) case final memory?
        when _isPrimitive(c)) {
      final args = [for (final a in _arguments(node)) a.value];
      return _newMemory(memory, c.name, args);
    }
    if (c.isExternal && _Observer.of(c.enclosingElement) != null) {
      return _observe(scope.resolve(type) as InterfaceType, [
        for (final a in _arguments(node)) a.value,
      ]);
    }
    // The environment is that of the build, also without `const`. That would
    // make other objects of the arguments, so they are constants without it.
    if (c.isExternal &&
        c.library.isInSdk &&
        c.name.endsWith('Environment') &&
        source
            .values(node)
            .every((a) => source.constantOr(source.named(a).$2) != null)) {
      return _constant(source.made(node));
    }
    final target = _Routine(c, [
      for (final t in type.typeArguments) scope.resolve(t),
    ]);
    return _instantiate(target, _bindArguments(target, _arguments(node)));
  }

  /// The constructor that a redirecting factory hands its arguments to.
  /// [Redirecting factories](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L4740-L4753)
  _Routine _redirection(
    _Routine factory,
    ConstructorElement next,
    InterfaceType type,
  ) => _Routine(next, [for (final t in type.typeArguments) factory.resolve(t)]);

  /// Direct calls and constructor tear-offs build the same object. A small
  /// one is built where it is wanted.
  _Typed _instantiate(_Routine target, List<_Typed> args) {
    final c = target.element as ConstructorElement;
    if (c.isFactory) {
      final redirection = c.redirection;
      if (redirection == null) return _staticCall(target, args);
      final to = _redirection(target, redirection.$1, redirection.$2);
      _checkLoaded(c.target, from: c.source);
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
    if (_unknownAmong(target.types) != null &&
        c.enclosingElement is! ExtensionTypeElement) {
      return _perTypeOf(
        'new ${declarationOf(c)}',
        target.types,
        target.returnType,
        args,
        (f, args, types) {
          final own = target.of(types);
          return f._instantiate(own, f._argumentsFor(own, args));
        },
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
  /// [Execution](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L4475-L4513)
  _Typed _createObject(_Routine target, List<_Typed> args) {
    final type = target.returnType, owner = target.element.enclosingElement;
    final cls = owner is ExtensionTypeElement
        ? null
        : objects.at(type as InterfaceType);
    final parts = _Construction(cls?.fields ?? _representation(target));
    _within(target, () => _initializeWith(target, args, parts));
    final object = cls == null
        ? _as(parts.fields.values.single, parts.places.values.single.kind)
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
    return {_FieldOf(owner.representation): _Field(0, kind, 0)};
  }

  /// Reads source of [inner] while [run] does.
  T _within<T>(_Scope inner, T Function() run) {
    final outer = (routine, scope, declaring, _source, _tested, _around);
    scope = inner;
    _source = null;
    _tested = null;
    if (inner is _Routine) {
      if (inner.element != declaring) _around = _here;
      routine = inner;
      declaring = inner.element;
    }
    try {
      return run();
    } finally {
      routine = outer.$1;
      scope = outer.$2;
      declaring = outer.$3;
      _source = outer.$4;
      _tested = outer.$5;
      _around = outer.$6;
    }
  }

  void _initializeWith(
    _Routine target,
    List<_Typed> args,
    _Construction parts,
  ) {
    final c = target.element as ConstructorElement;
    _connect(c);
    closures.plan(c);
    for (final (i, p) in c.formalParameters.indexed) {
      _initialize(p, args[i]);
    }
    final initializers = c.initializers;
    if (initializers case [final first, ...]
        when source.kind(first) == .thisInitializer) {
      return _building(first, () {
        final to = source.constructor(first, c.enclosingElement.thisType);
        final next = _Routine(to, target.types);
        final bound = _bindArguments(next, _arguments(first));
        _within(next, () => _initializeWith(next, bound, parts));
      });
    }
    _initializeFields(c.enclosingElement, 0, parts, c);
    for (final p in c.formalParameters) {
      if (p.field case final field?) {
        _setField(parts, _own(field), _readVariable(p));
      }
    }
    final superArgs = <_Argument>[
      for (final p in c.formalParameters)
        if (c.isOriginMixinApplication || p.isSuper)
          (name: p.isNamed ? p.name : null, value: _readVariable(p)),
    ];
    for (final init in initializers) {
      _building(init, () => _initializer(init, parts, superArgs));
    }
    if (c.enclosingElement is! ExtensionTypeElement) {
      final type = target.returnType as InterfaceType;
      _initializeSuper(c, type, superArgs, parts);
    }
    if (sources._hasStatements(c)) {
      final words = [
        for (final p in sources._bodyParameters(target)) _locals[p]!,
      ];
      final line = _around ?? _start;
      parts.bodies.add((object) {
        _told = line;
        _staticCall(target.body, [object, ...words]);
        _told = null;
      });
    }
  }

  void _initializer(Node init, _Construction parts, List<_Argument> superArgs) {
    switch (source.kind(init)) {
      case .fieldInitializer:
        final name = source.text(source.tree.leftName(init));
        final owner = element.enclosingElement as InterfaceElement;
        final field = owner.fields.firstWhere(
          (f) => f.name == name && !f.isStatic,
        );
        _assignField(parts, _own(field), source.right(init));
      case .superInitializer:
        superArgs.insertAll(0, _arguments(init));
      case .asserting:
        _assert(init);
      default:
        throw const _OutsideSlice();
    }
  }

  /// A mixin application initializes the fields of its mixin, then calls the
  /// constructor of the same name in the class that it extends.
  /// [Mixin application](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L6114-L6200)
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
            withArguments(mixin, cls._given(mixin, type.typeArguments)),
          ),
          () => _initializeFields(mixin.element, nth, parts, c),
        );
      }
    }
    final parent = c.superConstructor, base = type.superclass;
    if (parent == null || base == null) throw const _OutsideSlice();
    if (base.isDartCoreObject) return;
    final next = _Routine(parent, base.typeArguments);
    final bound = _bindArguments(next, args);
    final above = _above(c.source, c.superOffset);
    _within(next, () {
      _around = above;
      _initializeWith(next, bound, parts);
    });
  }

  /// The initializing expressions of the fields that [e] itself declares, which
  /// [c] evaluates.
  void _initializeFields(
    InterfaceElement e,
    int nth,
    _Construction parts,
    ConstructorElement c,
  ) {
    for (final field in e.fields) {
      final init = field.initializer;
      if (field.isStatic || field.isLate || init.isNone) continue;
      closures.plan(field);
      final outer = (declaring, _source, _tested, _around);
      _around = _above(c.source, c.offset);
      declaring = field;
      _source = field.source;
      _tested = null;
      _building(init, () => _assignField(parts, _FieldOf(field, nth), init));
      declaring = outer.$1;
      _source = outer.$2;
      _tested = outer.$3;
      _around = outer.$4;
    }
  }

  void _assignField(_Construction parts, _FieldOf field, Node value) =>
      _setField(parts, field, _evaluated(value, field.field.type));

  void _setField(_Construction parts, _FieldOf field, _Typed value) =>
      parts.fields[field] = value;

  /// A [field] that a constructor names, which no mixin has.
  _FieldOf _own(FieldElement field) => _FieldOf(field);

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
    bool isPlain = true,
  ]) {
    final type = withArguments(cls.type, types ?? cls.arguments);
    if (isPlain && _isWholePointer(type)) {
      return .of(_Pointer(type), values.values.single.word);
    }
    if (isPlain && _isView(type)) {
      return _view(
        cls,
        type,
        (field, place) => values[field] ?? _zero(place.kind),
      );
    }
    // What this makes of the values is there before the object is.
    final held = [
      for (final MapEntry(key: field, value: place) in cls.fields.entries)
        if (values[field] case final value?) _asHeld(place, value) else null,
    ];
    final object = _allocate(cls, types);
    for (final (i, place) in cls.fields.values.indexed) {
      if (held[i] case final value?) {
        _writeWords(object, place, value);
        continue;
      }
      sources._hold(place, null);
      if (place.kind.lanes.any((lane) => !lane.traced)) {
        _writeWords(object, place, _zero(place.kind));
      }
    }
    return _Typed(cls.kind, [object], type, type);
  }

  // The size lets another field of the same object be read before a test
  // selects it.
  _Typed _readField(ValueId receiver, _Field field) {
    final content = field.content;
    if (content == null) return _readWords(receiver, field);
    content.readers.add(_unit);
    if (!content.hasValue) return _null;
    final value = _readWords(receiver, field);
    return content.hasNull ? value : _neverNull(value);
  }

  _Typed _readWords(ValueId receiver, _Field field) =>
      _inFields(receiver, field.kind, field.slot, size: field.size);

  void _writeField(ValueId receiver, _Field field, _Typed value) =>
      _writeWords(receiver, field, _asHeld(field, value));

  /// [value] as [field] holds it.
  _Typed _asHeld(_Field field, _Typed value) {
    sources._hold(field, value.kind);
    return _as(value, field.kind);
  }

  void _writeWords(ValueId receiver, _Field field, _Typed value) => _toFields(
    receiver,
    field.slot,
    value,
    size: field.size,
    isUpper: field.isUpper,
  );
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
    if (!_statement(element.body)) _finishVoid();
    return _finish(id);
  }
}

/// The variables and functions inside of a body that [node] names.
Set<Element> _names(Source source, Node node) {
  final names = <Element>{};
  void see(Node node) {
    final body = source.body;
    for (final meaning in [body.meaning(node), body.written(node)]) {
      if (meaning.kind == .local) names.add(source.local(meaning.local));
    }
    eachPart(source.tree, node, see);
  }

  if (!node.isNone) see(node);
  return names;
}

extension on LibraryMir {
  /// Whether the body of [c] does something, or can if nothing may follow from
  /// what it has.
  bool _hasStatements(ConstructorElement c) {
    if (c.body.isNone) return false;
    final tree = c.source.tree;
    return tree.kind(c.body) == .block &&
        (isSeparate || tree.count(tree.leftPlace(c.body)) > 0);
  }

  /// Takes note that [field] holds a value of [kind], or null without one.
  void _hold(_Field field, _Kind? kind) {
    final content = field.content;
    if (content == null) return;
    final hasNull = kind == null || _canBeNull(kind);
    final hasValue = kind != null && kind != _Value.nullValue;
    if ((content.hasNull || !hasNull) && (content.hasValue || !hasValue)) {
      return;
    }
    content.hasNull |= hasNull;
    content.hasValue |= hasValue;
    _rebuild(content.readers);
  }

  /// The parameters that the body names. A shared one stays shared.
  List<FormalParameterElement> _bodyParameters(_Routine target) {
    if (isSeparate) return target.element.formalParameters;
    final named = _names(target.element.source, target.element.body);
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
    final owner = c.enclosingElement;
    final fields = owner.fields.where((f) => !f.isStatic && !f.isParameter);
    if (c.redirectedConstructor != null) return false;
    final parent = c.superConstructor;
    return owner.mixins.isEmpty &&
        fields.length <= 6 &&
        fields.every((f) => f.isLate || _isMove(f, f.initializer)) &&
        c.formalParameters.length <= 6 &&
        c.initializers.every((node) => _onlyMoves(c, node)) &&
        (owner is ExtensionTypeElement ||
            parent != null &&
                (parent.enclosingElement.thisType.isDartCoreObject ||
                    _isPlain(parent)));
  }

  bool _onlyMoves(ConstructorElement c, Node initializer) {
    final source = c.source;
    return switch (source.kind(initializer)) {
      .fieldInitializer => _isMove(c, source.right(initializer)),
      .superInitializer =>
        source.values(initializer).every((a) => _isMove(c, source.named(a).$2)),
      _ => false,
    };
  }

  /// Whether [node] in the source of [owner] is a literal or a parameter.
  bool _isMove(Element owner, Node node) {
    if (node.isNone) return true;
    final source = switch (owner) {
      FieldElement(:final source) => source,
      final ConstructorElement c => c.source,
      _ => throw const _OutsideSlice(),
    };
    return switch (source.kind(node)) {
      .integer || .floating || .trueLiteral || .falseLiteral => true,
      .nullLiteral || .string => true,
      .name => source.localAt(node) is FormalParameterElement,
      _ => false,
    };
  }
}
