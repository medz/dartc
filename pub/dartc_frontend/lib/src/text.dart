part of '../dartc_frontend.dart';

extension on _Builder {
  ValueId _printArgument(ExecutableElement target, Expression expression) {
    final kind = _kind(expression);
    if (_inspects && !_borrowsText(expression, kind)) {
      return _withUtf8(
        _textOf(expression),
        (view) => _define(StaticCall(consoleLine, [view])),
      );
    }
    if (kind == _Value.managed || kind is _Instances) {
      return _define(
        StaticCall(sources._libraryCall(target, expression), [
          _expression(expression, passing: true),
        ], signature: const CallSignature(references: {0})),
      );
    }
    sources._print ??= sources._libraryCall(target, expression);
    return _define(StaticCall(consoleLine, [_asText(expression)]));
  }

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
    switch (e.unParenthesized) {
      case SimpleStringLiteral(:final value):
        return _define(StringLiteral(value));
      case StringInterpolation(:final elements):
        return _interpolation(elements);
    }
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

extension LibraryEffects on LibraryMir {
  /// An open program can install Zone.print. Pass an integer to dart:core
  /// and leave conversion and delivery to the zone of the actual caller.
  /// The closed console's borrowed string is never a Dart Object.
  MirFunction openEffects(MirFunction body) {
    if (_print == null || !body.callees.contains(consoleLine)) return body;
    var index = body.valueLimit;
    BasicBlock<MirOp> open(BasicBlock<MirOp> block) {
      final definitions = <(ValueId, MirOp)>[];
      for (final (id, op) in block.definitions) {
        if ((op, definitions.lastOrNull)
            case (
              StaticCall(target: consoleLine, arguments: [final arg]),
              (final text, IntToString(:final value)),
            )
            when text == arg) {
          definitions.removeLast();
          definitions.add((text, NewInstance(integerTag, 1, storage: .heap)));
          definitions.add((ValueId(index++), WriteField(text, 0, value)));
          definitions.add((
            id,
            StaticCall(_print!, [
              text,
            ], signature: const CallSignature(references: {0})),
          ));
        } else {
          definitions.add((id, op));
        }
      }
      return BasicBlock(
        block.id,
        block.parameters,
        definitions,
        block.end,
        cold: block.cold,
      );
    }

    return body.withBlocks(body.blocks.map(open));
  }
}

extension on _Builder {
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
