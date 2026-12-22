part of '../dartc_frontend.dart';

typedef _ArgumentAccess = (Expression, String, Expression?);

extension on _Builder {
  _ArgumentAccess? _argumentAccess(Expression node) {
    if (!executable) return null;
    switch (node) {
      case PrefixedIdentifier(
            prefix: final Expression list,
            identifier: final member,
          ) ||
          PropertyAccess(
            target: final list?,
            propertyName: final member,
            isNullAware: false,
          ):
        if (member.name != 'single' &&
            member.name != 'first' &&
            member.name != 'last') {
          return null;
        }
        if (member.element case final GetterElement getter
            when getter.library.isDartCore &&
                _kind(list) == _Value.stringList) {
          return (list, member.name, null);
        }
      case IndexExpression(
            target: final list?,
            :final index,
            isNullAware: false,
          )
          when node.element?.library.isDartCore == true &&
              _int(index.staticType) &&
              _kind(list) == _Value.stringList:
        return (list, '[]', index);
    }
    return null;
  }

  void _nonnegative(ValueId value) {
    final zero = _define(IntLiteral(0));
    final negative = _define(IntLess(value, zero));
    _require(_define(WordEquals(negative, zero)), .range, 'RangeError');
  }

  void _require(
    ValueId condition,
    _ExceptionKind kind,
    String name, {
    bool cold = false,
  }) {
    final pass = _block(), fail = _block();
    fail.cold = cold;
    _current.end = Branch(condition, Edge(pass.id), Edge(fail.id));
    _current = fail;
    _failedCheck(kind, name);
    _current = pass;
  }

  Never _callError(_ExceptionKind kind, String name) {
    if (!executable) _raise(kind, _define(IntLiteral(0)));
    _failedCheck(kind, name);
    throw const _Abrupt();
  }

  void _failedCheck(_ExceptionKind kind, String name) {
    if (_catchBits & kind.bit != 0) {
      _exceptionExit(kind, _define(IntLiteral(0)));
    } else {
      final message = _define(StringLiteral('Unhandled exception: $name\n'));
      _exit(_define(StaticCall(commandError, [message])));
    }
  }

  ValueId _readArgument(_ArgumentAccess access) {
    final (source, name, key) = access;
    final list = _expression(source);
    final count = _define(ListLength(list)), zero = _define(IntLiteral(0));
    final one = _define(IntLiteral(1));
    ValueId index;
    if (key != null) {
      index = _expression(key);
      final negative = _define(IntLess(index, zero));
      _require(_define(WordEquals(negative, zero)), .range, 'RangeError');
      _require(_define(IntLess(index, count)), .range, 'RangeError');
    } else {
      final valid = name == 'single' ? _define(WordEquals(count, one)) : count;
      _require(valid, .state, 'StateError');
      index = name == 'last' ? _define(IntSubtract(count, one)) : zero;
    }
    return _define(ArgumentAt(list, index));
  }

  Expression? _parsedArgument(Expression node) => switch (node) {
    MethodInvocation(
      methodName: SimpleIdentifier(element: final MethodElement method),
      typeArguments: null,
      argumentList: ArgumentList(arguments: [final Expression source]),
    )
        when executable &&
            method.isStatic &&
            method.name == 'parse' &&
            method.library.isDartCore &&
            method.enclosingElement?.name == 'int' &&
            _kind(source) == _Value.argument &&
            !node.isCascaded &&
            node.target is SimpleIdentifier =>
      source,
    _ => null,
  };

  ValueId _parseArgument(Expression source) {
    final text = _expression(source), number = _define(NewCells(1));
    final valid = _define(StaticCall(parseArgument, [text, number]));
    _require(valid, .format, 'FormatException');
    return _define(ReadCell(number, 0));
  }
}
