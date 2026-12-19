part of '../dartc_frontend.dart';

typedef _TestedReceiver = ({
  Expression source,
  Expression terminal,
  _Kind kind,
  ValueId value,
});

extension on _Builder {
  /// [Null shorting](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.12/nnbd/feature-specification.md#L1446-L1510).
  /// Find the first conditional receiver in evaluation order. Selectors
  /// continue a chain. A parenthesized expression starts a new one.
  Expression? _firstGuard(Expression node) {
    Expression? first;
    while (node != _tested?.source) {
      switch (node) {
        case PropertyAccess(target: final target?, :final isNullAware) ||
            MethodInvocation(target: final target?, :final isNullAware):
          if (isNullAware && target != _tested?.source) first = target;
          node = target;
        case AssignmentExpression(:final leftHandSide):
          node = leftHandSide;
        case PostfixExpression(:final operand):
          node = operand;
        case PrefixExpression(:final operand, :final operator)
            when operator.lexeme == '++' || operator.lexeme == '--':
          node = operand;
        case IndexExpression(target: final target?):
          node = target;
        case FunctionExpressionInvocation(:final function):
          node = function;
        default:
          return first;
      }
    }
    return first;
  }

  /// Bind the receiver once, before evaluating any arguments. Each
  /// continuation consumes a guard, even for a statically non-null value.
  ValueId _shorted(Expression node, Expression source) {
    final kind = _kind(source);
    if (!_representable(kind)) throw const _OutsideSlice();
    final value = _expression(source, passing: true);
    ValueId absent() => _define(NullLiteral());
    if (kind == _Value.nullValue) return absent();
    ValueId present() {
      final outside = _tested;
      final promoted = _nonNullKind(
        kind,
        element.library.typeSystem.promoteToNonNull(source.staticType!),
      )!;
      _tested = (
        source: source,
        terminal: node,
        kind: promoted,
        value: _convert(value, kind, promoted),
      );
      try {
        final result = _expression(node, passing: true);
        return node.staticType is VoidType
            ? absent()
            : _toGeneral(result, _kind(node));
      } finally {
        _tested = outside;
      }
    }

    return kind == _Value.managed || kind is _Instances && kind.nullable
        ? _choose(_define(IsNull(value)), absent, present, _modified(node))
        : present();
  }
}
