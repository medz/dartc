part of '../dartc_translation.dart';

extension on _Builder {
  /// Whether every path through [statement] returned.
  bool _statement(Node statement) => _building(statement, () {
    try {
      return _statementBody(statement);
    } on _Abrupt {
      return true;
    }
  });

  bool _statementBody(Node node) {
    final tree = source.tree;
    final left = source.left(node), right = source.right(node);
    final kind = source.kind(node);
    switch (kind) {
      case .tryStatement:
        return _try(node);
      case .block:
        final start = _bindings;
        final exits = source.all(tree.leftPlace(node)).any(_statement);
        if (!exits) _lastUses(start);
        _retained?.length = start;
        return exits;
      case .function:
        final function = source.functions[node]!;
        _locals[function] = _closure(function);
        return false;
      case .variables:
        _declare(node);
        return false;
      case .returning when !left.isNone:
        _return(left);
        return true;
      case .returning when _void:
        _finishVoid();
        return true;
      case .returning:
        _exit(_as(_null, _result));
        return true;
      case .forLoop || .forIn || .awaitForIn:
        return _for(node, () => _statement(right));
      case .whileLoop:
        return _loop(node, () => _statement(right), () => _untilFalse(left));
      case .doLoop:
        return _loop(
          node,
          () => _statement(left),
          () => _untilFalse(right),
          testsFirst: false,
        );
      case .yielding || .yieldingAll:
        return _generator == null ? _yield(node) : _add(node);
      case .labeled:
        return _labeled(node);
      case .breaking || .continuing:
        return _leave(node, breaking: kind == .breaking);
      case .expressionStatement:
        _expression(left);
        return false;
      case .rethrowing:
        _rethrow();
      case .branch:
        final parts = tree.rightPlace(node), other = tree.nodeAt(parts, 1);
        return _branch(
          node,
          left,
          () => _statement(tree.nodeAt(parts, 0)),
          () => !other.isNone && _statement(other),
        );
      case .switchStatement:
        return _switch(node);
      case .declareFinal || .declareVar:
        _destructure(left, right);
        return false;
      case .asserting:
        _assert(node);
        return false;
      case .empty:
        return false;
      default:
        throw const _OutsideSlice();
    }
  }
}
