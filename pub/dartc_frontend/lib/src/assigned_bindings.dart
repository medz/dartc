part of '../dartc_frontend.dart';

/// A completed assignment binds a variable for the rest of this isolate's
/// life. It does not establish which value a later read will see.
final class AssignedBindings._(
  final FunctionBody? Function(TopLevelFunctionElement) _body,
  final Map<Declaration, BindingInitializer> _initializers,
) {
  final _proofs = <Declaration, _AssignmentProof>{};

  bool isLazy(Declaration getter) =>
      _initializers[getter]?.startsAtZero == false;

  /// Starts at the read, not at the closure's creation or a late local's declaration.
  bool before(AstNode read, Declaration getter) =>
      isLazy(getter) &&
      (_proofs[getter] ??= _AssignmentProof(getter, _body)).before(read);
}

/// Ways to leave a statement without having assigned the variable.
/// An exception is neither a normal continuation nor a function return.
typedef _Unbound = ({bool next, bool returns});

final class _AssignmentProof(
  final Declaration _getter,
  final FunctionBody? Function(TopLevelFunctionElement) _body,
) {
  final _checked = <TopLevelFunctionElement>{},
      _writers = <TopLevelFunctionElement>{};

  bool before(AstNode read) {
    for (AstNode child = read; child.parent != null; child = child.parent!) {
      final parent = child.parent!;
      if (parent is FunctionBody ||
          parent is VariableDeclarationList && parent.isLate) {
        break;
      }
      if (parent is Block) {
        for (final s in parent.statements) {
          if (s.end > read.offset) break;
          if (!_unbound(s, _writesOnReturn).next) return true;
        }
      } else if (parent is VariableDeclarationList) {
        for (final variable in parent.variables) {
          if (variable == child) break;
          if (_binds(variable.initializer, _writesOnReturn)) return true;
        }
      } else if (parent is ArgumentList) {
        for (final a in parent.arguments) {
          if (a.end > read.offset) break;
          if (_binds(a, _writesOnReturn)) return true;
        }
      } else {
        final prior = switch (parent) {
          BinaryExpression(:final leftOperand, :final rightOperand)
              when child == rightOperand =>
            leftOperand,
          ConditionalExpression(:final condition)
              when condition.end <= read.offset =>
            condition,
          IfStatement(:final expression) when expression.end <= read.offset =>
            expression,
          _ => null,
        };
        if (_binds(prior, _writesOnReturn)) return true;
      }
    }
    return false;
  }

  /// Discover only direct callees needed by this proof. Each newly established
  /// writer wakes its callers once; a call cycle cannot justify itself.
  bool _writesOnReturn(TopLevelFunctionElement target) {
    if (_checked.contains(target)) return _writers.contains(target);
    final users = <TopLevelFunctionElement, Set<TopLevelFunctionElement>>{};
    final seen = {target}, pending = [target];
    while (pending.isNotEmpty) {
      final f = pending.removeLast(), body = _body(f);
      if (_writers.contains(f) ||
          body == null ||
          body.isAsynchronous ||
          body.isGenerator) {
        continue;
      }
      bool writes(TopLevelFunctionElement call) {
        if (_writers.contains(call)) return true;
        if (!_checked.contains(call)) {
          (users[call] ??= {}).add(f);
          if (seen.add(call)) pending.add(call);
        }
        return false;
      }

      final bound = switch (body) {
        ExpressionFunctionBody(:final expression) => _binds(expression, writes),
        BlockFunctionBody(:final block) =>
          _unbound(block, writes) == (next: false, returns: false),
        _ => false,
      };
      if (bound && _writers.add(f)) pending.addAll(users[f] ?? const {});
    }
    _checked.addAll(seen);
    return _writers.contains(target);
  }

  _Unbound _unbound(
    Statement? s,
    bool Function(TopLevelFunctionElement) writes,
  ) {
    const fall = (next: true, returns: false),
        bound = (next: false, returns: false);
    switch (s) {
      case Block(:final statements):
        var exits = fall;
        for (final child in statements) {
          if (!exits.next) break;
          final after = _unbound(child, writes);
          exits = (next: after.next, returns: exits.returns || after.returns);
        }
        return exits;
      case ReturnStatement(:final expression):
        return (next: false, returns: !_binds(expression, writes));
      case IfStatement(
        :final expression,
        :final thenStatement,
        :final elseStatement,
      ):
        if (_binds(expression, writes)) return bound;
        final a = _unbound(thenStatement, writes),
            b = _unbound(elseStatement, writes);
        return (next: a.next || b.next, returns: a.returns || b.returns);
      case ExpressionStatement(:final expression):
        return _binds(expression, writes) ? bound : fall;
      case VariableDeclarationStatement(:final variables):
        return !variables.isLate &&
                variables.variables.any((v) => _binds(v.initializer, writes))
            ? bound
            : fall;
      case null:
        return fall;
      default:
        // Unknown control flow may return before any following assignment.
        return (next: true, returns: true);
    }
  }

  bool _binds(AstNode? e, bool Function(TopLevelFunctionElement) writes) =>
      switch (e) {
        AssignmentExpression(writeElement: final SetterElement setter) ||
        PrefixExpression(writeElement: final SetterElement setter) ||
        PostfixExpression(writeElement: final SetterElement setter) =>
          _binding(setter) && declarationOf(setter.variable.getter!) == _getter,
        MethodInvocation(
          methodName: SimpleIdentifier(
            element: final TopLevelFunctionElement f,
          ),
          :final argumentList,
        ) =>
          argumentList.arguments.any((a) => _binds(a, writes)) || writes(f),
        ParenthesizedExpression(:final expression) ||
        NamedArgument(
          argumentExpression: final expression,
        ) => _binds(expression, writes),
        BinaryExpression(
          :final leftOperand,
          :final operator,
          :final rightOperand,
        ) =>
          _binds(leftOperand, writes) ||
              !const {'&&', '||', '??'}.contains(operator.lexeme) &&
                  _binds(rightOperand, writes),
        ConditionalExpression(
          :final condition,
          :final thenExpression,
          :final elseExpression,
        ) =>
          _binds(condition, writes) ||
              _binds(thenExpression, writes) && _binds(elseExpression, writes),
        _ => false,
      };
}
