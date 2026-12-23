part of '../dartc_frontend.dart';

/// Calls of functions, whatever names or holds them.
extension on _Builder {
  _Typed _applied(FunctionExpressionInvocation node) {
    final function = _expression(node.function);
    if (node.element case final MethodElement call) {
      final args = _arguments(node.argumentList);
      return _isExtension(call)
          ? _extensionCall(
              call,
              function,
              args,
              source: node.function,
              types: node.typeArgumentTypes,
            )
          : _send(
              function,
              _message(.method, 'call', node.typeArgumentTypes),
              args,
              (node.staticInvokeType as FunctionType).returnType,
            );
    }
    final type = node.function.staticType!;
    return _lent(() {
      final args = _arguments(node.argumentList);
      return type is FunctionType
          ? _callFunction(
              function,
              args,
              node.staticType!,
              types: node.typeArgumentTypes ?? const [],
            )
          : _callValue(function, args, node.typeArgumentTypes);
    });
  }

  /// Actual indices in formal parameter order. A missing optional
  /// argument uses its default. Reject an incompatible shape before
  /// binding any of the values.
  /// [Method lookup](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L3361-L3386)
  List<int?>? _argumentSlots(
    ExecutableElement target,
    Iterable<String?> names,
  ) {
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
    for (final p in target.formalParameters) {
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
  /// [Binding actuals](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13330-L13369)
  List<_Typed> _bindArguments(
    _Routine target,
    List<_Argument> args, {
    bool dynamicCall = false,
    bool isOpen = false,
    bool isOwn = false,
    bool? checks,
  }) {
    final slots = _argumentSlots(target.element, args.map((a) => a.name));
    if (slots == null) {
      if (dynamicCall) _absentMember();
      throw const _OutsideSlice();
    }
    final parameters = target.element.formalParameters;
    final actual = [
      for (final (i, slot) in slots.indexed)
        slot == null ? _default(parameters[i]) : args[slot].value,
    ];
    return [
      for (final (i, p) in parameters.indexed)
        _argumentFor(
          p,
          target.typeOf(p),
          actual[i],
          isOpen: isOpen,
          checks: checks ?? dynamicCall,
          isOwn: isOwn,
        ),
    ];
  }

  /// [value] as [p] of the type [type] takes it. It loses the function that it
  /// is if the callee gains nothing from that. If [isOpen] says that the call
  /// can reach many functions, it becomes what [type] tells, or each of them
  /// would need code for each kind of value. A static type can only promise too little
  /// for a covariant parameter, or if the call [checks] all of them. Only a
  /// declaration makes one covariant if the receiver [isOwn].
  _Typed _argumentFor(
    FormalParameterElement p,
    DartType type,
    _Typed value, {
    required bool isOpen,
    required bool checks,
    required bool isOwn,
  }) {
    final taken = checks || _isCovariant(p, byClass: !isOwn)
        ? _parameter(type, value)
        : _passedAs(type, value);
    return switch ((taken.kind, _declared(type))) {
      (_Functions(isOpen: false, :final nullable), final _Functions formal)
          when isOpen || !sources._isCalled(p) =>
        _as(taken, formal._or(nullable: nullable)),
      (_, _Value.managed) when isOpen => _as(taken, _Value.managed),
      _ => taken,
    };
  }

  bool _isCovariant(FormalParameterElement p, {required bool byClass}) =>
      switch (p.enclosingElement) {
        final ExecutableElement e
            when e is MethodElement || e is SetterElement =>
          p.isCovariant ||
              byClass && isCovariant(e, e.formalParameters.indexOf(p)),
        _ => false,
      };

  /// [value], which can have another type, as a parameter of [type] takes it.
  _Typed _parameter(DartType type, _Typed value) =>
      _passedAs(type, _checked(type, value));

  _Typed _passedAs(DartType type, _Typed value) {
    final formal = _declared(type);
    if (formal == null) throw const _OutsideSlice();
    return sources._specializes(formal) ? value : _as(value, formal);
  }

  /// The constant a missing optional parameter takes. That of a redirecting
  /// factory comes from the constructor it leads to.
  _Typed _default(FormalParameterElement p) {
    if (p.enclosingElement case ConstructorElement(
      isFactory: true,
      :final formalParameters,
      redirectedConstructor: final next?,
    )) {
      final parameters = next.baseElement.formalParameters;
      return _default(
        p.isNamed
            ? parameters.firstWhere((q) => q.name == p.name)
            : parameters[formalParameters.indexOf(p)],
      );
    }
    return p.hasDefaultValue ? _constant(p.computeConstantValue()) : _null;
  }

  /// A [function object](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L22484-L22488)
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
        kind.targets,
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
    final given = _sharedResult(own, switch (kind.type) {
      FunctionType(:final returnType) => returnType,
      _ => null,
    });
    final how = dynamicCall ? ' dynamic' : (checks ? ' checked' : '');
    Declaration name(List<DartType> types) => (
      library: 'dartc:functions',
      name:
          '${kind.key}.${_messageKey(_message(.method, 'call', types), args)}'
          '$how ${given.key}',
    );
    _Typed among(
      _Builder f,
      List<_Target> targets,
      List<_Typed> words,
      List<DartType> types,
    ) => f._callTargets(
      targets,
      words.first.word,
      _passed(args, words),
      types,
      dynamicCall: dynamicCall,
      checks: checks,
      isOpen: true,
    );
    if (kind.type case final FunctionType type when !dynamicCall) {
      args = _asTaken(type, function.type, args);
    }
    final values = [function, for (final a in args) a.value];
    final value = _deferFor(types, name, values, given, (f, words, types) {
      final targets = f._targetsOf(kind);
      final byTag = [for (final t in targets) (t.tag, t)];
      return _needsTable(byTag)
          ? f._callSelected(
              byTag,
              types,
              name,
              words,
              given,
              (f, target, words, types) => among(f, [target], words, types),
            )
          : among(f, targets, words, types);
    });
    return _as(value, own);
  }

  /// The [args] as a function of the type [type] takes them, so that one
  /// function serves all calls with it. It says Never for what only the type
  /// [seen] by the call tells.
  List<_Argument> _asTaken(
    FunctionType type,
    DartType? seen,
    List<_Argument> args,
  ) {
    final own = _parametersFor(args, type.formalParameters);
    final known = seen is FunctionType
        ? _parametersFor(args, seen.formalParameters)
        : own;
    return [
      for (final (i, (:name, :value)) in args.indexed)
        (
          name: name,
          value: _asKnown(
            (own[i].type is NeverType ? known : own)[i].type,
            value,
          ),
        ),
    ];
  }

  /// Whether a function of the static type [type] takes [args]. The receiver
  /// that a function comes from can have narrower type arguments than its own
  /// static type says.
  bool _takes(DartType? type, List<_Argument> args) {
    if (type is! FunctionType) return true;
    final parameters = _parametersFor(args, type.formalParameters);
    return args.indexed.every((a) {
      final own = parameters[a.$1].type;
      return own is TypeParameterType || _proves(a.$2.value, own);
    });
  }

  /// Which of [formals] takes each of [args].
  List<FormalParameterElement> _parametersFor(
    List<_Argument> args,
    List<FormalParameterElement> formals,
  ) {
    final positional = formals.where((p) => p.isPositional).iterator;
    return [
      for (final a in args)
        a.name == null
            ? (positional..moveNext()).current
            : formals.firstWhere((p) => p.name == a.name),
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
      library.typeProvider.dynamicType,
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
    if (targets.isEmpty) _unreachable();
    return _selectByTag(
      [for (final t in targets) (t.tag, t)],
      () => _define(ClassTag(function)),
      (t, _, _) => _entering(t, function, () {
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

  /// [routine] with the [types] of a call that no static type checked.
  /// [Actual type arguments](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13317-L13349)
  _Routine _dynamicTarget(_Routine routine, List<DartType> types) {
    final parameters = routine.ownParameters;
    if (types.isEmpty) return _bounding(_withBounds(routine));
    if (parameters.length != types.length) _absentMember();
    return _bounding(routine.instantiate(types));
  }

  /// [routine], whose own type arguments have to be within the bounds. A
  /// receiver can have narrower ones than its static type says.
  _Routine _bounding(_Routine routine) {
    final own = switch (routine.element) {
      ConstructorElement(:final enclosingElement) => enclosingElement,
      final function => function,
    };
    final parameters = own.typeParameters;
    final arguments = routine.types.skip(
      routine.types.length - parameters.length,
    );
    for (final (i, argument) in arguments.indexed) {
      final declared = parameters[i].bound;
      if (declared == null) continue;
      final bound = routine.resolve(declared);
      if (library.typeSystem.isSubtypeOf(argument, bound)) continue;
      if (!_isOpen(argument) && !_isOpen(bound)) _fail(.typeError);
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

  _Typed _call(
    ExecutableElement target,
    ArgumentList list, [
    List<DartType>? types,
  ]) {
    if (target.library.isDartCore) {
      switch (target.name) {
        case 'print' when !sources._redirectsPrint:
          _prints = true;
          return _print(list.arguments.single.argumentExpression);
        case 'identical':
          final [a, b] = _arguments(list);
          return _boolean(_identical(a.value, b.value));
      }
    }
    final given = [
      for (final t in types ?? const <DartType>[]) scope.resolve(t),
    ];
    if (_isPrimitive(target)) {
      final args = [for (final a in _arguments(list)) a.value];
      return switch (target.name!) {
        'entryOf' => _callOwn('_entryOf', given, args),
        'codeForThreads' => _wordFunction(
          given.single as FunctionType,
          args.single,
          .current,
          forThreads: true,
        ),
        final name => _primitive(name, args),
      };
    }
    if (target.isExternal && _isForeign(target)) {
      return _foreignCall(target, given, list);
    }
    if (_isNative(target)) {
      return _lent(
        () =>
            _callExternal(target, [for (final a in _arguments(list)) a.value]),
      );
    }
    final routine = _Routine(target.baseElement, given);
    if (!sources._supports(routine)) throw const _OutsideSlice();
    return _staticCall(routine, _bindArguments(routine, _arguments(list)));
  }

  /// [An external function that has no body](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L2816-L2821)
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
    _connect(target.element);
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
    StaticCall(id, [
      for (final a in args) ...a.lanes,
    ], signature: _callSignature([for (final a in args) a.kind], result)),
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

  /// [Identity](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L8567-L8598)
  ValueId _identical(_Typed left, _Typed right) {
    final a = left.kind, b = right.kind;
    // A record has no identity but that of its fields.
    // [Records](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L773-L790)
    if (a is _Record && b is _Record) {
      return _sameRecords(left, right, _identical);
    }
    if (_numbers(a) != null && _numbers(b) != null) {
      return _sameLanes(left, right);
    }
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

  /// Whether one word names each object of [kind]. A number has a word in each
  /// of its boxes.
  bool _isNamed(_Kind kind) =>
      kind is _Instances ||
      kind is _Functions ||
      kind == _Value.string ||
      kind == _Value.optionalString;
}
