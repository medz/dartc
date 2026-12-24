part of '../dartc_frontend.dart';

/// Operators. Those of numbers, booleans and text are operations, and the
/// others are members.
extension on _Builder {
  _Typed _double(double n) => .of(_Value.floating, _literal(_doubleBits(n)));

  _Typed _binary(BinaryExpression node) {
    final op = node.operator.lexeme;
    switch (op) {
      case '||' || '&&':
        return _booleanValue(node);
      case '??':
        return _ifNull(node);
      case '+' when node.staticType!.isDartCoreString:
        final text = node.computeConstantValue()?.value?.toStringValue();
        if (text != null) return _text(text);
    }
    final own = node.leftOperand;
    final left = _receiver(own), after = _after(own);
    if (op == '==' || op == '!=') {
      // Null is compared before any method takes it.
      final right = _expression(node.rightOperand);
      final equal = _equality(left, right, after: after);
      return _boolean(op == '==' ? equal : _define(_isZero(equal)));
    }
    final right = _operand(
      node.rightOperand,
      node.rightOperand.correspondingParameter,
    );
    return after == null
        ? _operate(node.element, op, left, right, source: own)
        : _operatorCall(node.element, op, left, [right], after: after);
  }

  /// A binary operator that [method] implements. Without one the left operand
  /// is dynamic, and its kind says whether it is a number.
  _Typed _operate(
    MethodElement? method,
    String op,
    _Typed left,
    _Typed right, {
    Expression? source,
    DartType? type,
  }) {
    if (method != null && _isExtension(method)) {
      return _extensionCall(
        method,
        left,
        [(name: null, value: right)],
        source: source,
        type: type,
      );
    }
    if (_numbers(left.kind) case final numbers?
        when left.kind != _Value.nullValue) {
      if (left.kind is _Numbers) {
        return _perNumber(
          left,
          numbers,
          (single) => _operate(method, op, single, right),
        );
      }
      return _numberOperator(op, left, right);
    }
    if (left.kind == _Value.boolean && right.kind == _Value.boolean) {
      return _boolean(
        _define(switch (op) {
          '&' => IntAnd(left.word, right.word),
          '|' => IntOr(left.word, right.word),
          _ => IntXor(left.word, right.word),
        }),
      );
    }
    if (left.kind == _Value.string && right.kind == _Value.string) {
      return _concatenate([left.word, right.word]);
    }
    return _operatorCall(method, op, left, [right]);
  }

  /// What [left], an int or a double, does with [right], which can be dynamic.
  /// Only an int has the operators on bits.
  _Typed _numberOperator(String op, _Typed left, _Typed right) {
    final provider = library.typeProvider;
    final bits = const {'&', '|', '^', '<<', '>>', '>>>'}.contains(op);
    if (bits && left.kind == _Value.floating) _absentMember();
    final type = bits ? provider.intType : provider.numType;
    return _arithmetic(op, left, _checked(type, right));
  }

  /// Calls the operator [name], which [method] declares unless [self] is
  /// dynamic.
  _Typed _operatorCall(
    MethodElement? method,
    String name,
    _Typed self,
    List<_Typed> operands, {
    _SuperOf? after,
  }) {
    final args = [for (final o in operands) (name: null, value: o)];

    final message = _message(.method, name);
    return method == null
        ? _dynamicSend(self, message, args)
        : _send(self, message, args, method.returnType, after: after);
  }

  _Typed _prefix(PrefixExpression node) {
    final op = node.operator.lexeme, operand = node.operand;
    if (op == '-' && operand is IntegerLiteral) return _negated(operand);
    if (op == '!') {
      final value = _evaluated(operand, library.typeProvider.boolType);
      final word = _as(value, _Value.boolean).word;
      return _boolean(_define(_isZero(word)));
    }
    final value = _receiver(operand), after = _after(operand);
    if (node.element case final own? when _isExtension(own)) {
      return _extensionCall(own, value, const [], source: operand);
    }
    final method = node.element;
    if (method == null || after != null || _numbers(value.kind) == null) {
      final name = op == '-' ? 'unary-' : op;
      return _operatorCall(method, name, value, const [], after: after);
    }
    return _unary(method, value);
  }

  _Typed _unary(MethodElement method, _Typed value) {
    if (method.name == '-') return _negative(value);
    final word = _as(value, _Value.integer).word;
    return _integer(_define(IntXor(word, _literal(-1))));
  }

  _Typed _negated(IntegerLiteral literal) {
    if (literal.staticType!.isDartCoreDouble) {
      return _double(-_exactDouble(literal));
    }
    if (literal.value case final magnitude?) return _number(-magnitude);
    // The signed spelling can fit even when its positive magnitude cannot.
    final digits = literal.literal.lexeme.replaceAll('_', '');
    return _number(int.tryParse('-$digits') ?? (throw const _OutsideSlice()));
  }

  /// The number that the digits say. It can be more than an int holds.
  /// [Integer literals](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L9327-L9331)
  double _exactDouble(IntegerLiteral literal) =>
      BigInt.parse(literal.literal.lexeme.replaceAll('_', '')).toDouble();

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
    switch (op) {
      case '<':
        return _boolean(_numberLess(left, right));
      case '>':
        return _boolean(_numberLess(right, left));
      case '<=':
        return _boolean(_numberLess(left, right, orEqual: true));
      case '>=':
        return _boolean(_numberLess(right, left, orEqual: true));
    }
    final x = _asDouble(left), y = _asDouble(right);
    if (op == '~/' || op == '%') {
      final types = library.typeProvider;
      return _send(.of(_Value.floating, x), _message(.method, op), [
        (name: null, value: .of(_Value.floating, y)),
      ], op == '%' ? types.doubleType : types.intType);
    }
    return .of(
      _Value.floating,
      _define(switch (op) {
        '+' => DoubleArithmetic(FloatArithmetic.add, x, y),
        '-' => DoubleArithmetic(FloatArithmetic.subtract, x, y),
        '*' => DoubleArithmetic(FloatArithmetic.multiply, x, y),
        '/' => DoubleArithmetic(FloatArithmetic.divide, x, y),
        _ => throw const _OutsideSlice(),
      }),
    );
  }

  /// Compares the numbers themselves, though an int can round when it becomes
  /// a double. The order of the doubles is right unless they are equal, and
  /// then both are whole.
  ValueId _numberLess(_Typed left, _Typed right, {bool orEqual = false}) {
    final x = _asDouble(left), y = _asDouble(right);
    final integer = left.kind == _Value.integer ? left.word : right.word;
    final constant = _constantOf(integer);
    if (left.kind == right.kind ||
        constant != null && constant.abs() <= 1 << 53) {
      return _define(DoubleLess(x, y, orEqual: orEqual));
    }
    // The double 2^63 is above every int. It becomes the largest one, which
    // no other double equals.
    const largest = 0x7fffffffffffffff;
    final whole = _define(
      DoubleToInt(left.kind == _Value.integer ? right.word : left.word),
    );
    final beyond = _define(WordEquals(whole, _literal(largest)));
    final ValueId tie;
    if (left.kind == _Value.integer) {
      final below = _define(
        orEqual ? _not(IntLess(whole, integer)) : IntLess(integer, whole),
      );
      tie = _define(IntOr(below, beyond));
    } else {
      final below = _define(
        orEqual ? _not(IntLess(integer, whole)) : IntLess(whole, integer),
      );
      tie = _define(IntAnd(below, _define(_isZero(beyond))));
    }
    return _define(
      IntOr(
        _define(DoubleLess(x, y)),
        _define(IntAnd(_define(DoubleEquals(x, y)), tie)),
      ),
    );
  }

  ValueId _asDouble(_Typed value) => switch (value.kind) {
    _Value.floating => value.word,
    _Value.integer => _define(IntToDouble(value.word)),
    final _Numbers numbers => _perNumber(
      value,
      numbers,
      (single) => .of(_Value.floating, _asDouble(single)),
    ).word,
    _ => throw const _OutsideSlice(),
  };

  _Typed _integerOp(String op, ValueId left, ValueId right) {
    if (op == '%' || op == '~/') return _division(op, left, right);
    if (const {'<<', '>>', '>>>'}.contains(op)) _nonnegative(right);
    return switch (op) {
      '+' => _integer(_define(IntAdd(left, right))),
      '-' => _integer(_define(IntSubtract(left, right))),
      '*' => _integer(_define(IntMultiply(left, right))),
      '&' => _integer(_define(IntAnd(left, right))),
      '|' => _integer(_define(IntOr(left, right))),
      '^' => _integer(_define(IntXor(left, right))),
      '<<' => _integer(_define(IntShiftLeft(left, right))),
      '>>' => _integer(_define(IntShiftRight(left, right))),
      '>>>' => _integer(_define(IntShiftRight(left, right, signed: false))),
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

  /// Divides by the magnitude of the divisor. Its sign changes only the
  /// quotient.
  _Typed _division(String op, ValueId left, ValueId right) {
    final constant = _constantOf(right);
    if (constant != null && constant > 0) {
      return _integer(
        _define(op == '%' ? IntModulo(left, right) : IntQuotient(left, right)),
      );
    }
    if (constant == null || constant == 0) {
      _require(_define(_isZero(_define(_isZero(right)))), .zeroDivisor);
    }
    final sign = _define(IntShiftRight(right, _literal(63)));
    ValueId signed(ValueId word) =>
        _define(IntSubtract(_define(IntXor(word, sign)), sign));
    final magnitude = signed(right);
    return _integer(
      op == '%'
          ? _define(IntModulo(left, magnitude))
          : signed(_define(IntQuotient(left, magnitude))),
    );
  }

  /// `==` with the null rule, then the left operand's operator.
  /// [Equality](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16459-L16471)
  ValueId _equality(_Typed left, _Typed right, {_SuperOf? after}) {
    final a = left.kind, b = right.kind;
    // Only null is equal to null.
    if (a == _Value.nullValue) return _nullTest(right);
    if (b == _Value.nullValue) return _nullTest(left);
    if ((_numbers(a), _numbers(b)) case (final x?, final y?)) {
      return _equalNumbers(left, x, right, y);
    }
    if (a is _Record && b is _Record) {
      return _sameRecords(left, right, _equality);
    }
    if (a == b && _comparesWords(a)) {
      return _define(WordEquals(left.word, right.word));
    }
    if (a is _Functions && b is _Functions) {
      return _functionEquals(left, right);
    }
    if (a is _Instances) return _equalInstances(left, a, right, after);
    if (_isText(a) && (_isText(b) || b == _Value.managed) ||
        a == _Value.managed && _isText(b)) {
      return _textEquality(left, right);
    }
    return _generalCall(_equalsGeneral, [
      _toGeneral(left).word,
      _toGeneral(right).word,
    ]);
  }

  bool _isText(_Kind kind) =>
      kind == _Value.string || kind == _Value.optionalString;

  /// Whether [left] and [right] are equal, of which one is a String or null and
  /// the other can be a String too.
  ValueId _textEquality(_Typed left, _Typed right) {
    final a = left.kind, b = right.kind;
    if (a == _Value.string && b == _Value.string) {
      return _callOwn('_textEquals', const [], [left, right]).word;
    }
    return _defer(
      Declaration(library: 'dartc:general', name: '== ${a.key} ${b.key}'),
      [left, right],
      _Value.boolean,
      (f, words) => f._equalTexts(words.first.as(a), words.last.as(b)),
    ).word;
  }

  /// As [_textEquality], unless both are known to be Strings.
  _Typed _equalTexts(_Typed left, _Typed right) {
    final a = left.kind, b = right.kind, tags = _tags;
    ValueId isText(_Typed value) => switch (value.kind) {
      _Value.managed => _isAmong(_define(ValueTag(value.word, tags)), [
        tags.narrow,
        tags.wide,
      ]),
      _ => _define(_isZero(_nullTest(value))),
    };
    _Typed other() => a == _Value.managed
        ? _boolean(
            _generalCall(_equalsGeneral, [left.word, _toGeneral(right).word]),
          )
        : _boolean(_nullTest(right));
    final text = _Value.string;
    if (a == text) {
      return _choose(
        isText(right),
        () => _boolean(_textEquality(left, right.as(text))),
        () => _flag(false),
      );
    }
    return _choose(
      isText(left),
      () => b == text
          ? _boolean(_textEquality(left.as(text), right))
          : _equalTexts(left.as(text), right),
      other,
    );
  }

  ValueId _equalInstances(
    _Typed left,
    _Instances kind,
    _Typed right,
    _SuperOf? after,
  ) {
    if (_isNull(left) case final absent?) {
      return _choose(
        absent,
        () => _boolean(_nullTest(right)),
        () => _boolean(
          _equalInstances(left.as(kind.nonNull), kind.nonNull, right, after),
        ),
      ).word;
    }
    _Typed call(_Typed other) => _send(
      left,
      _message(.method, '=='),
      [(name: null, value: other)],
      library.typeProvider.boolType,
      after: after,
    );
    final absent = _isNull(right);
    if (absent == null) return call(right).word;
    final type = library.typeProvider.objectType;
    return _choose(
      absent,
      () => _flag(false),
      () => call(_present(right, type)),
    ).word;
  }

  /// Kinds whose equal values have the same word.
  bool _comparesWords(_Kind kind) =>
      kind == _Value.boolean || kind == _Value.optionalBoolean;

  ValueId _nullTest(_Typed value) => _isNull(value) ?? _literal(0);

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
    final type = library.typeSystem.promoteToNonNull(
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
    if (value.kind == _Value.nullValue) _fail(.typeError);
    final absent = _isNull(value);
    if (absent == null) return value;
    _require(_define(_isZero(absent)), .typeError);
    return _present(value, result);
  }

  /// The int that [value] is known to be from its definition in this block.
  int? _constantOf(ValueId value) {
    for (final (id, op) in _current.definitions.reversed) {
      if (id == value) return op is IntLiteral ? op.value : null;
    }
    return null;
  }
}
