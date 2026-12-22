part of '../dartc_frontend.dart';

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
      switch (sources._declared(node.staticType)) {
        case final _WeakHandle kind:
          return _createHandle(kind, list);
        case _Value.nativeLibrary when node is InstanceCreationExpression:
          return _newLibrary(node);
        case final _ListOf kind when c.library.isDartCore:
          final name = c.name == 'new' ? null : c.name;
          return _createList(kind, name, list);
        default:
          break;
      }
    }
    if (_MemoryType.named(c.enclosingElement.name) case final type?
        when _isPrimitive(c)) {
      final args = [for (final a in _arguments(list)) a.value];
      return _newMemory(type, c.name, args);
    }
    // The target takes the arguments and has its own default values.
    while (c!.redirectedConstructor != null && c.isFactory) {
      c = c.redirectedConstructor!.baseElement;
    }
    final args = _bindArguments(c, _arguments(list));
    if (c.isGenerative) return _instantiate(c, args);
    if (!sources._supports(c)) throw const _OutsideSlice();
    return _staticCall(c, args);
  }

  bool _directConstructor(ConstructorName node) {
    final prefix = node.type.importPrefix?.element;
    return prefix == null ||
        prefix is PrefixElement && !prefix.fragments.any((f) => f.isDeferred);
  }

  /// Direct calls and constructor tear-offs initialize the same object.
  /// Object itself needs only the allocation.
  _Typed _instantiate(ConstructorElement target, List<_Typed> args) {
    if (target.typeParameters.isNotEmpty) throw const _OutsideSlice();
    final cls = objects.of(target.enclosingElement);
    final receiver = _newObject(cls);
    if (!cls.element.thisType.isDartCoreObject) {
      _staticCall(target, [receiver, ...args]);
    }
    return receiver;
  }

  /// An object that holds references is traced, so it lives on the heap.
  _Typed _newObject(_Class cls) {
    objects.created.add(cls);
    sources.layouts[cls.tag] = (strong: cls.references, weak: null);
    return .of(
      cls.type,
      _define(
        NewInstance(
          cls.tag,
          cls.size,
          storage: cls.references.isEmpty ? .unlessEscaping : .heap,
        ),
      ),
    );
  }

  /// [Execution](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L4473-L4511)
  MirFunction constructor(
    Declaration id,
    List<_Kind> types,
    ConstructorElement c,
  ) {
    if (!c.isGenerative || c.redirectedConstructor != null || c.isExternal) {
      throw const _OutsideSlice();
    }
    final cls = objects.of(c.enclosingElement);
    final source = cls.constructors[c];
    if (source == null && !c.isOriginImplicitDefault) {
      throw const _OutsideSlice();
    }
    _parameters(types);
    _initializeFields(cls, {
      for (final p
          in c.formalParameters.whereType<FieldFormalParameterElement>())
        p.field,
      for (final init in [
        ...?source?.initializers,
      ].whereType<ConstructorFieldInitializer>())
        cls.element.getField(init.fieldName.name),
    });
    for (final p
        in c.formalParameters.whereType<FieldFormalParameterElement>()) {
      _writeField(_this.word, p.field!, _readVariable(p));
    }
    final superArgs = <FormalParameterElement, _Argument>{
      for (final p
          in c.formalParameters.whereType<SuperFormalParameterElement>())
        p.superConstructorParameter!.baseElement: (
          name: null,
          value: _readVariable(p),
        ),
    };
    for (final init in [...?source?.initializers]) {
      _building(init, () => _initializer(cls, init, superArgs));
    }
    final parent = c.superConstructor?.baseElement;
    if (parent == null) throw const _OutsideSlice();
    if (!parent.enclosingElement.thisType.isDartCoreObject) {
      _callMember(parent, _this, [
        for (final p in parent.formalParameters)
          if (superArgs[p.baseElement] case final argument?)
            (name: p.isNamed ? p.name : null, value: argument.value)
          else if (p.isRequired)
            throw const _OutsideSlice(),
      ]);
    }
    final body = source?.body;
    if (body is BlockFunctionBody) {
      if (_statement(body.block)) return _finish(id);
    } else if (body != null && body is! EmptyFunctionBody) {
      throw const _OutsideSlice();
    }
    _finishVoid();
    return _finish(id);
  }

  /// A field that is neither initialized here nor [given] by the constructor
  /// starts as null, which a fresh object holds only in its traced words.
  void _initializeFields(_Class cls, Set<FieldElement?> given) {
    for (final group in [
      ...?cls.source?.members,
    ].whereType<FieldDeclaration>().where((g) => !g.isStatic)) {
      for (final v in group.fields.variables) {
        final field = v.declaredFragment!.element as FieldElement;
        final init = v.initializer;
        if (init != null && !field.isLate) {
          _building(init, () => _assignField(field, init));
        } else if (!given.contains(field) &&
            objects.fieldKind(field).lanes.any((lane) => !lane.traced)) {
          _writeField(_this.word, field, _zero(objects.fieldKind(field)));
        }
      }
    }
  }

  void _assignField(FieldElement field, Expression value) =>
      _writeField(_this.word, field, _evaluated(value, field.type));

  void _initializer(
    _Class cls,
    ConstructorInitializer init,
    Map<FormalParameterElement, _Argument> superArgs,
  ) {
    switch (init) {
      case ConstructorFieldInitializer(:final fieldName, :final expression):
        _assignField(cls.element.getField(fieldName.name)!, expression);
      case SuperConstructorInvocation(:final argumentList):
        for (final a in argumentList.arguments) {
          superArgs[a.correspondingParameter!.baseElement] = _argument(a);
        }
      case AssertInitializer():
        _assert(init);
      default:
        throw const _OutsideSlice();
    }
  }
}
