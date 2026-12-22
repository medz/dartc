part of '../dartc_frontend.dart';

extension on _Builder {
  ValueId _printArgument(Expression expression) {
    final kind = _kind(expression);
    return _define(
      _borrowsText(expression, kind)
          ? StaticCall(consoleLine, [_asText(expression)])
          : WriteString(_textOf(expression)),
    );
  }

  /// Text between integers, or a single value by itself.
  ValueId _interpolation(List<InterpolationElement> parts) {
    final expressions = <Expression>[];
    final literals = <String>[];
    for (final part in parts) {
      if (part is InterpolationExpression) expressions.add(part.expression);
      if (part is InterpolationString) literals.add(part.value);
    }
    if (expressions.length != 1 || literals.any((s) => s.isNotEmpty)) {
      return _define(
        IntegerText(literals, expressions.map((e) => _expression(e))),
      );
    }
    return _asText(expressions.single);
  }

  ValueId _asText(Expression e) {
    switch (e.unParenthesized) {
      case SimpleStringLiteral(:final value):
        return _define(StringLiteral(value));
      case StringInterpolation(:final elements):
        return _interpolation(elements);
    }
    final value = _expression(e);
    return switch (_kind(e)) {
      _Value.integer => _define(IntToString(value)),
      _Value.nullValue => _define(StringLiteral('null')),
      _Value.boolean => _boolText(value),
      _ => throw const _OutsideSlice(),
    };
  }

  ValueId _boolText(ValueId value) {
    final yes = _block(), no = _block(), join = _block(1);
    _current.end = Branch(value, Edge(yes.id), Edge(no.id));
    _current = yes;
    yes.end = Jump(Edge(join.id, [_define(StringLiteral('true'))]));
    _current = no;
    no.end = Jump(Edge(join.id, [_define(StringLiteral('false'))]));
    _current = join;
    return join.parameters.single;
  }

  /// The console borrows a view of a literal, an int or a bool directly.
  bool _borrowsText(Expression e, _Kind? kind) =>
      switch (e.unParenthesized) {
        SimpleStringLiteral() => true,
        StringInterpolation(:final elements) => elements.every(
          (p) => switch (p) {
            InterpolationString() => true,
            InterpolationExpression(:final expression) =>
              _kind(expression) == _Value.integer,
          },
        ),
        _ => false,
      } ||
      const {_Value.integer, _Value.nullValue, _Value.boolean}.contains(kind);
}
