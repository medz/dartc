part of '../dartc_frontend.dart';

/// Function.apply.
bool _isApply(MethodElement e) =>
    e.name == 'apply' &&
    e.enclosingElement?.name == 'Function' &&
    e.library.isDartCore;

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
    switch (function.kind) {
      case final _ForeignFunction kind:
        return _invokeForeign(
          node,
          function.word,
          kind.prototype,
          _foreignArguments(type as FunctionType, node.argumentList),
        );
      case _Value.allocate || _Value.free:
        final dart = type as FunctionType;
        final args = _foreignArguments(dart, node.argumentList);
        final result = _define(Invoke(function.word, args));
        return function.kind == _Value.free
            ? _null
            : .of(_Value.nativeAddress, result);
      default:
        final args = _arguments(node.argumentList);
        return type is FunctionType
            ? _callFunction(
                function,
                args,
                node.staticType!,
                types: node.typeArgumentTypes ?? const [],
              )
            : _callValue(function, args, node.typeArgumentTypes);
    }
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
        _parameter(target.typeOf(p), actual[i]),
    ];
  }

  /// [value] as a parameter of [type] takes it.
  _Typed _parameter(DartType type, _Typed value) {
    final formal = _declared(type);
    if (formal == null) throw const _OutsideSlice();
    final checked = _checked(type, value);
    return sources._specializes(formal) ? checked : _as(checked, formal);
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
    if (kind.isOpen) {
      final given = _declared(result);
      if (given == null) throw const _OutsideSlice();
      final key = _messageKey(_message(.method, 'call', types), args);
      return _defer(
        (
          library: 'dartc:functions',
          name: '${kind.key}.$key${dynamicCall ? ' dynamic' : ''} ${given.key}',
        ),
        [function, for (final a in args) a.value],
        given,
        (f, words) => f._callTargets(
          f._targetsOf(kind),
          words.first.word,
          [
            for (final (i, a) in args.indexed)
              (name: a.name, value: words[i + 1]),
          ],
          types,
          dynamicCall,
        ),
      );
    }
    return _callTargets(kind.targets, function.word, args, types, dynamicCall);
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
    List<DartType> types,
    bool dynamicCall,
  ) {
    if (targets.isEmpty) _unreachable();
    return _selectByTag(
      targets.length,
      () => _define(ClassTag(function)),
      (i) => targets[i].tag,
      (lo, hi) {
        if (lo + 1 < hi) return null;
        final t = targets[lo];
        final code = dynamicCall
            ? _dynamicTarget(t.routine, types)
            : _Routine(t.element, [...t.routine.types, ...types]);
        final self = switch (t.bound) {
          final bound? => _inFields(function, bound, 0),
          _ when t.element is LocalFunctionElement => _Typed.of(
            _Functions([t]),
            function,
          ),
          _ => null,
        };
        return _enterFunction(code, self, args, dynamicCall);
      },
    );
  }

  /// [routine] with the [types] of a call that no static type checked.
  /// [Actual type arguments](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13317-L13349)
  _Routine _dynamicTarget(_Routine routine, List<DartType> types) {
    final parameters = [
      if (routine.isGeneric) ...routine.element.typeParameters,
    ];
    if (types.isEmpty && parameters.isNotEmpty) return _withBounds(routine);
    if (parameters.length != types.length) _absentMember();
    final target = _Routine(routine.element, [...routine.types, ...types]);
    for (final (i, p) in parameters.indexed) {
      if (p.bound case final bound?
          when !library.typeSystem.isSubtypeOf(
            types[i],
            target.resolve(bound),
          )) {
        _fail(.typeError);
      }
    }
    return target;
  }

  /// Runs [target] on [self], what its function object is bound to.
  _Typed _enterFunction(
    _Routine target,
    _Typed? self,
    List<_Argument> args,
    bool dynamicCall,
  ) {
    if (!sources._supports(target)) throw const _OutsideSlice();
    final bound = _bindArguments(target, args, dynamicCall: dynamicCall);
    return target.element is ConstructorElement
        ? _instantiate(target, bound)
        : _staticCall(target, [?self, ...bound]);
  }

  _Typed _apply(MethodInvocation node) {
    final list = node.argumentList.arguments;
    if (list.length < 2 ||
        list.length > 3 ||
        list.any((a) => a is NamedArgument)) {
      throw const _OutsideSlice();
    }
    final function = _expression(list.first.argumentExpression);
    final args = <_Argument>[];
    final positional = list[1].argumentExpression.unParenthesized;
    if (positional is ListLiteral) {
      for (final item in positional.elements) {
        if (item is! Expression) throw const _OutsideSlice();
        args.add((name: null, value: _applyArgument(item, positional)));
      }
    } else if (positional is! ast.NullLiteral) {
      throw const _OutsideSlice();
    }
    final named = list.elementAtOrNull(2)?.argumentExpression.unParenthesized;
    if (named is SetOrMapLiteral && named.isMap) {
      final entries = <String, _Argument>{};
      for (final entry in named.elements) {
        if (entry is! MapLiteralEntry ||
            entry.key is! SymbolLiteral ||
            entry.keyQuestion != null ||
            entry.valueQuestion != null) {
          throw const _OutsideSlice();
        }
        final key = _symbolText(entry.key as SymbolLiteral);
        entries[key] = (name: key, value: _applyArgument(entry.value, named));
      }
      args.addAll(entries.values);
    } else if (named != null && named is! ast.NullLiteral) {
      throw const _OutsideSlice();
    }
    return _callValue(function, args);
  }

  _Typed _applyArgument(Expression item, TypedLiteral literal) => _evaluated(
    item,
    (literal.staticType as InterfaceType).typeArguments.last,
  );

  _Typed _call(
    ExecutableElement target,
    ArgumentList list, [
    List<DartType>? types,
  ]) {
    if (executable && target.isExternal) {
      if (sources.foreign?.binding(target, list) case final binding?) {
        return _boundCall(target, list, binding);
      }
    }
    if (target.library.isDartCore) {
      switch (target.name) {
        case 'print' when executable && !sources._redirectsPrint:
          _prints = true;
          return _print(list.arguments.single.argumentExpression);
        case 'identical':
          final [a, b] = _arguments(list);
          return _boolean(_identical(a.value, b.value));
      }
    }
    if (target.library.uri.toString() == 'dart:math') {
      if (_mathCall(target.name!, list) case final value?) return value;
    }
    if (_isPrimitive(target)) {
      return _primitive(target.name!, [
        for (final a in _arguments(list)) a.value,
      ]);
    }
    final routine = _Routine(target.baseElement, [
      for (final t in types ?? const <DartType>[]) scope.resolve(t),
    ]);
    if (!sources._supports(routine)) throw const _OutsideSlice();
    return _staticCall(routine, _bindArguments(routine, _arguments(list)));
  }

  /// [An external function that has no body](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L2816-L2821)
  /// throws. Only the libraries and C can give one.
  void _connect(ExecutableElement target) {
    final (external, metadata) = switch (target) {
      PropertyAccessorElement(
        isOriginVariable: true,
        variable: FieldElement(:final isExternal, :final metadata) ||
            TopLevelVariableElement(:final isExternal, :final metadata),
      ) =>
        (isExternal, metadata),
      _ => (target.isExternal, target.metadata),
    };
    if (!external || _isPrimitive(target)) return;
    if (!executable ||
        target.library.isInSdk ||
        metadata.annotations.any(
          (a) => _ffi(a.computeConstantValue()?.type, 'Native'),
        )) {
      throw const _OutsideSlice();
    }
    _absentMember();
  }

  /// Calls [target] with one value for each of its parameters.
  _Typed _staticCall(_Routine target, List<_Typed> args) {
    _connect(target.element);
    final result = sources._resultOf(target);
    final id = request(target, [for (final a in args) a.kind]);
    return _calling(id, args, result);
  }

  _Typed _calling(Declaration id, List<_Typed> args, _Kind result) {
    final call = _called(
      StaticCall(id, [
        for (final a in args) ...a.lanes,
      ], signature: _callSignature([for (final a in args) a.kind], result)),
    );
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
    // Unboxed records have no stable object identity. Even on matching
    // fields, identity is optional.
    // [Records](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L773-L782)
    if (a is _Record || b is _Record) {
      final (x, y) = (_isNull(left), _isNull(right));
      return x == null || y == null ? _literal(0) : _define(IntAnd(x, y));
    }
    if (_numbers(a) != null && _numbers(b) != null) {
      return _sameLanes(left, right);
    }
    if (a is _Instances && b is _Instances ||
        a is _Functions && b is _Functions ||
        a == b && (_comparesWords(a) || _isHidden(a))) {
      return [
        for (final (i, word) in left.lanes.indexed)
          _define(WordEquals(word, right.lanes[i])),
      ].reduce((x, y) => _define(IntAnd(x, y)));
    }
    if (!executable) throw const _OutsideSlice();
    return _generalCall(_identicalGeneral, [
      _toGeneral(left).word,
      _toGeneral(right).word,
    ]);
  }
}
