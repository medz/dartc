part of '../dartc_frontend.dart';

extension on _Builder {
  ValueId _interpolation(List<InterpolationElement> parts) {
    final expressions = <Expression>[];
    final literals = <String>[];
    for (final part in parts) {
      if (part is InterpolationExpression) expressions.add(part.expression);
      if (part is InterpolationString) literals.add(part.value);
    }
    if (expressions.length != 1 || literals.any((s) => s.isNotEmpty)) {
      if (!expressions.every((e) => _kind(e) == _Value.integer)) {
        throw const _OutsideSlice();
      }
      return _define(
        IntegerText(literals, expressions.map((e) => _expression(e))),
      );
    }
    return _asText(expressions.single);
  }

  ValueId _asText(Expression e) {
    final value = _expression(e);
    return switch (_kind(e)) {
      _Value.string => value,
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
}
