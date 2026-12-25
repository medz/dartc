part of '../dartc_frontend.dart';

/// Conditions that hold for every run of the program on its [machine], such as
/// `Platform.isWindows`. What runs only if one is false is not part of the
/// program, nor is anything that only this reaches.
extension on LibraryMir {
  /// What a getter without a receiver gives, if its body tells, or that of
  /// another one that it asks, up to [depth] of them.
  bool? _flagOf(GetterElement get, [int depth = 4]) {
    if (_isPrimitive(get)) return _machineFlag(get.name!);
    if (depth == 0 ||
        get.isOriginVariable ||
        get.isExternal ||
        !get.returnType.isDartCoreBool) {
      return null;
    }
    return switch (_bodyOf(get)) {
      ExpressionFunctionBody(:final expression, keyword: null) => _known(
        expression,
        depth - 1,
      ),
      _ => null,
    };
  }

  bool? _machineFlag(String name) => switch (name) {
    'isDarwin' => machine.isDarwin,
    'isMobile' => machine.isMobile,
    'isWindows' => machine.isWindows,
    'isArm64' => machine.isArm64,
    _ => null,
  };

  bool? _known(Expression node, int depth) => switch (node) {
    BooleanLiteral(:final value) => value,
    ParenthesizedExpression(:final expression) => _known(expression, depth),
    PrefixExpression(:final operator, :final operand)
        when operator.lexeme == '!' =>
      switch (_known(operand, depth)) {
        final value? => !value,
        null => null,
      },
    BinaryExpression(:final operator, :final leftOperand, :final rightOperand)
        when operator.lexeme == '&&' || operator.lexeme == '||' =>
      switch ((_known(leftOperand, depth), operator.lexeme == '||')) {
        (null, _) => null,
        (final left?, final or) =>
          left == or ? left : _known(rightOperand, depth),
      },
    Identifier(element: final GetterElement get)
        when get.isStatic || get.enclosingElement is LibraryElement =>
      _flagOf(get, depth),
    _ => null,
  };
}
