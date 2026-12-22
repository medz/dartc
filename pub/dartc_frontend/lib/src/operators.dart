part of '../dartc_frontend.dart';

/// Operators on numbers, booleans and null.
extension on _Builder {
  _Typed _double(double n) => .of(_Value.floating, _literal(_doubleBits(n)));

  _Typed _binary(BinaryExpression node) {
    final op = node.operator.lexeme;
    switch (op) {
      case '||' || '&&':
        return _booleanValue(node);
      case '??':
        return _ifNull(node);
    }
    final left = _expression(node.leftOperand);
    final right = _expression(node.rightOperand);
    if (op == '==' || op == '!=') {
      final equal = _equality(left, right);
      return _boolean(op == '==' ? equal : _define(_isZero(equal)));
    }
    return _operate(node.element, op, left, right);
  }

  /// A binary operator that [method] implements. Without one the left operand
  /// is dynamic, and its kind says whether it is a number.
  _Typed _operate(
    MethodElement? method,
    String op,
    _Typed left,
    _Typed right,
  ) => method?.library.isDartCore ?? true
      ? _arithmetic(op, left, right)
      : throw const _OutsideSlice();

  _Typed _prefix(PrefixExpression node) {
    final op = node.operator.lexeme, operand = node.operand;
    if (op == '-' && operand is IntegerLiteral) return _negated(operand);
    if (op == '!') {
      final value = _evaluated(operand, element.library.typeProvider.boolType);
      final word = _as(value, _Value.boolean).word;
      return _boolean(_define(_isZero(word)));
    }
    if (op != '-' || node.element?.library.isDartCore != true) {
      throw const _OutsideSlice();
    }
    return _negative(_expression(operand));
  }

  _Typed _negated(IntegerLiteral literal) {
    if (literal.staticType!.isDartCoreDouble) {
      return _double(-literal.value!.toDouble());
    }
    if (literal.value case final magnitude?) return _number(-magnitude);
    // The signed spelling can fit even when its positive magnitude cannot.
    final digits = literal.literal.lexeme.replaceAll('_', '');
    return _number(int.tryParse('-$digits') ?? (throw const _OutsideSlice()));
  }

  _Typed _negative(_Typed value) => switch (value.kind) {
    _Value.integer => _integer(_define(IntSubtract(_literal(0), value.word))),
    // Only the sign bit changes, also in a zero and a NaN.
    _Value.floating => .of(
      _Value.floating,
      _define(IntAdd(value.word, _literal(-0x8000000000000000))),
    ),
    final _Numbers numbers => _perNumber(value, numbers, _negative),
    _ => throw const _OutsideSlice(),
  };

  /// The operators of int, double and num. The result is an int only if both
  /// operands are, whatever the static types say.
  _Typed _arithmetic(String op, _Typed left, _Typed right) {
    for (final (value, other) in [(left, right), (right, left)]) {
      if (value.kind case final _Numbers numbers when !numbers.none) {
        return _perNumber(
          value,
          numbers,
          (single) => identical(value, left)
              ? _arithmetic(op, single, other)
              : _arithmetic(op, other, single),
        );
      }
    }
    if (left.kind == _Value.integer && right.kind == _Value.integer) {
      return _integerOp(op, left.word, right.word);
    }
    final x = _asDouble(left), y = _asDouble(right);
    return .of(
      _Value.floating,
      _define(switch (op) {
        '+' => DoubleArithmetic(FloatArithmetic.add, x, y),
        '-' => DoubleArithmetic(FloatArithmetic.subtract, x, y),
        '*' => DoubleArithmetic(FloatArithmetic.multiply, x, y),
        '/' => DoubleArithmetic(FloatArithmetic.divide, x, y),
        '%' => NumericCall(NumericFunction.modulo, [x, y]),
        _ => throw const _OutsideSlice(),
      }),
    );
  }

  ValueId _asDouble(_Typed value) => switch (value.kind) {
    _Value.floating => value.word,
    _Value.integer => _define(IntToDouble(value.word)),
    _ => throw const _OutsideSlice(),
  };

  _Typed _integerOp(String op, ValueId left, ValueId right) {
    if (_current.definitions.lastOrNull
        case (final id, IntLiteral(:final value))
        when id == right && value > 0) {
      if (op == '%') return _integer(_define(IntModulo(left, right)));
      if (op == '~/') return _integer(_define(IntQuotient(left, right)));
    }
    if (op == '<<') _nonnegative(right);
    return switch (op) {
      '+' => _integer(_define(IntAdd(left, right))),
      '-' => _integer(_define(IntSubtract(left, right))),
      '*' => _integer(_define(IntMultiply(left, right))),
      '&' => _integer(_define(IntAnd(left, right))),
      '<<' => _integer(_define(IntShiftLeft(left, right))),
      '/' => _arithmetic(
        op,
        .of(_Value.floating, _define(IntToDouble(left))),
        .of(_Value.floating, _define(IntToDouble(right))),
      ),
      '<' => _boolean(_define(IntLess(left, right))),
      '>' => _boolean(_define(IntLess(right, left))),
      '<=' => _boolean(_define(_not(IntLess(right, left)))),
      '>=' => _boolean(_define(_not(IntLess(left, right)))),
      _ => throw const _OutsideSlice(),
    };
  }

  /// `==` with the null rule, then the left operand's operator.
  ValueId _equality(_Typed left, _Typed right) {
    final a = left.kind, b = right.kind;
    // Only null is equal to null.
    if (a == _Value.nullValue) return _nullTest(right);
    if (b == _Value.nullValue) return _nullTest(left);
    if ((_numbers(a), _numbers(b)) case (final x?, final y?)) {
      return _equalNumbers(left, x, right, y);
    }
    if (a == b && _comparesWords(a)) {
      return _define(WordEquals(left.word, right.word));
    }
    if (a == _Value.string && b == _Value.string) {
      return _define(
        StaticCall(stringEquals, [
          left.word,
          right.word,
        ], signature: stringSignatures[stringEquals]!),
      );
    }
    // [Lists are equal only to themselves](https://github.com/medz/dartc/blob/e20eb0e9/src/sdk/std/lib/core/list.dart#L897-L906).
    if (a is _ListOf && b is _ListOf) {
      return _define(WordEquals(left.word, right.word));
    }
    if (a is _Functions && b is _Functions) {
      return _functionEquals(a, left.word, b, right.word);
    }
    if (a == _Value.nativeLibrary && b == _Value.nativeLibrary) {
      return _define(
        WordEquals(
          _define(ReadCell(left.word, 1)),
          _define(ReadCell(right.word, 1)),
        ),
      );
    }
    if (!executable) throw const _OutsideSlice();
    return _generalCall(_equalsGeneral, [
      _toGeneral(left).word,
      _toGeneral(right).word,
    ]);
  }

  /// Kinds whose equal values have the same word.
  bool _comparesWords(_Kind kind) =>
      kind == _Value.boolean ||
      kind == _Value.optionalBoolean ||
      kind == _Value.symbol;

  ValueId _nullTest(_Typed value) =>
      value.kind is _Shapes || value.kind is _Record
      ? _hasType(value, element.library.typeProvider.nullType)
      : _isNull(value) ?? _literal(0);

  /// The words of null are both zero. So an int or null needs no branch.
  ValueId _equalNumbers(_Typed left, _Numbers a, _Typed right, _Numbers b) {
    if (left.kind is _Value && right.kind is _Value) {
      return _define(switch ((left.kind, right.kind)) {
        (_Value.integer, _Value.integer) => WordEquals(left.word, right.word),
        (_Value.floating, _Value.floating) => DoubleEquals(
          left.word,
          right.word,
        ),
        (_Value.integer, _) => IntDoubleEquals(left.word, right.word),
        _ => IntDoubleEquals(right.word, left.word),
      });
    }
    if (!a.floating && !b.floating) return _sameLanes(left, right);
    ValueId each(_Typed value, _Numbers numbers, ValueId Function(_Typed) by) =>
        value.kind is _Numbers
        ? _perNumber(value, numbers, (single) => _boolean(by(single))).word
        : by(value);
    return each(left, a, (x) => each(right, b, (y) => _equality(x, y)));
  }

  /// Whether two numbers or nulls are the same kind with the same bits.
  ValueId _sameLanes(_Typed left, _Typed right) {
    const all = _Numbers(none: true, integer: true, floating: true);
    final [kind, word] = _as(left, all).lanes;
    final [other, bits] = _as(right, all).lanes;
    return _define(
      IntAnd(_define(WordEquals(kind, other)), _define(WordEquals(word, bits))),
    );
  }

  /// [If-null expressions](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16337-L16344)
  _Typed _ifNull(BinaryExpression node) {
    final left = _expression(node.leftOperand);
    _Typed fallback() => _expression(node.rightOperand);
    if (left.kind == _Value.nullValue) return fallback();
    final absent = _isNull(left);
    if (absent == null) return left;
    final type = element.library.typeSystem.promoteToNonNull(
      node.leftOperand.staticType!,
    );
    return _choose(
      absent,
      fallback,
      () => _present(left, type),
      _modified(node.rightOperand),
    );
  }

  /// [Null check](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.12/nnbd/feature-specification.md#L1408-L1413)
  _Typed _nonNull(Expression operand, DartType result) {
    return _presentOrThrow(_expression(operand), result);
  }

  _Typed _presentOrThrow(_Typed value, DartType result) {
    if (value.kind == _Value.nullValue) _callError(.typeError, 'TypeError');
    final absent = _isNull(value);
    if (absent == null) return value;
    _require(_define(_isZero(absent)), .typeError, 'TypeError');
    return _present(value, result);
  }
}
