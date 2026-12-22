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
        return _tryBody(statement);
      case Block(:final statements):
        final start = _retained?.length ?? 0;
        final exits = statements.any(_statement);
        if (!exits) _lastUses(start);
        _retained?.length = start;
        return exits;
      case FunctionDeclarationStatement() when executable:
        // A local function uses this activation's context at each reference.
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
      case ForStatement(:final ForParts forLoopParts):
        return _for(statement, forLoopParts);
      case WhileStatement(:final condition, :final body):
        return _loop(statement, body, condition);
      case DoStatement(:final condition, :final body):
        return _loop(statement, body, condition, testsFirst: false);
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
        return _if(statement);
      case SwitchStatement():
        return _switch(statement);
      case PatternVariableDeclarationStatement(:final declaration):
        _destructure(declaration.pattern, declaration.expression);
        return false;
      case AssertStatement():
        _assert(statement);
        return false;
      default:
        throw const _OutsideSlice();
    }
  }
}
