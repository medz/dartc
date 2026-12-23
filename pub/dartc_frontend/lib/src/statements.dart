part of '../dartc_frontend.dart';

extension on _Builder {
  /// Whether every path through [statement] returned.
  bool _statement(Statement statement) => _building(statement, () {
    try {
      return _statementBody(statement);
    } on _Abrupt {
      return true;
    }
  });

  bool _statementBody(Statement statement) {
    switch (statement) {
      case TryStatement():
        return _try(statement);
      case Block(:final statements):
        final start = _bindings;
        final exits = statements.any(_statement);
        if (!exits) _lastUses(start);
        _retained?.length = start;
        return exits;
      case FunctionDeclarationStatement(:final functionDeclaration):
        final function = functionDeclaration.declaredFragment!.element;
        _locals[function] = _closure(function as LocalFunctionElement);
        return false;
      case VariableDeclarationStatement(:final variables):
        _declare(variables);
        return false;
      case ReturnStatement(expression: final value?):
        _return(value);
        return true;
      case ReturnStatement() when _void:
        _finishVoid();
        return true;
      case ReturnStatement():
        _exit(_as(_null, _result));
        return true;
      case ForStatement(:final forLoopParts, :final body):
        return _for(statement, forLoopParts, () => _statement(body));
      case WhileStatement(:final condition, :final body):
        return _loop(
          statement,
          () => _statement(body),
          () => _untilFalse(condition),
        );
      case DoStatement(:final condition, :final body):
        return _loop(
          statement,
          () => _statement(body),
          () => _untilFalse(condition),
          testsFirst: false,
        );
      case YieldStatement():
        return _generator == null ? _yield(statement) : _add(statement);
      case LabeledStatement():
        return _labeled(statement);
      case BreakStatement(:final target):
        return _leave(target, breaking: true);
      case ContinueStatement(:final target):
        return _leave(target, breaking: false);
      case ExpressionStatement(:final expression):
        _expression(expression);
        return false;
      case IfStatement():
        return _branch(
          statement,
          statement.expression,
          statement.caseClause,
          () => _statement(statement.thenStatement),
          () => switch (statement.elseStatement) {
            final other? => _statement(other),
            null => false,
          },
        );
      case SwitchStatement():
        return _switch(statement);
      case PatternVariableDeclarationStatement(:final declaration):
        _destructure(declaration.pattern, declaration.expression);
        return false;
      case AssertStatement():
        _assert(statement);
        return false;
      case EmptyStatement():
        return false;
      default:
        throw const _OutsideSlice();
    }
  }
}
