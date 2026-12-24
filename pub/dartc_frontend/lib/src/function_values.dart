part of '../dartc_frontend.dart';

/// Function objects: the code that an expression names, with what it needs.
extension on _Builder {
  _Closures get closures => sources._closures;

  /// Binds what the local function under construction captured, which its
  /// object holds.
  void _captures(_Typed object) {
    _locals[element] = object;
    for (final (element: e, :kind, :slot) in closures.captures(routine)) {
      final value = _inFields(object.word, kind, slot);
      switch (e) {
        case InstanceElement():
          _receive(value);
        case final VariableElement v:
          _bind(v, value);
        default:
          _locals[e] = value;
      }
    }
  }

  /// The [kind] in the fields of an object from [slot] on.
  _Typed _inFields(ValueId object, _Kind kind, int slot) => _Typed(kind, [
    for (final (i, lane) in kind.lanes.indexed)
      _define(ReadField(object, slot + i, reference: lane.traced)),
  ]);

  _Typed _functionValue(Expression node) {
    switch (node) {
      case ConstructorReference(:final constructorName):
        final e = constructorName.element;
        if (e == null) throw const _OutsideSlice();
        _checkTypeLoaded(constructorName.type);
        return _constructorValue(
          e.baseElement,
          node.staticType!,
          constructorName.type.element,
        );
      case ast.FunctionReference(:final function, :final typeArgumentTypes):
        return _instantiated(_expression(function), typeArgumentTypes ?? []);
      case ImplicitCallReference(
        :final expression,
        :final element,
        :final typeArgumentTypes,
      ):
        final call = _property(
          _expression(expression),
          expression,
          'call',
          element,
        );
        return _instantiated(call, typeArgumentTypes);
      case FunctionExpression(:final declaredFragment?):
        return _closure(declaredFragment.element as LocalFunctionElement);
    }
    final (source, member) = _selection(node);
    if (member.element case final TopLevelFunctionElement e
        when _loadsLibrary(e)) {
      final import = _deferredImport(_prefixIn(source) as PrefixElement);
      return _boundMethod(_importMethod(e.name!), import);
    }
    _checkLoaded(source);
    final function = switch (member.element) {
      final LocalFunctionElement e =>
        _locals[e] ?? (throw const _OutsideSlice()),
      TopLevelFunctionElement() || MethodElement(isStatic: true) => _code(
        _Routine(member.element as ExecutableElement, const []),
      ),
      final ConstructorElement e => _constructorValue(
        e.baseElement,
        constructorType(e.baseElement),
      ),
      _ => throw const _OutsideSlice(),
    };
    return _instantiated(function, _tearOffTypes(node));
  }

  /// The function object of [e], which has the [type] and comes from the class
  /// or alias [named].
  _Typed _constructorValue(
    ConstructorElement e,
    DartType type, [
    Element? named,
  ]) {
    type as FunctionType;
    if (type.typeParameters.isNotEmpty) {
      final other = named is TypeAliasElement && !isProperRename(named);
      return _code(_Routine(e, const [], alias: other ? named : null));
    }
    return _code(
      _Routine(e, [
        for (final t in (type.returnType as InterfaceType).typeArguments)
          scope.resolve(t),
      ]),
    );
  }

  /// What the type parameters of a function stand for where the context of
  /// its name [node] wants a function without any.
  List<DartType> _tearOffTypes(Expression node) => switch (node) {
    SimpleIdentifier(:final tearOffTypeArgumentTypes) ||
    PrefixedIdentifier(
      identifier: SimpleIdentifier(:final tearOffTypeArgumentTypes),
    ) ||
    PropertyAccess(
      propertyName: SimpleIdentifier(:final tearOffTypeArgumentTypes),
    ) ||
    DotShorthandPropertyAccess(
      propertyName: SimpleIdentifier(:final tearOffTypeArgumentTypes),
    ) => tearOffTypeArgumentTypes ?? const [],
    _ => const [],
  };

  /// A function without a context. Naming it twice gives the same object.
  _Typed _code(_Routine routine) =>
      _functionObject(closures.target(routine), routine.types, const []);

  /// A non-generic function from a generic one, which it holds unless the
  /// types alone tell it from others.
  /// [Instantiation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13725-L13760)
  _Typed _instantiated(_Typed function, List<DartType> types) {
    if (types.isEmpty) return function;
    final kind = function.kind;
    if (kind == _Value.nullValue) return function;
    if (kind is! _Functions) throw const _OutsideSlice();
    if (kind.nullable) {
      return _choose(
        _define(IsNull(function.word)),
        () => _null,
        () => _instantiated(function.as(kind.nonNull), types),
      );
    }
    types = [for (final t in types) scope.resolve(t)];
    _Typed instance(_Target generic) => _entering(generic, function.word, () {
      final routine = _bounding(_routineOf(generic).instantiate(types));
      if (generic.bound case final bound?) {
        return _functionObject(closures.target(routine, bound), routine.types, [
          _inFields(function.word, bound, 0),
        ]);
      }
      final own = _Functions([generic]);
      return generic.element is LocalFunctionElement
          ? _functionObject(closures.target(routine, own), routine.types, [
              function.as(own),
            ])
          : _code(routine);
    });

    if (kind.isOpen) {
      // The bounds of a method can be narrower than its receiver tells.
      final type = switch (kind.type!) {
        final FunctionType known => known.instantiate(types),
        final function => function,
      };
      return _deferFor(
        types,
        (types) => Declaration(
          library: 'dartc:functions',
          name: '${kind.key}<${types.map(_typeKey).join(',')}>',
        ),
        [function],
        _declared(type) ?? (throw const _OutsideSlice()),
        (f, words, types) => f._instantiated(
          words.single.as(
            _Functions([
              for (final t in f._targetsOf(kind))
                if (t.routine.ownParameters.length == types.length) t,
            ]),
          ),
          types,
        ),
      );
    }
    final targets = kind.targets;
    if (targets.isEmpty) _unreachable();
    return _selectByTag(
      [for (final t in targets) (t.tag, t)],
      () => _define(ClassTag(function.word)),
      (t, _, _) => instance(t),
    );
  }

  /// A closure copies what cannot change and shares the rest.
  _Typed _closure(LocalFunctionElement e) {
    closures.plan(e);
    final routine = closures.local(e, scope), target = closures.target(routine);
    return _functionObject(target, routine.types, [
      for (final (:element, :kind, slot: _) in closures.captures(
        target.routine,
      ))
        _as(
          element is InstanceElement
              ? _this ?? (throw const _OutsideSlice())
              : _locals[element] ?? (throw const _OutsideSlice()),
          kind,
        ),
    ]);
  }

  /// A function object of [target] with the type arguments [types] that holds
  /// [values]. One without any is a constant if its types are known. A library
  /// has no use for those, since it knows each target.
  _Typed _functionObject(
    _Target target,
    List<DartType> types,
    List<_Typed> values,
  ) {
    final kind = _Functions([target]);
    if (values.isEmpty && !types.any(_isOpen)) {
      final symbol = sources._constantInstance(
        target,
        target.tag,
        types,
        const [],
      );
      return .of(kind, _define(ConstantReference(symbol)));
    }
    final words = [
      for (final value in values)
        for (final (i, word) in value.lanes.indexed)
          (word, traced: value.kind.lanes[i].traced),
      for (final word in _heldTypes(target, types)) (word, traced: true),
    ];
    if (target.isShared) sources._layOut(target);
    final object = _define(
      NewInstance(target.tag, words.length, storage: .unlessEscaping),
    );
    for (final (i, (word, :traced)) in words.indexed) {
      _define(WriteField(object, i, word, reference: traced));
    }
    return .of(kind, object);
  }

  /// A method read from its receiver, which the function object holds.
  _Typed _extracted(_Typed receiver, Expression? source, MethodElement method) {
    final after = _after(source);
    final message = _message(.method, method.name!);
    final kind = receiver.kind, base = method.baseElement;
    final type = _declared(
      _seen(receiver, method.type, base, sources._functionTypeOf(base)),
    )!;
    if (kind != _Value.nullValue && _isNull(receiver) != null) {
      return _amongFamilies(
        receiver,
        message,
        const [],
        type,
        (f, single, _, message) => f._methodOf(single, message, null),
        admits: (c) => c.member(message) != null,
      );
    }
    if (kind is _Instances && kind.types.isNotEmpty) {
      return _defer(
        Declaration(
          library: 'dartc:members',
          name:
              '${kind.key}.${_messageKey(message, const [])}'
              '${_afterKey(after)} as a function',
        ),
        [receiver],
        type,
        (f, words) => f._methodOf(
          words.single.as(_Instances(f.objects.all(kind))),
          message,
          after,
        ),
      );
    }
    return _methodOf(receiver, message, after);
  }

  _Typed _methodOf(_Typed receiver, _Message message, _SuperOf? after) {
    _Member member(_Class c) =>
        c.member(message, after: after, own: sources._enteredArguments(c)) ??
        (throw const _OutsideSlice());
    final provider = library.typeProvider;
    final own = switch (receiver.kind) {
      _Record() => provider.recordType,
      _Functions() => provider.functionType,
      _ => null,
    };
    return own == null
        ? _dispatch(
            after == null ? receiver : _extending(receiver, after),
            member,
            (member, self) => _boundMethod(member.routine, self),
          )
        : _boundMethod(member(objects.core(own)).routine, receiver);
  }

  /// The same method has one target, whatever is known of its receiver.
  _Typed _boundMethod(_Routine routine, _Typed receiver) {
    final kind = sources._receiverKind(routine)!;
    return _functionObject(closures.target(routine, kind), routine.types, [
      _as(receiver, kind),
    ]);
  }

  /// Forgets which functions [value] can be, or adds others.
  _Typed _asFunction(_Typed value, _Functions from, _Functions to) {
    if (to.isOpen) {
      _opened(from);
    } else if (from.isOpen || !from.targets.every(to.targets.contains)) {
      throw const _OutsideSlice();
    }
    return value.as(to);
  }

  _Functions _joinFunctions(_Functions a, _Functions b) {
    final nullable = a.nullable || b.nullable;
    if (!a.isOpen && !b.isOpen) {
      final targets = {...a.targets, ...b.targets}.toList()
        ..sort((a, b) => a.tag.compareTo(b.tag));
      return _Functions(targets, nullable: nullable);
    }
    final types = [
      ?a.type,
      ?b.type,
      for (final t in [...a.targets, ...b.targets]) sources._closureOf(t.type),
    ];
    final system = library.typeSystem;
    final type = types.reduce(system.leastUpperBound);
    return _Functions(const [], type: type, nullable: nullable);
  }

  /// Calls through a type have to cover the functions of [kind] from now on.
  void _opened(_Functions kind) {
    closures.opened.addAll(kind.targets);
  }

  /// A source promotion says more than Function, but never narrows a function
  /// type. The value can come from a receiver with narrower type arguments.
  _Functions _promotedFunction(_Functions kind, DartType type) {
    final system = library.typeSystem;
    final nullable = kind.nullable && !system.isNonNullable(type);
    return type is FunctionType && kind.type is InterfaceType
        ? _Functions(
            const [],
            type: sources._plainType(type),
            nullable: nullable,
          )
        : kind._or(nullable: nullable);
  }

  /// The [type] that [member] gives, as far as is known of the [receiver]. Its
  /// type arguments can be narrower than its static type says, so a function
  /// whose parameters follow them can take less than [type] says.
  /// [Binding actuals](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13358-L13363)
  DartType _seen(
    _Typed receiver,
    DartType type,
    ExecutableElement? member,
    DartType declared,
  ) {
    final owner = member?.enclosingElement;
    if (type is VoidType ||
        owner is! InterfaceElement ||
        owner.typeParameters.isEmpty ||
        !_isOpen(declared)) {
      return type;
    }
    type = scope.resolve(type);
    final least = scope.resolve(
      substitute(declared, owner.typeParameters, _leastOf(receiver, owner)),
    );
    final system = library.typeSystem;
    return system.isSubtypeOf(least, type)
        ? type
        : system.leastUpperBound(type, least);
  }

  /// The type arguments that [receiver] has as an [owner]: those of `this`, or
  /// otherwise Never for one that its instances do not share.
  List<DartType> _leastOf(_Typed receiver, InterfaceElement owner) {
    if (_argumentsOfThis(receiver, owner) case final own?) return own;
    final each = switch (receiver.kind) {
      _Instances(:final classes, types: []) => [
        for (final c in classes)
          ?sources._typeOf(c).asInstanceOf(owner)?.typeArguments,
      ],
      _ => const <List<DartType>>[],
    };
    return [
      for (final (i, _) in owner.typeParameters.indexed)
        switch ({for (final arguments in each) arguments[i]}.singleOrNull) {
          final only? when !_isOpen(only) => only,
          _ => library.typeProvider.neverType,
        },
    ];
  }

  /// The functions that a value of [kind] can be, once all are known.
  List<_Target> _targetsOf(_Functions kind) =>
      kind.isOpen ? closures.within(kind.type!) : kind.targets;

  /// Two function objects are equal if they are the same one or bind the same
  /// function to the same object.
  ValueId _functionEquals(_Typed left, _Typed right) {
    final a = left.kind as _Functions, b = right.kind as _Functions;
    ValueId same() => _define(WordEquals(left.word, right.word));
    if (!a.isOpen && !b.isOpen) {
      final common = a.targets.where(b.targets.contains);
      if (common.isEmpty && !(a.nullable && b.nullable)) return _literal(0);
      if (common.every((t) => !t.comparesBound)) return same();
    }
    return _defer(
      Declaration(library: 'dartc:functions', name: '${a.key} == ${b.key}'),
      [left, right],
      _Value.boolean,
      (f, words) {
        final targets = f
            ._targetsOf(a)
            .toSet()
            .intersection(f._targetsOf(b).toSet());
        return f._boundEquals(words.first.word, words.last.word, targets);
      },
    ).word;
  }

  /// Equal functions have the same hash code.
  _Typed _functionHash(_Typed function) {
    final kind = function.kind as _Functions;
    if (kind.isOpen) {
      return _defer(
        Declaration(library: 'dartc:functions', name: '${kind.key}.hashCode'),
        [function],
        _Value.integer,
        (f, words) =>
            f._functionHash(words.single.as(_Functions(f._targetsOf(kind)))),
      );
    }
    final targets = kind.targets;
    if (targets.isEmpty) _unreachable();
    return _selectByTag(
      [
        for (final t in targets)
          (
            t.tag,
            (
              compares: t.comparesBound,
              kind: t.comparesBound && !t.bindsAddress ? t.bound : null,
            ),
          ),
      ],
      () => _define(ClassTag(function.word)),
      (bound, _, _) {
        final (:compares, :kind) = bound;
        if (kind != null) {
          final core = library.typeProvider.objectType.element.library;
          final hash = core.getTopLevelFunction('identityHashCode')!;
          return _staticCall(_Routine(hash, const []), [
            _toGeneral(_inFields(function.word, kind, 0)),
          ]);
        }
        final own = compares
            ? _define(ReadField(function.word, 0, reference: true))
            : function.word;
        return _integer(_define(IdentityHash(own)));
      },
    );
  }

  /// Whether two objects are the same function, where both can be null and
  /// [targets] are the ones that both can have.
  _Typed _boundEquals(ValueId a, ValueId b, Iterable<_Target> targets) {
    _Typed same() => _boolean(_define(WordEquals(a, b)));
    final byKind = <_Kind?, List<int>>{};
    for (final t in targets) {
      if (t.comparesBound) {
        (byKind[t.bindsAddress ? null : t.bound] ??= []).add(t.tag);
      }
    }
    if (byKind.isEmpty) return same();
    return _choose(
      _define(IntOr(_define(IsNull(a)), _define(IsNull(b)))),
      same,
      () {
        final tag = _define(ClassTag(a));
        return _choose(
          _define(WordEquals(tag, _define(ClassTag(b)))),
          () => byKind.entries.fold(
            same,
            (rest, group) =>
                () => _choose(
                  _isAmong(tag, group.value),
                  () => _boolean(switch (group.key) {
                    null => _define(
                      WordEquals(
                        _define(ReadField(a, 0, reference: true)),
                        _define(ReadField(b, 0, reference: true)),
                      ),
                    ),
                    final kind => _identical(
                      _inFields(a, kind, 0),
                      _inFields(b, kind, 0),
                    ),
                  }),
                  rest,
                ),
          )(),
          same,
        );
      },
    );
  }
}
