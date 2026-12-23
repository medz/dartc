part of '../dartc_frontend.dart';

/// Which parameters are worth a body for each function that they can be.
extension on LibraryMir {
  /// Whether the function of [p] calls the argument, or passes it on to where
  /// it can be called. One that is only kept is called through its type later,
  /// so knowing it here would only make copies of the body.
  bool _isCalled(FormalParameterElement p) {
    final base = p.baseElement;
    if (_called[base] case final known?) return known;
    final owner = base.enclosingElement;
    // A function that only its type names is not known here either.
    if (owner is! ExecutableElement) return false;
    if (!_isRead(owner.library)) return true;
    // A cycle that only passes it around does not call it.
    _called[base] = false;
    return _called[base] = _mayCall(owner, base);
  }

  bool _mayCall(ExecutableElement owner, FormalParameterElement p) {
    final calls = _ParameterCalls(p, this);
    if (owner is ConstructorElement) {
      if (p is SuperFormalParameterElement) {
        final next = p.superConstructorParameter;
        if (next != null && _isCalled(next)) return true;
      }
      if (owner.redirectedConstructor case final next?) {
        final i = owner.formalParameters.indexOf(p);
        return p.isNamed || _isCalled(next.formalParameters[i]);
      }
      final source = _declarations.constructors[owner];
      for (final init in source?.initializers ?? const []) {
        init.accept(calls);
      }
      source?.body?.accept(calls);
      return calls.found;
    }
    final body = _bodyOf(owner);
    if (body == null) return true;
    body.accept(calls);
    return calls.found;
  }
}

/// Looks for calls of [_parameter], also in functions that capture it.
final class _ParameterCalls(
  final FormalParameterElement _parameter,
  final LibraryMir _sources,
) extends RecursiveAstVisitor<void> {
  bool found = false;

  bool _isIt(Expression? e) => switch (e?.unParenthesized) {
    SimpleIdentifier(:final element) => element == _parameter,
    PostfixExpression(:final operand) => _isIt(operand),
    AsExpression(:final expression) => _isIt(expression),
    _ => false,
  };

  @override
  void visitFunctionExpressionInvocation(FunctionExpressionInvocation node) {
    found |= _isIt(node.function);
    super.visitFunctionExpressionInvocation(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    found |= _isIt(node.realTarget) || _isIt(node.methodName);
    super.visitMethodInvocation(node);
  }

  @override
  void visitArgumentList(ArgumentList node) {
    for (final a in node.arguments) {
      final value = a.argumentExpression;
      if (!found && _isIt(value)) {
        final taken = value.correspondingParameter;
        found = taken != null && _sources._isCalled(taken);
      }
    }
    super.visitArgumentList(node);
  }
}
