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
        return _callFunction(
          function,
          _arguments(node.argumentList),
          dynamicCall: type is! FunctionType,
        );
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

  /// The constant a missing optional parameter takes.
  _Typed _default(FormalParameterElement p) =>
      p.hasDefaultValue ? _constant(p.computeConstantValue()) : _null;

  /// A [function object](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L22484-L22488)
  /// and its `call` method share a signature. The actual declaration
  /// determines the result word, even when viewed through a wider type.
  _Typed _callFunction(
    _Typed function,
    List<_Argument> args, {
    bool dynamicCall = false,
  }) {
    final kind = function.kind;
    if (kind is! _Functions || kind.targets.isEmpty) {
      throw const _OutsideSlice();
    }
    return _selectTarget(kind.targets, function.word, (t) => t.tag, (t) {
      final target = t.routine;
      if (!sources._supports(target)) throw const _OutsideSlice();
      final bound = _bindArguments(target, args, dynamicCall: dynamicCall);
      if (t.element is ConstructorElement) return _instantiate(target, bound);
      final context = _contextKind(t);
      return _staticCall(target, [
        if (context != null)
          .of(
            context,
            kind.targets.length == 1
                ? function.word
                : _define(
                    ReadField(
                      function.word,
                      0,
                      reference: context.lanes.single.traced,
                    ),
                  ),
          ),
        ...bound,
      ]);
    });
  }

  /// What a function value carries besides its code, or null for nothing.
  _Kind? _contextKind(_Target target) => switch (target) {
    _Target(:final receiver?) => receiver.kind,
    _Target(element: LocalFunctionElement(), :final routine) =>
      closures.traced(routine) ? _Value.heapContext : _Value.context,
    _ => null,
  };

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
    return _callFunction(function, args, dynamicCall: true);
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
        case 'print' when executable:
          return _print(list.arguments.single.argumentExpression);
        case 'identical':
          final [a, b] = _arguments(list);
          return _boolean(_identical(a.value, b.value));
        case 'parse' when target.enclosingElement?.name == 'int':
          return _parseInt(_arguments(list));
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

  /// Calls [target] with one value for each of its parameters.
  _Typed _staticCall(_Routine target, List<_Typed> args) {
    final result = sources._resultOf(target);
    if (result is _Functions) {
      final plan = closures.plan(target);
      args = [
        ...args,
        .of(
          plan.traced ? _Value.heapContext : _Value.context,
          _newContext(plan),
        ),
      ];
    }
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

  bool _onlyRecords(_Kind kind) =>
      kind is _Record ||
      kind is _Shapes && kind.choices.every((c) => c.type is RecordType);

  /// [Identity](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L8567-L8598)
  ValueId _identical(_Typed left, _Typed right) {
    final a = left.kind, b = right.kind;
    // Unboxed records have no stable object identity. Even on matching
    // fields, identity is optional.
    // [Records](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L773-L782)
    if (_onlyRecords(a) || _onlyRecords(b)) return _literal(0);
    if (a is _Functions &&
        b is _Functions &&
        [...a.targets, ...b.targets].every(
          (t) =>
              t.element is TopLevelFunctionElement ||
              t.element is ConstructorElement,
        )) {
      return _functionEquals(a, left.word, b, right.word);
    }
    if (a is _Shapes &&
        b is _Shapes &&
        a.choices.every((c) => c.freshList) &&
        b.choices.every((c) => c.freshList)) {
      return _define(WordEquals(left.word, right.word));
    }
    if (_numbers(a) != null && _numbers(b) != null) {
      return _sameLanes(left, right);
    }
    if (a is _Instances && b is _Instances ||
        a is _ListOf && b is _ListOf ||
        a == b && _comparesWords(a)) {
      return _define(WordEquals(left.word, right.word));
    }
    if (!executable) throw const _OutsideSlice();
    return _generalCall(_identicalGeneral, [
      _toGeneral(left).word,
      _toGeneral(right).word,
    ]);
  }
}
