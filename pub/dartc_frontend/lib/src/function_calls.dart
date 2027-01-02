part of '../dartc_frontend.dart';

/// Calls of functions, whatever names or holds them.
extension on _Builder {
  _Typed _applied(Node node, Node callee) {
    final outer = _callee;
    _callee = _memberOf(callee);
    final function = _expression(callee), types = source.arguments(node);
    _callee = outer;
    if (source.meant(node) case final MethodElement call) {
      final args = _arguments(node);
      if (_isExtension(call)) {
        return _extensionCall(
          call,
          function,
          args,
          target: callee,
          types: types,
        );
      }
      final type = substitute(call.returnType, call.typeParameters, types);
      final receiver = model.interfaceOf(source.type(callee));
      final owner = receiver.asInstanceOf(
        call.enclosingElement as InterfaceElement,
      )!;
      return _sendTo(
        call,
        function,
        _message(.method, 'call', types),
        args,
        substitute(type, owner.element.typeParameters, owner.typeArguments),
        type,
        target: callee,
      );
    }
    return _lent(() {
      final args = _arguments(node);
      return _typeOf(callee) is FunctionType
          ? _callFunction(function, args, source.type(node), types: types)
          : _callValue(function, args, types);
    });
  }

  /// What tells the member that gives the function [callee]: the operand that
  /// has it or, where that is implicit, its name.
  Node? _memberOf(Node callee) {
    callee = source.bare(callee);
    var kind = source.kind(callee);
    if (kind == .call) {
      final called = source.left(callee);
      if (source.meant(callee) is MethodElement) return called;
      callee = source.bare(called);
      kind = source.kind(callee);
    }
    return switch (kind) {
      .name => callee,
      .property ||
      .nullProperty ||
      .element ||
      .nullElement => source.left(callee),
      .negate || .complement => source.left(callee),
      _ when _operators.containsKey(kind) => source.left(callee),
      _ => null,
    };
  }

  /// Actual indices in the order of [parameters], or of those of [target]. A
  /// missing optional argument uses its default. Reject an incompatible shape
  /// before binding any of the values.
  /// [Method lookup](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L3363-L3388)
  List<int?>? _argumentSlots(
    ExecutableElement target,
    Iterable<String?> names, {
    List<Parameter>? parameters,
  }) {
    final positional = <int>[], named = <String, int>{};
    for (final (i, name) in names.indexed) {
      if (name == null) {
        positional.add(i);
      } else {
        named[name] = i;
      }
    }
    var i = 0;
    final slots = <int?>[];
    for (final p in parameters ?? target.formalParameters) {
      if (p.isNamed && p.name!.startsWith('_') && target.library != library) {
        throw const _OutsideSlice();
      }
      final slot = p.isNamed
          ? named.remove(p.name)
          : positional.elementAtOrNull(i++);
      if (slot == null && p.isRequired) return null;
      slots.add(slot);
    }
    return i < positional.length || named.isNotEmpty ? null : slots;
  }

  /// Bind only after evaluating every argument in source order. Defaults and
  /// requiredness belong to the selected function, including its override.
  /// [Binding actuals](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L13332-L13371)
  List<_Typed> _bindArguments(
    _Routine target,
    List<_Argument> args, {
    bool dynamicCall = false,
    bool isOpen = false,
    bool Function()? isOwn,
    bool? checks,
  }) {
    final slots = _argumentSlots(target.element, args.map((a) => a.name));
    if (slots == null) {
      if (dynamicCall) _absentMember();
      throw const _OutsideSlice();
    }
    final parameters = target.element.formalParameters;
    final actual = [
      for (var i = 0; i < slots.length; i++)
        if (slots[i] case final slot?)
          args[slot].value
        else
          _default(parameters[i]),
    ];
    return [
      for (final (i, p) in parameters.indexed)
        _argumentFor(
          p,
          target.typeOf(p),
          actual[i],
          isOpen: isOpen,
          checks: (checks ?? dynamicCall) || target.inherited != null,
          isOwn: isOwn,
          given: slots[i] != null ? target.resolve(p.type) : null,
        ),
    ];
  }

  /// [value] as [p] of the type [type] takes it. It loses the function that it
  /// is if the callee gains nothing from that. If [isOpen] says that the call
  /// can reach many functions, it becomes what [type] tells, or each of them
  /// would need code for each kind of value. A static type can only promise too little
  /// for a covariant parameter, or if the call [checks] all of them. Only a
  /// declaration makes one covariant if the receiver [isOwn]. An argument that
  /// is [given] as that type cannot be the null of one that is left out.
  _Typed _argumentFor(
    FormalParameterElement p,
    DartType type,
    _Typed value, {
    required bool isOpen,
    required bool checks,
    required bool Function()? isOwn,
    DartType? given,
  }) {
    final wanted = given ?? type;
    final isChecked =
        checks ||
        _isCovariant(p, byClass: false) ||
        _isCovariant(p, byClass: true) &&
            _needsCheck(wanted, value) &&
            (isOwn == null || !isOwn());
    final taken = _passedAs(type, isChecked ? _checked(wanted, value) : value);
    if (!isOpen) _showAs(type, taken);
    return switch ((taken.kind, _declared(type))) {
      (_Functions(isOpen: false, :final nullable), final _Functions formal)
          when isOpen || !sources._isCalled(p) =>
        _as(taken, formal._or(nullable: nullable)),
      (_, _Value.managed) when isOpen => _as(taken, _Value.managed),
      (final _Record record, _Value.managed)
          when p.type is TypeParameterType &&
              p.isChecked &&
              _sharedRecords(p, record) =>
        _as(taken, _Value.managed),
      _ => taken,
    };
  }

  bool _isCovariant(FormalParameterElement p, {required bool byClass}) =>
      switch (p.enclosingElement) {
        MethodElement() ||
        SetterElement() => byClass ? p.isChecked : p.isCovariant,
        _ => false,
      };

  /// [value], which can have another type, as a parameter of [type] takes it.
  _Typed _parameter(DartType type, _Typed value) =>
      _passedAs(type, _checked(type, value));

  _Typed _passedAs(DartType type, _Typed value) {
    final formal = _declared(type);
    if (formal == null) throw const _OutsideSlice();
    return switch ((value.kind, formal)) {
      // Shared code can have known less of it than the parameter promises.
      (
        _Functions(type: final own?, :final nullable),
        final _Functions promised && _Functions(:final type?),
      )
          when !model.isSubtypeOf(own, type) =>
        value.as(promised._or(nullable: nullable)),
      _ when sources._specializes(formal) => value,
      // The words are the same, and the callee learns whether it is ever null.
      (_Value.string || _Value.nullValue, _Value.optionalString) => value,
      _ => _as(value, formal),
    };
  }

  /// Whether enough kinds of record reach [p] to pay for shared code.
  /// Earlier callers must make the same decision as later ones.
  bool _sharedRecords(FormalParameterElement p, _Record kind) {
    if (_outline) return true;
    final (:kinds, :users) = sources._recordArguments[p] ??= (
      kinds: <_Record>{},
      users: <_Unit>{},
    );
    if (kinds.length > _few) return true;
    kinds.add(kind);
    if (kinds.length > _few) {
      sources._rebuild(users);
      users.clear();
      return true;
    }
    users.add(_unit);
    return false;
  }

  /// The constant a missing optional parameter takes. That of a redirecting
  /// factory comes from the constructor it leads to.
  _Typed _default(FormalParameterElement p) {
    if (p.redirected case final next?) return _default(next);
    final value = p.defaultValue;
    return value == null ? _null : _constant(value);
  }

  /// A [function object](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L22490-L22494)
  /// and its `call` method share a signature. The call gives a value of the
  /// type [result].
  _Typed _callFunction(
    _Typed function,
    List<_Argument> args,
    DartType result, {
    List<DartType> types = const [],
    bool dynamicCall = false,
  }) {
    final kind = function.kind;
    if (kind is! _Functions || kind.nullable) throw const _OutsideSlice();
    types = [for (final t in types) scope.resolve(t)];
    final checks = dynamicCall || !_takes(function.type, args);
    if (!kind.isOpen) {
      final value = _callTargets(
        dynamicCall
            ? kind.targets
            : _callees(kind, args, types.length, checks: checks),
        function.word,
        args,
        types,
        dynamicCall: dynamicCall,
        checks: checks,
        isOpen: false,
      );
      return dynamicCall ? value : _refined(value, result);
    }
    final own = _declared(result);
    if (own == null) throw const _OutsideSlice();
    final held = _sharedResult(own, switch (kind.type) {
      FunctionType(:final returnType) => returnType,
      _ => null,
    });
    if (kind.type case final FunctionType type when !dynamicCall) {
      args = _asTaken(type, function.type, args);
    }
    final value = _callOpen(
      function,
      args,
      types,
      held,
      dynamicCall: dynamicCall,
      checks: checks,
    );
    return _as(value, own);
  }

  /// Whether a function of the static type [type] takes [args]. The receiver
  /// that a function comes from can have narrower type arguments than its own
  /// static type says. Only what stands for a type parameter of the function
  /// itself is given by the call.
  bool _takes(DartType? type, List<_Argument> args) {
    if (type is! FunctionType) return true;
    final parameters = _parametersFor(args, type.formalParameters);
    return args.indexed.every((a) {
      final own = parameters[a.$1]!.type;
      return own is TypeParameterType &&
              type.typeParameters.contains(own.element) ||
          _proves(a.$2.value, own);
    });
  }

  /// Which of [formals] takes each of [args], or null where none does.
  List<Parameter?> _parametersFor(
    List<_Argument> args,
    List<Parameter> formals,
  ) {
    final positional = formals.where((p) => p.isPositional).iterator;
    return [
      for (final a in args)
        a.name == null
            ? (positional.moveNext() ? positional.current : null)
            : formals.where((p) => p.name == a.name).firstOrNull,
    ];
  }

  /// What a [function] itself has for [message].
  _Typed? _functionMember(
    _Typed function,
    _Message message,
    List<_Argument> args,
  ) => switch ((message.access, message.name)) {
    (.method || .call, 'call') => _callFunction(
      function,
      args,
      model.dynamicType,
      types: message.types,
      dynamicCall: true,
    ),
    (.getter, 'call') => function,
    (.method, 'toString') when args.isEmpty => _stringOf(function),
    (.getter, 'runtimeType') => _runtimeType(function),
    (.getter, 'hashCode') => _functionHash(function),
    (.method, '==') when args.length == 1 => _boolean(
      _equality(function, args.single.value),
    ),
    (.method, 'noSuchMethod') when _isAlone(args) => _refused(function, args),
    _ => null,
  };

  _Typed _callTargets(
    List<_Target> targets,
    ValueId function,
    List<_Argument> args,
    List<DartType> types, {
    required bool dynamicCall,
    required bool checks,
    required bool isOpen,
  }) {
    return _selectByTag(
      _byTag(targets, args, types, dynamicCall: dynamicCall),
      () => _define(ClassTag(function)),
      (t, _, _) => _entering(t, function, () {
        if (dynamicCall && !_isFit(t, args, types)) _absentMember();
        final own = _routineOf(t);
        final code = dynamicCall
            ? _dynamicTarget(own, types)
            : _bounding(own.instantiate(types));
        return _enterFunction(
          code,
          _boundIn(function, t),
          args,
          dynamicCall: dynamicCall,
          checks: checks,
          isOpen: isOpen,
        );
      }),
    );
  }

  /// The function of [t] with the types that its objects hold.
  _Routine _routineOf(_Target t) => t.routine.of(sources._enteredArguments(t));

  /// The first argument that [function], an object of [target], gives.
  _Typed? _boundIn(ValueId function, _Target target) => switch (target.bound) {
    final bound? => _inFields(function, bound, 0),
    _ when target.element is LocalFunctionElement => .of(
      _Functions([target]),
      function,
    ),
    _ => null,
  };

  /// [routine] with the [types] of a call that no static type checked, if it
  /// has as many.
  /// [Actual type arguments](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L13319-L13351)
  _Routine _dynamicTarget(_Routine routine, List<DartType> types) => _bounding(
    types.isEmpty ? _withBounds(routine) : routine.instantiate(types),
  );

  /// [routine], whose own type arguments have to be within the bounds. A
  /// receiver can have narrower ones than its static type says.
  _Routine _bounding(_Routine routine) {
    final parameters = switch (routine.element) {
      ConstructorElement(:final enclosingElement) =>
        enclosingElement.typeParameters,
      final function => function.typeParameters,
    };
    final arguments = routine.types.skip(
      routine.types.length - parameters.length,
    );
    for (final (i, argument) in arguments.indexed) {
      final declared = parameters[i].bound;
      final bound = routine.resolve(declared);
      if (model.isSubtypeOf(argument, bound)) continue;
      if (!argument.isOpen && !bound.isOpen) _fail(.typeError);
      _require(_isSubtypeWord(_typeWord(argument), bound), .typeError);
    }
    return routine;
  }

  /// Runs [target] on [self], what its function object is bound to.
  _Typed _enterFunction(
    _Routine target,
    _Typed? self,
    List<_Argument> args, {
    required bool dynamicCall,
    required bool checks,
    required bool isOpen,
  }) {
    if (_isForeign(target.element) && target.element.isExternal) {
      return _callPointer(target, self!.word, args, dynamicCall);
    }
    if (!sources._supports(target)) throw const _OutsideSlice();
    final bound = _bindArguments(
      target,
      args,
      dynamicCall: dynamicCall,
      checks: checks,
      isOpen: isOpen,
    );
    return target.element is ConstructorElement
        ? _instantiate(target, bound)
        : _staticCall(target, [?self, ...bound]);
  }

  _Typed _call(ExecutableElement target, Node node, List<DartType> types) {
    if (target.library.isDartCore) {
      switch (target.name) {
        case 'print' when !_outline && !sources._redirectsPrint:
          _prints = true;
          return _print(source.values(node).single);
        case 'identical':
          final [a, b] = _arguments(node);
          return _boolean(_identical(a.value, b.value));
      }
    }
    final given = [for (final t in types) scope.resolve(t)];
    if (_isPrimitive(target)) {
      final args = [for (final a in _arguments(node)) a.value];
      return switch (target.name) {
        'known' => _knownAs(given.single, args.single),
        'held' => _as(
          args.single,
          _declared(given.single)!,
        ).typed(given.single),
        'own' => _ownAs(given.single, args.single),
        'isOwn' => _isOwn(given.single, args.single),
        // Code that serves only one type yet knows it. The answer is the same as
        // in the code for all, for both may handle the same object.
        'holdsObjects' => _flag(!isExact(given.single)),
        final name &&
            ('entryOf' || 'startWalk' || 'nextIn' || 'priorIn' || 'restOf') =>
          _callOwn('_$name', given, args),
        final name && ('codeForThreads' || 'codeForSignals') => _wordFunction(
          given.single as FunctionType,
          args.single,
          .current,
          heapless: name == 'codeForSignals' ? .inSignal : .inThread,
        ),
        final name => _primitive(name, args),
      };
    }
    if (target.isExternal && sources.isRuntime) {
      return _callRuntime(target, [for (final a in _arguments(node)) a.value]);
    }
    if (target.isExternal && _isForeign(target)) {
      return _foreignCall(target, given, node);
    }
    if (target.isExternal && _isOfThreads(target)) {
      return _startThread(target, node);
    }
    if (_isNative(target)) {
      return _lent(
        () =>
            _callExternal(target, [for (final a in _arguments(node)) a.value]),
      );
    }
    final routine = _Routine(target, given);
    if (!sources._supports(routine)) throw const _OutsideSlice();
    return _staticCall(routine, _bindArguments(routine, _arguments(node)));
  }

  /// [An external function that has no body](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L2818-L2823)
  /// throws. Only the libraries and C can give one.
  void _connect(ExecutableElement target) {
    if (!_isExternal(target) || _isPrimitive(target) || _isNative(target)) {
      return;
    }
    if (target.library.isInSdk) throw const _OutsideSlice();
    _absentMember();
  }

  /// Calls [target] with one value for each of its parameters.
  _Typed _staticCall(_Routine target, List<_Typed> args) {
    if (_unknownAmong(target.types) != null &&
        !model.sharing.canShare(target.element)) {
      return _perTypeOf(
        '${declarationOf(target.element)}',
        target.types,
        target.returnType,
        args,
        (f, args, types) {
          final own = target.of(types);
          return f._staticCall(own, f._argumentsFor(own, args));
        },
      );
    }
    _connect(target.element);
    if (_outline) {
      final limits = sources._limitsOf(target);
      args = [
        for (final (i, a) in args.indexed)
          switch (limits[i]) {
            final limit? when a.kind is! _Box && a.kind is! _Suspended && a.kind != limit => _as(
              a,
              limit,
            ),
            _ => a,
          },
      ];
    }
    final result = sources._resultOf(target.canonical);
    final id = request(target, [for (final a in args) a.kind]);
    final words = _hiddenFor(sources._instances[id]!, target.types);
    final value = _calling(id, [
      ...args,
      ...words,
    ], result).created(sources._creationIn(target));
    return target.isBody || target.canonical == target && target.types.isEmpty
        ? value
        : _refined(value, target.returnType);
  }

  _Typed _calling(Declaration id, List<_Typed> args, _Kind result) => _resultOf(
    StaticCall(
      id,
      [for (final a in args) ...a.lanes],
      signature: sources._callSignature([for (final a in args) a.kind], result),
    ),
    result,
  );

  /// Makes the call [op], which gives a value of the kind [result].
  _Typed _resultOf(FunctionOp op, _Kind result) {
    final call = _called(op);
    final width = result.lanes.length;
    return _Typed(result, [
      if (width == 1)
        call
      else
        for (var i = 0; i < width; i++) _define(ProjectRecord(call, i)),
    ]);
  }

  /// [Identity](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L8569-L8600)
  ValueId _identical(_Typed left, _Typed right) {
    final a = left.kind, b = right.kind;
    // A record has no identity but that of its fields.
    // [Records](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/records/feature-specification.md#L773-L790)
    if (a is _Record && b is _Record) {
      return _sameRecords(left, right, _identical);
    }
    if (_numbers(a) != null && _numbers(b) != null) {
      return _sameLanes(left, right);
    }
    if (_areLanes(a)) return _equality(left, right);
    if (_areLanes(b)) return _equality(right, left);
    if (_isNamed(a) || _isNamed(b)) {
      return _define(WordEquals(_toGeneral(left).word, _toGeneral(right).word));
    }
    if (a == b && (_comparesWords(a) || _isHidden(a))) {
      return [
        for (final (i, word) in left.lanes.indexed)
          _define(WordEquals(word, right.lanes[i])),
      ].reduce((x, y) => _define(IntAnd(x, y)));
    }
    return _generalCall(_identicalGeneral, [
      _toGeneral(left).word,
      _toGeneral(right).word,
    ]);
  }

  /// Whether [kind] is only of lanes. A field holds just their words, so they
  /// have no identity but that of those, which their operator == compares.
  bool _areLanes(_Kind kind) =>
      kind is _Instances &&
      kind.length > 0 &&
      kind.types.isEmpty &&
      kind.classes.every((c) => c.element.isLanes);

  /// Whether one word names each object of [kind]. A number has a word in each
  /// of its boxes.
  bool _isNamed(_Kind kind) =>
      kind is _Instances && !kind.classes.any((c) => c.element.isLanes) ||
      kind is _Functions ||
      kind == _Value.string ||
      kind == _Value.optionalString;
}
