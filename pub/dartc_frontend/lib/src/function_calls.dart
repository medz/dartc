part of '../dartc_frontend.dart';

bool _isApply(MethodInvocation node) {
  final e = node.methodName.element;
  if (node.target case PrefixedIdentifier(:final prefix)
      when prefix.element is PrefixElement &&
          (prefix.element as PrefixElement).fragments.any(
            (f) => f.isDeferred,
          )) {
    return false;
  }
  return e is MethodElement &&
      e.isStatic &&
      e.name == 'apply' &&
      e.enclosingElement?.name == 'Function' &&
      e.library.isDartCore;
}

bool _certainlyNotInt(_Kind kind) => switch (kind) {
  _Instances() ||
  _Functions() ||
  _Invocation() ||
  _Value.boolean ||
  _Value.floating ||
  _Value.stringList ||
  _Value.string ||
  _Value.nullValue ||
  _Value.callback ||
  _Value.record ||
  _Value.recordCallback ||
  _Value.symbol => true,
  _ => false,
};

extension on _Builder {
  ValueId _callExpression(Expression node) {
    switch (node) {
      case FunctionExpressionInvocation(
            :final function,
            argumentList: ArgumentList(arguments: [final Expression argument]),
          )
          when executable &&
              (_kind(function) == _Value.allocate ||
                  _kind(function) == _Value.free):
        final expected = _kind(function) == _Value.allocate
            ? _Value.integer
            : _Value.nativeAddress;
        if (_kind(argument) != expected) throw const _OutsideSlice();
        return _define(Invoke(_expression(function), [_expression(argument)]));
      case SimpleIdentifier(element: final TopLevelFunctionElement target)
          when _signature(target, executable) &&
              (_valueType(node.staticType) == .recordCallback ||
                  executable && _valueType(node.staticType) == .callback):
        return _define(
          FunctionReference(
            request(target, [_valueType(target.formalParameters.single.type)!]),
          ),
        );
      case FunctionExpressionInvocation(
            :final function,
            staticInvokeType: FunctionType(formalParameters: [final parameter]),
            argumentList: ArgumentList(arguments: [final Expression argument]),
          )
          when _kind(function) == _Value.recordCallback ||
              executable && _kind(function) == _Value.callback:
        return _define(
          Invoke(_expression(function), [
            _callbackArgument(argument, parameter.type),
          ]),
        );

      case ThrowExpression(:final expression):
        return _sourceThrow(expression);
      case MethodInvocation() when _isApply(node):
        return _apply(node);
      case FunctionExpressionInvocation(:final function, :final argumentList)
          when node.typeArguments == null && _kind(function) is _Functions:
        return _invokeFunction(function, argumentList);
      case MethodInvocation(target: final target?, :final argumentList)
          when !node.isNullAware &&
              !node.isCascaded &&
              node.typeArguments == null &&
              node.methodName.name == 'call' &&
              _kind(target) is _Functions:
        return _invokeFunction(target, argumentList);
      case BinaryExpression(:final leftOperand, :final rightOperand)
          when node.operator.lexeme == '==' &&
              _kind(leftOperand) is _Functions &&
              _kind(rightOperand) is _Functions:
        return _functionEquals(
          _kind(leftOperand) as _Functions,
          _expression(leftOperand),
          _kind(rightOperand) as _Functions,
          _expression(rightOperand),
        );
      case AssignmentExpression(:final rightHandSide)
          when _kinds.containsKey(node.writeElement):
        return _localUpdate(node, node.operator.lexeme, rightHandSide);
      case PrefixExpression(:final operator) ||
              PostfixExpression(:final operator)
          when node is CompoundAssignmentExpression &&
              _kinds.containsKey(node.writeElement):
        return _localUpdate(node, operator.lexeme);
    }
    if (_valueType(node.staticType) == _Value.function ||
        _inspects &&
            node is FunctionExpression &&
            _valueType(node.staticType) == null) {
      final kind = _functionKind(node);
      if (kind != null) return _functionValue(node, kind);
    }
    return _objectExpression(node);
  }

  ValueId _callbackArgument(Expression argument, DartType parameter) {
    final value = _expression(argument), kind = _kind(argument);
    if (kind == null || !_assignable(parameter, kind)) {
      throw const _OutsideSlice();
    }
    if (kind is! _Shapes) return value;
    // The callback borrows record fields in order, starting at slot zero.
    final width = _recordWidth(parameter);
    if (width == 0) throw const _OutsideSlice();
    return _define(
      ConstructRecord([
        for (var i = 0; i < width; i++) _define(ReadCell(value, i + 1)),
      ]),
    );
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
      if (p.isNamed &&
          p.name!.startsWith('_') &&
          target.library != element.library) {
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
  List<_Argument> _orderedArguments(
    ExecutableElement target,
    List<_Argument> args, {
    bool dynamicCall = false,
  }) {
    final slots = _argumentSlots(target, args.map((a) => a.name));
    if (slots == null) {
      if (dynamicCall) _absentMember();
      throw const _OutsideSlice();
    }
    return [
      for (final (i, p) in target.formalParameters.indexed)
        slots[i] == null ? _default(p) : args[slots[i]!],
    ];
  }

  List<_Argument> _bindArguments(
    ExecutableElement target,
    List<_Argument> args, {
    bool dynamicCall = false,
  }) {
    final bound = _orderedArguments(target, args, dynamicCall: dynamicCall);
    for (final (i, p) in target.formalParameters.indexed) {
      bound[i] = _parameter(p.type, bound[i], dynamicCall: dynamicCall);
    }
    return bound;
  }

  _Argument _parameter(
    DartType type,
    _Argument arg, {
    bool dynamicCall = false,
  }) {
    final formal = _valueType(type);
    if (formal == null || arg.kind is _Shapes && !_specialized(formal)) {
      throw const _OutsideSlice();
    }
    if (dynamicCall && _int(type) && _certainlyNotInt(arg.kind)) {
      _callError(.typeError, 'TypeError');
    }
    final checked = _checked(type, arg);
    if (_specialized(formal)) return checked;
    return (
      name: arg.name,
      kind: formal,
      value: _convert(checked.value, checked.kind, formal),
    );
  }

  /// A [function object](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L22484-L22488)
  /// and its `call` method share a signature. The actual declaration
  /// determines the result word, even when viewed through a wider type.
  _Kind? _functionResult(ExecutableElement e) {
    if (e is ConstructorElement) return objects.of(e.enclosingElement).type;
    if (_inspects && e.returnType is VoidType) return _Value.managed;
    final result = _returned(e);
    return switch (result) {
      _Value.instance => objects.declared(e.returnType),
      _Value.list || _Value.stringList when _inspects => _listOf(e.returnType),
      _ => result,
    };
  }

  _Kind? _invokedKind(_Functions f) {
    _Kind? result;
    for (final t in f.targets) {
      final next = _functionResult(t.element);
      if (next == null) return null;
      result = result == null ? next : _joinValues(result, next);
      if (result == null) return null;
    }
    return result;
  }

  ValueId _callFunction(
    _Functions kind,
    ValueId value,
    List<_Argument> args, {
    bool dynamicCall = false,
  }) {
    final result = _inspects ? _invokedKind(kind) : _Value.integer;
    if (result == null) throw const _OutsideSlice();
    return _selectTarget(kind.targets, value, (t) => t.tag, (t) {
      final target = t.element;
      final bound = _bindArguments(target, args, dynamicCall: dynamicCall);
      if (target is ConstructorElement) {
        final cls = objects.of(target.enclosingElement);
        final receiver = _instantiate(target, cls, bound);
        return _inspects ? _convert(receiver, cls.type, result) : receiver;
      }
      final own = _functionResult(target);
      if (!_signature(target, executable) ||
          own == null ||
          own != _Value.integer && !_inspects) {
        throw const _OutsideSlice();
      }
      final call = _staticCall(
        target,
        [
          if (t.receiver case final receiver?)
            receiver.type
          else if (target is LocalFunctionElement)
            closures.traced(target) ? _Value.heapContext : _Value.context,
          for (final a in bound) a.kind,
        ],
        [
          if (t.receiver != null || target is LocalFunctionElement)
            kind.targets.length == 1
                ? value
                : _define(
                    ReadField(
                      value,
                      0,
                      reference: t.receiver != null || closures.traced(target),
                    ),
                  ),
          for (final a in bound) a.value,
        ],
      );
      return _convert(call, own, result);
    });
  }

  ValueId _invokeFunction(Expression function, ArgumentList list) {
    final kind = _kind(function);
    if (kind is! _Functions) throw const _OutsideSlice();
    final value = _expression(function);
    return _callFunction(
      kind,
      value,
      _arguments(list),
      dynamicCall:
          function.staticType is DynamicType ||
          function.staticType?.isDartCoreFunction == true,
    );
  }

  ValueId _apply(MethodInvocation node) {
    final list = node.argumentList.arguments;
    if (list.length < 2 ||
        list.length > 3 ||
        list.any((a) => a is NamedArgument)) {
      throw const _OutsideSlice();
    }
    final function = list.first.argumentExpression;
    final kind = _kind(function);
    if (kind is! _Functions) throw const _OutsideSlice();
    final value = _expression(function), args = <_Argument>[];
    final positional = list[1].argumentExpression.unParenthesized;
    if (positional is ListLiteral) {
      for (final item in positional.elements) {
        if (item is! Expression) throw const _OutsideSlice();
        args.add(
          _applyArgument(
            null,
            item,
            (positional.staticType as InterfaceType).typeArguments.single,
          ),
        );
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
        entries[key] = _applyArgument(
          key,
          entry.value,
          (named.staticType as InterfaceType).typeArguments.last,
        );
      }
      args.addAll(entries.values);
    } else if (named != null && named is! ast.NullLiteral) {
      throw const _OutsideSlice();
    }
    return _callFunction(kind, value, args, dynamicCall: true);
  }

  _Argument _applyArgument(String? name, Expression e, DartType elementType) {
    final kind = _kind(e);
    if (kind == null ||
        !_assignable(elementType, kind) &&
            (e.staticType is DynamicType ||
                !element.library.typeSystem.isSubtypeOf(
                  e.staticType!,
                  elementType,
                ))) {
      throw const _OutsideSlice();
    }
    return (name: name, kind: kind, value: _expression(e));
  }

  /// [Identity](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L8567-L8598)
  ValueId _identical(ArgumentList list) {
    final a = list.arguments[0].argumentExpression,
        b = list.arguments[1].argumentExpression;
    final left = _kind(a), right = _kind(b);
    // Unboxed records have no stable object identity. Even on matching
    // fields, identity is optional. Preserve both operand evaluations.
    // [Records](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L773-L782)
    bool record(_Kind? kind) =>
        kind == _Value.record ||
        kind is _Shapes && kind.choices.every((c) => c.type is RecordType);
    if (record(left) || record(right)) {
      _expression(a, passing: true);
      _expression(b, passing: true);
      return _define(IntLiteral(0));
    }
    if (left is _Functions &&
        right is _Functions &&
        [...left.targets, ...right.targets].every(
          (t) =>
              t.element is TopLevelFunctionElement ||
              t.element is ConstructorElement,
        )) {
      return _functionEquals(left, _expression(a), right, _expression(b));
    }
    if (left is _Shapes &&
        right is _Shapes &&
        left.choices.every((c) => c.freshList) &&
        right.choices.every((c) => c.freshList)) {
      return _define(WordEquals(_expression(a), _expression(b)));
    }
    if (left is _Instances && right is _Instances ||
        left == right &&
            const {
              _Value.integer,
              _Value.floating,
              _Value.boolean,
              _Value.symbol,
            }.contains(left)) {
      return _define(WordEquals(_expression(a), _expression(b)));
    }
    if (_inspects && _representable(left) && _representable(right)) {
      final x = _general(a);
      return _generalCall(_identicalGeneral, [x, _general(b)]);
    }
    throw const _OutsideSlice();
  }

  ValueId _asDouble(Expression arg) {
    final value = _expression(arg);
    return switch (_kind(arg)) {
      _Value.floating => value,
      _Value.integer => _define(IntToDouble(value)),
      _ => throw const _OutsideSlice(),
    };
  }

  _Value _powerKind(ArgumentList list) {
    final [x, y] = list.arguments;
    final baseKind = _kind(x.argumentExpression);
    final exponentKind = _kind(y.argumentExpression);
    if (baseKind == _Value.floating || exponentKind == _Value.floating) {
      return .floating;
    }
    if (y.argumentExpression case IntegerLiteral(value: final exponent?)
        when exponent >= 0 &&
            baseKind == _Value.integer &&
            exponentKind == _Value.integer) {
      return .integer;
    }
    return .managed;
  }

  /// The public result is num. An integral base and exponent still
  /// require a double when the exponent turns out to be negative.
  ValueId _power(ArgumentList list) {
    final base = list.arguments.first.argumentExpression;
    final exponent = list.arguments.last.argumentExpression;
    final kind = _powerKind(list);
    if (kind == .floating) {
      return _define(
        NumericCall(.power, [_asDouble(base), _asDouble(exponent)]),
      );
    }
    if (kind == .managed &&
        (_kind(base) != _Value.integer || _kind(exponent) != _Value.integer)) {
      throw const _OutsideSlice();
    }
    final x = _expression(base), y = _expression(exponent);
    ValueId integer() => _define(NumericCall(.integerPower, [x, y]));
    if (kind == .integer) return integer();
    if (!_inspects) throw const _OutsideSlice();
    return _choose(
      _define(IntLess(y, _define(IntLiteral(0)))),
      () => _toGeneral(
        _define(
          NumericCall(.power, [
            _define(IntToDouble(x)),
            _define(IntToDouble(y)),
          ]),
        ),
        _Value.floating,
      ),
      () => _toGeneral(integer(), _Value.integer),
    );
  }

  ValueId _call(ExecutableElement target, ArgumentList list) {
    if (_inspects && executable && target.isExternal) {
      if (sources.foreign?.binding(target, list) case final binding?) {
        return _boundCall(target, list, binding);
      }
    }
    if (executable && target.name == 'print' && target.library.isDartCore) {
      return _printArgument(target, list.arguments.single.argumentExpression);
    }
    if (target.name == 'identical' && target.library.isDartCore) {
      return _identical(list);
    }
    if (target.library.uri.toString() == 'dart:math') {
      if (target.name == 'sqrt') {
        return _define(
          DoubleSqrt(_asDouble(list.arguments.single.argumentExpression)),
        );
      }
      if (target.name == 'pow') return _power(list);
      final function = switch (target.name) {
        'sin' => NumericFunction.sine,
        'cos' => NumericFunction.cosine,
        'tan' => NumericFunction.tangent,
        'exp' => NumericFunction.exponential,
        'log' => NumericFunction.logarithm,
        'asin' => NumericFunction.arcSine,
        'acos' => NumericFunction.arcCosine,
        'atan' => NumericFunction.arcTangent,
        'atan2' => NumericFunction.arcTangent2,
        _ => null,
      };
      if (function != null) {
        return _define(
          NumericCall(function, [
            for (final arg in list.arguments) _asDouble(arg.argumentExpression),
          ]),
        );
      }
    }
    if ((_managed ? _referenceEntry(target, null) : null) case final kinds?) {
      return _managedCall(target, list, kinds);
    }
    if (!_signature(target, executable)) throw const _OutsideSlice();
    final args = _bindArguments(target, _arguments(list));
    return _staticCall(
      target,
      [for (final a in args) a.kind],
      [for (final a in args) a.value],
    );
  }
}

extension on _Builder {
  /// The constant a missing optional parameter takes.
  _Argument _default(FormalParameterElement p) {
    final value = p.computeConstantValue();
    if (value?.isNull ?? !p.hasDefaultValue) {
      return (
        name: null,
        kind: _Value.nullValue,
        value: _define(NullLiteral()),
      );
    }
    final kind = _valueType(p.type);
    if (value == null || kind == null) throw const _OutsideSlice();
    if (value.type case final type? when _inspects) {
      final actual = _precise(type);
      return (name: null, kind: actual, value: _constant(value, actual));
    }
    final word = switch (kind) {
      _Value.integer => value.toIntValue(),
      _Value.boolean => switch (value.toBoolValue()) {
        true => 1,
        false => 0,
        null => null,
      },
      _ => null,
    };
    if (word == null) throw const _OutsideSlice();
    return (name: null, kind: kind, value: _define(IntLiteral(word)));
  }
}
