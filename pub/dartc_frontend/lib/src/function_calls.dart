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
          when _cells.containsKey(node.writeElement):
        return _cellUpdate(node, node.operator.lexeme, rightHandSide);
      case PrefixExpression(:final operator) ||
              PostfixExpression(:final operator)
          when node is CompoundAssignmentExpression &&
              _cells.containsKey(node.writeElement):
        return _cellUpdate(node, operator.lexeme);
    }
    if (_valueType(node.staticType) == _Value.function) {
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

  /// Bind only after evaluating every argument in source order. Defaults and
  /// requiredness belong to the selected function, including its override.
  List<_Argument> _bindArguments(
    ExecutableElement target,
    List<_Argument> args, {
    bool dynamicCall = false,
  }) {
    Never mismatch(_ExceptionKind error) {
      if (dynamicCall) _raise(error, _define(IntLiteral(0)));
      throw const _OutsideSlice();
    }

    final params = target.formalParameters;
    final pos = [
      for (final a in args)
        if (a.name == null) a,
    ];
    final named = {
      for (final a in args)
        if (a.name != null) a.name!: a,
    };
    if (pos.length > params.where((p) => p.isPositional).length ||
        named.keys.any((n) => !params.any((p) => p.isNamed && p.name == n))) {
      mismatch(_ExceptionKind.missingMethod);
    }
    var i = 0;
    final bound = <_Argument>[];
    for (final p in params) {
      if (p.isNamed &&
          p.name!.startsWith('_') &&
          target.library != element.library) {
        throw const _OutsideSlice();
      }
      final arg = p.isNamed ? named[p.name] : pos.elementAtOrNull(i++);
      if (arg != null) {
        bound.add(arg);
      } else {
        if (p.isRequired) mismatch(_ExceptionKind.missingMethod);
        final value = p.computeConstantValue();
        final kind = _valueType(p.type);
        final word = switch (kind) {
          _Value.integer => value?.toIntValue(),
          _Value.boolean => switch (value?.toBoolValue()) {
            true => 1,
            false => 0,
            null => null,
          },
          _ => null,
        };
        if (word == null || kind == null) throw const _OutsideSlice();
        bound.add((name: null, kind: kind, value: _define(IntLiteral(word))));
      }
    }
    for (final (index, p) in params.indexed) {
      // A managed argument already passed its source type check before
      // its static type was erased to a reference word.
      if (bound[index].kind == _Value.managed &&
          _representation(p.type) == .managed) {
        continue;
      }
      if (bound[index].kind is _Shapes && !_specialized(_valueType(p.type))) {
        throw const _OutsideSlice();
      }
      if (!_assignable(p.type, bound[index].kind)) {
        if (!_int(p.type) || !_certainlyNotInt(bound[index].kind)) {
          throw const _OutsideSlice();
        }
        mismatch(_ExceptionKind.typeError);
      }
    }
    return bound;
  }

  _Kind? _invokedKind(_Functions f) {
    _Kind? result;
    for (final t in f.targets) {
      final e = t.element;
      final next = e is ConstructorElement
          ? objects.of(e.enclosingElement).type
          : _resultKind(e);
      if (next == null) return null;
      result = result == null ? next : _joinKinds(result, next);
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
    return _selectTarget(kind.targets, value, (t) => t.tag, (t) {
      final target = t.element;
      final bound = _bindArguments(target, args, dynamicCall: dynamicCall);
      if (target is ConstructorElement) {
        final cls = objects.of(target.enclosingElement);
        final receiver = _newObject(cls);
        _staticCall(
          target,
          [cls.type, for (final a in bound) a.kind],
          [receiver, for (final a in bound) a.value],
        );
        return receiver;
      }
      if (!_signature(target, executable) || !_int(target.returnType)) {
        throw const _OutsideSlice();
      }
      return _staticCall(
        target,
        [
          if (t.receiver case final receiver?)
            receiver.type
          else if (target is LocalFunctionElement)
            _Value.context,
          for (final a in bound) a.kind,
        ],
        [
          if (t.receiver != null || target is LocalFunctionElement)
            kind.targets.length == 1
                ? value
                : _define(ReadField(value, 0, reference: t.receiver != null)),
          for (final a in bound) a.value,
        ],
      );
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

  ValueId _call(TopLevelFunctionElement target, ArgumentList list) {
    if (executable && target.name == 'print' && target.library.isDartCore) {
      return _printArgument(target, list.arguments.single.argumentExpression);
    }
    if (target.name == 'identical' && target.library.isDartCore) {
      final a = list.arguments[0].argumentExpression,
          b = list.arguments[1].argumentExpression;
      final left = _kind(a), right = _kind(b);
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
                _Value.boolean,
                _Value.symbol,
              }.contains(left)) {
        return _define(WordEquals(_expression(a), _expression(b)));
      }
      throw const _OutsideSlice();
    }
    if (target.name == 'sqrt' && target.library.uri.toString() == 'dart:math') {
      final arg = list.arguments.single as Expression;
      final value = _expression(arg);
      return _define(
        DoubleSqrt(switch (_kind(arg)) {
          _Value.floating => value,
          _Value.integer => _define(IntToDouble(value)),
          _ => throw const _OutsideSlice(),
        }),
      );
    }
    if ((_managed ? _referenceEntry(target, null) : null) case final kinds?) {
      return _managedCall(target, list, kinds);
    }
    if (!_signature(target, executable)) throw const _OutsideSlice();
    if (target.formalParameters.any((p) => !p.isRequiredPositional)) {
      final args = _bindArguments(target, _arguments(list));
      return _staticCall(
        target,
        [for (final a in args) a.kind],
        [for (final a in args) a.value],
      );
    }
    if (list.arguments.length != target.formalParameters.length) {
      throw const _OutsideSlice();
    }
    final arguments = <ValueId>[], types = <_Kind>[];
    for (final (i, argument) in list.arguments.indexed) {
      if (argument is! Expression) throw const _OutsideSlice();
      types.add(_argumentKind(target.formalParameters[i], argument));
      final kind = types.last;
      arguments.add(_represented(argument, _expression(argument), kind));
    }
    return _staticCall(target, types, arguments);
  }
}
