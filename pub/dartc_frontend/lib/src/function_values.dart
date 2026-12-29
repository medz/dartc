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
          _bind(v, value.created(closures.creation(routine, v)));
        default:
          _locals[e] = value;
      }
    }
  }

  /// The [kind] in the fields of an object from [slot] on. It has [size] of them
  /// at least.
  _Typed _inFields(ValueId object, _Kind kind, int slot, {int size = 0}) =>
      _outOfWords(_wordsIn(object, kind, slot, size: size));

  _Typed _wordsIn(ValueId object, _Kind kind, int slot, {int size = 0}) =>
      _Typed(kind, [
        for (final (i, lane) in kind.lanes.indexed)
          _define(
            ReadField(object, slot + i, reference: lane.traced, size: size),
          ),
      ]);

  /// Writes [value] to the fields of an object from [slot] on.
  void _toFields(
    ValueId object,
    int slot,
    _Typed value, {
    int size = 0,
    bool isUpper = false,
  }) {
    for (final (i, lane) in value.kind.lanes.indexed) {
      _define(
        WriteField(
          object,
          slot + i,
          value.lanes[i],
          reference: lane.traced,
          size: size,
          isUpper: isUpper || _isUpper(value.kind, i),
        ),
      );
    }
  }

  /// The function [e] that [node] names behind [target]. Without [e] it is the
  /// constructor that a class has if it declares none.
  _Typed _functionValue(Node node, Node? target, Element? e) {
    _checkLoaded(target);
    final function = switch (e) {
      LocalFunctionElement() => _locals[e] ?? (throw const _OutsideSlice()),
      final ExecutableElement function
          when e is TopLevelFunctionElement || e is MethodElement =>
        _code(_Routine(function, const [])),
      ConstructorElement() || null => _constructorValue(node, target),
      _ => throw const _OutsideSlice(),
    };
    return _instantiated(
      function,
      e is ConstructorElement || e == null
          ? const []
          : source.instantiation(node),
    );
  }

  /// The function object of the constructor that [node] names, behind its class
  /// or an alias, [target].
  _Typed _constructorValue(Node node, Node? target) {
    if (target != null) _checkLoaded(target);
    final type = source.type(node) as FunctionType;
    final made = type.returnType as InterfaceType;
    final e = source.constructor(node, made);
    if (type.typeParameters.isNotEmpty) {
      final named = target == null ? null : source.meant(target);
      final other = named is TypeAliasElement && !isProperRename(named);
      return _code(_Routine(e, const [], alias: other ? named : null));
    }
    return _code(
      _Routine(e, [for (final t in made.typeArguments) scope.resolve(t)]),
    );
  }

  /// A function without a context. Naming it twice gives the same object.
  _Typed _code(_Routine routine) {
    final target = closures.target(routine), types = routine.types;
    for (var i = 0; i < types.length; i++) {
      final type = types[i];
      if (type is! TypeParameterType || !type.isAny) continue;
      if (routine.parameters[i].isShared) continue;
      return _perType(
        type.element,
        types,
        closures._typeOf(routine),
        (types) => _code(routine.of(types)),
      );
    }
    return _functionObject(target, types, const []);
  }

  /// A non-generic function from a generic one, which it holds unless the
  /// types alone tell it from others.
  /// [Instantiation](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L13727-L13762)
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
          name: '${kind.key}<${types.map((t) => t.key).join(',')}>',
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
    if (values.isEmpty && !types.any((t) => t.isOpen)) {
      final symbol = sources._constantInstance(
        target,
        target.tag,
        types,
        const [],
      );
      return .of(kind, _define(ConstantReference(symbol)));
    }
    final held = _heldTypes(target, types);
    final size = values.fold(held.length, (n, v) => n + v.lanes.length);
    if (target.isShared) sources._layOut(target);
    final object = _define(
      NewInstance(target.tag, size, storage: .unlessEscaping),
    );
    var slot = 0;
    for (final value in values) {
      _toFields(object, slot, value);
      slot += value.lanes.length;
    }
    for (final word in held) {
      _define(WriteField(object, slot++, word, reference: true));
    }
    return .of(kind, object);
  }

  /// A method read from its receiver, which the function object holds.
  _Typed _extracted(
    _Typed receiver,
    Node? target,
    MethodElement method, {
    DartType? on,
  }) {
    final after = _after(target);
    final message = _message(.method, method.name);
    final kind = receiver.kind, base = method;
    final type = _declared(
      _seen(
        receiver,
        _declaredBy(method, method.type, target: target, on: on),
        base,
        sources._functionTypeOf(base),
      ),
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
    final own = switch (receiver.kind) {
      _Record() => model.recordClass,
      _Functions() => model.functionClass,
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
      for (final t in [...a.targets, ...b.targets]) _typeOfTarget(t).closure,
    ];
    final type = types.reduce(model.leastUpperBound);
    return _Functions(const [], type: type, nullable: nullable);
  }

  /// Calls through a type have to cover the functions of [kind] from now on.
  void _opened(_Functions kind) {
    kind.targets.forEach(closures.open);
  }

  /// A source promotion says more than Function, but never narrows a function
  /// type. The value can come from a receiver with narrower type arguments.
  _Functions _promotedFunction(_Functions kind, DartType type) {
    final nullable = kind.nullable && !model.isNonNullable(type);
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
  /// [Binding actuals](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L13360-L13365)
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
        !declared.isOpen) {
      return type;
    }
    type = scope.resolve(type);
    final least = scope.resolve(
      substitute(declared, owner.typeParameters, _leastOf(receiver, owner)),
    );
    return model.isSubtypeOf(least, type)
        ? type
        : model.leastUpperBound(type, least);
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
          final only? when !only.isOpen => only,
          _ => model.neverType,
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
      final common = _alike(a.targets, b.targets);
      if (common.isEmpty && !(a.nullable && b.nullable)) return _literal(0);
      if (common.every((t) => !t.comparesFields)) return same();
    }
    return _defer(
      Declaration(library: 'dartc:functions', name: '${a.key} == ${b.key}'),
      [left, right],
      _Value.boolean,
      (f, words) {
        final targets = f._alike(f._targetsOf(a), f._targetsOf(b));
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
              tag: t.comparesTypes && t.bound == null ? t.tag : null,
              compares: t.comparesBound,
              kind: t.comparesBound && !t.bindsAddress ? t.bound : null,
            ),
          ),
      ],
      () => _define(ClassTag(function.word)),
      (bound, _, _) {
        final (:tag, :compares, :kind) = bound;
        if (tag != null) return _integer(_tagNumber(tag));
        if (kind != null) {
          final core = model.objectType.element.library;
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
    // One target stands for all that hold the same and no types.
    final alike = <_Kind?, List<int>>{}, first = <int, _Target>{};
    for (final t in targets.where((t) => t.comparesFields)) {
      final kind = t.bindsAddress ? null : t.bound;
      final tags = t.comparesTypes ? <int>[] : alike[kind] ??= [];
      if (tags.isEmpty) first[t.tag] = t;
      tags.add(t.tag);
    }
    if (first.isEmpty) return same();
    return _choose(
      _define(IntOr(_define(IsNull(a)), _define(IsNull(b)))),
      same,
      () {
        final tag = _define(ClassTag(a)), other = _define(ValueTag(b, _tags));
        return _choose(
          _define(WordEquals(tag, other)),
          () => first.values.fold(same, (rest, t) {
            final kind = t.bindsAddress ? null : t.bound;
            final tags = t.comparesTypes ? [t.tag] : alike[kind]!;
            return () => _choose(
              _isAmong(tag, tags),
              () => _boolean(_holdSame(t, a, b)),
              rest,
            );
          })(),
          () => _equalsAcross(targets, a, b, tag, other),
        );
      },
    );
  }

  /// Whether [a] and [b], two objects of [target], hold the same.
  ValueId _holdSame(_Target target, ValueId a, ValueId b) {
    var all = _holdSameBound(target, a, b);
    for (final i in target.told) {
      _Typed held(ValueId object) =>
          .of(sources._typeKind, _heldType(object, target, i));
      final one = _equality(held(a), held(b));
      all = all == null ? one : _define(IntAnd(all, one));
    }
    return all!;
  }

  /// Whether [a] and [b] of [target] bind the same object, or null if it binds
  /// none.
  ValueId? _holdSameBound(_Target target, ValueId a, ValueId b) {
    if (target.bindsAddress) {
      return _define(
        WordEquals(
          _define(ReadField(a, 0, reference: true)),
          _define(ReadField(b, 0, reference: true)),
        ),
      );
    }
    if (target.bound case final kind?) {
      return _identical(_inFields(a, kind, 0), _inFields(b, kind, 0));
    }
    return null;
  }
}

/// What tells objects of one function from each other.
extension on _Target {
  /// The places of the type arguments that only an object tells. One receiver
  /// has the same for its class.
  /// [Instantiation](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L13852-L13881)
  List<int> get told => [
    for (final (i, type) in arguments.indexed)
      if (type.isOpen &&
          (bound == null || parameters[i].owner is! InterfaceElement))
        i,
  ];

  /// Whether such types tell its objects from others.
  bool get comparesTypes =>
      (bound == null ? element is! LocalFunctionElement : comparesBound) &&
      told.isNotEmpty;

  /// Whether two of its objects can be equal.
  bool get comparesFields => comparesBound || comparesTypes;

  /// The method that its objects close over, with how they hold the receiver.
  (ExecutableElement, _Kind?)? get method =>
      comparesBound ? (element, bindsAddress ? null : bound) : null;

  /// The places of the type arguments that are the method's own, and not those
  /// of the declaration around it.
  List<int> get ownPlaces => [
    for (var i = 0; i < arguments.length; i++)
      if (parameters[i].owner is! InterfaceElement) i,
  ];
}
