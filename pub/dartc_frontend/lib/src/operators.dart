part of '../dartc_frontend.dart';

/// How sources write each binary operator.
const _operators = {
  Kind.ifNull: '??',
  Kind.either: '||',
  Kind.both: '&&',
  Kind.equal: '==',
  Kind.notEqual: '!=',
  Kind.less: '<',
  Kind.greater: '>',
  Kind.lessEqual: '<=',
  Kind.greaterEqual: '>=',
  Kind.or: '|',
  Kind.xor: '^',
  Kind.and: '&',
  Kind.shiftLeft: '<<',
  Kind.shiftRight: '>>',
  Kind.shiftRightUnsigned: '>>>',
  Kind.add: '+',
  Kind.subtract: '-',
  Kind.multiply: '*',
  Kind.divide: '/',
  Kind.modulo: '%',
  Kind.truncatingDivide: '~/',
};

/// Operators. Those of numbers, booleans and text are operations, and the
/// others are members.
extension on _Builder {
  _Typed _double(double n) => .of(_Value.floating, _literal(_doubleBits(n)));

  _Typed _binary(Node node, Kind kind, Node own, Node other) {
    switch (kind) {
      case .either || .both:
        return _booleanValue(node);
      case .ifNull:
        return _ifNull(node, own, other);
      case .add when source.type(node).isDartCoreString:
        final text = source.constantOr(node)?.text;
        if (text != null) return _text(text);
      default:
        break;
    }
    final left = _receiver(own), after = _after(own);
    if (kind == .equal || kind == .notEqual) {
      // Null is compared before any method takes it.
      final right = _expression(other);
      final equal = _equality(left, right, after: after);
      return _boolean(kind == .equal ? equal : _define(_isZero(equal)));
    }
    final right = _operand(other), op = _operators[kind]!;
    final method = source.meant(node) as MethodElement?;
    return after == null
        ? _operate(method, op, left, right, target: own)
        : _operatorCall(method, op, left, [right], target: own, after: after);
  }

  /// A binary operator that [method] implements. Without one the left operand
  /// is dynamic, and its kind says whether it is a number.
  _Typed _operate(
    MethodElement? method,
    String op,
    _Typed left,
    _Typed right, {
    Node? target,
    DartType? type,
  }) {
    if (method != null && _isExtension(method)) {
      return _extensionCall(
        method,
        left,
        [(name: null, value: right)],
        target: target,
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
    return _operatorCall(method, op, left, [right], target: target, type: type);
  }

  /// What [left], an int or a double, does with [right], which can be dynamic.
  /// Only an int has the operators on bits.
  _Typed _numberOperator(String op, _Typed left, _Typed right) {
    final bits = const {'&', '|', '^', '<<', '>>', '>>>'}.contains(op);
    if (bits && left.kind == _Value.floating) _absentMember();
    final type = bits ? model.intType : model.numType;
    return _arithmetic(op, left, _checked(type, right));
  }

  /// Calls the operator [name], which [method] declares unless [self], whose
  /// static type is [type] or that of [target], is dynamic.
  _Typed _operatorCall(
    MethodElement? method,
    String name,
    _Typed self,
    List<_Typed> operands, {
    Node? target,
    DartType? type,
    _SuperOf? after,
  }) {
    final args = [for (final o in operands) (name: null, value: o)];

    final message = _message(.method, name);
    return method == null
        ? _dynamicSend(self, message, args)
        : _sendTo(
            method,
            self,
            message,
            args,
            _declaredBy(method, method.returnType, target: target, on: type),
            method.returnType,
            target: target,
            after: after,
          );
  }

  _Typed _prefix(Node node, Kind kind, Node operand) {
    if (kind == .negate && source.kind(operand) == .integer) {
      return _negated(operand);
    }
    if (kind == .not) {
      final value = _evaluated(operand, model.boolType);
      final word = _as(value, _Value.boolean).word;
      return _boolean(_define(_isZero(word)));
    }
    final value = _receiver(operand), after = _after(operand);
    final method = source.meant(node) as MethodElement?;
    if (method != null && _isExtension(method)) {
      return _extensionCall(method, value, const [], target: operand);
    }
    if (method == null || after != null || _numbers(value.kind) == null) {
      final name = kind == .negate ? 'unary-' : '~';
      return _operatorCall(
        method,
        name,
        value,
        const [],
        target: operand,
        after: after,
      );
    }
    return _unary(method, value);
  }

  _Typed _unary(MethodElement method, _Typed value) {
    if (method.name == 'unary-') return _negative(value);
    final word = _as(value, _Value.integer).word;
    return _integer(_define(IntXor(word, _literal(-1))));
  }

  /// The minus is a part of the number, which can be the least one.
  _Typed _negated(Node literal) {
    final start = source.tree.start(literal);
    return source.type(literal).isDartCoreDouble
        ? _double(-source.numbers.whole(start)!)
        : _number(source.numbers.integer(start, isNegated: true)!);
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
      final types = model;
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
      DoubleToInt(
        .towardZero,
        left.kind == _Value.integer ? right.word : left.word,
      ),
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
    if (const {'<<', '>>', '>>>'}.contains(op) && !_isMasked(right)) {
      _nonnegative(right);
    }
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
  /// [Equality](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L16461-L16473)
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
    if (a is _Pointer && b is _Pointer) {
      return _define(WordEquals(left.word, right.word));
    }
    if (a is _Pointer || b is _Pointer) {
      return _equality(_outOfAddress(left), _outOfAddress(right), after: after);
    }
    if (a == b && _comparesWords(a)) {
      return _define(WordEquals(left.word, right.word));
    }
    if (a is _Functions && b is _Functions) {
      return _functionEquals(left, right);
    }
    if (a is _Instances) return _equalInstances(left, a, right, after);
    if (a == _Value.managed && b is _Record && !b.nullable) {
      return _withBoxed(left, right, right, b);
    }
    if (a is _Record && !a.nullable && b == _Value.managed) {
      return _withBoxed(left, right, left, a);
    }
    if (_isText(a) && (_isText(b) || b == _Value.managed)) {
      final areTexts = a == _Value.string && b == _Value.string;
      return _callOwn(areTexts ? '_textEquals' : '_equalsText', const [], [
        left,
        right,
      ]).word;
    }
    if (b == _Value.managed) {
      final name = a == _Value.integer
          ? '_integerEquals'
          : a == _Value.floating
          ? '_doubleEquals'
          : null;
      if (name != null) return _callOwn(name, const [], [left, right]).word;
    }
    final isText = a == _Value.managed && b == _Value.string;
    return _generalCall(isText ? _equalsText : _equalsGeneral, [
      _toGeneral(left).word,
      _toGeneral(right).word,
    ]);
  }

  bool _isText(_Kind kind) =>
      kind == _Value.string || kind == _Value.optionalString;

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
      model.boolType,
      after: after,
    );
    final absent = _isNull(right);
    if (absent == null) return call(right).word;
    final type = model.objectType;
    return _choose(
      absent,
      () => _flag(false),
      () => call(_present(right, type)),
    ).word;
  }

  /// Kinds whose equal values have the same word.
  bool _comparesWords(_Kind kind) =>
      kind == _Value.boolean || kind == _Value.optionalBoolean;

  /// Whether [other] is the object [self]. No other kind of value is.
  _Typed _sameObject(_Typed self, _Typed other) =>
      other.kind is _Instances || other.kind == _Value.managed
      ? _boolean(_define(WordEquals(self.word, other.word)))
      : _flag(false);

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

  /// [If-null expressions](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L16339-L16346)
  _Typed _ifNull(Node node, Node own, Node other) {
    final left = _arm(own, node);
    _Typed fallback() => _arm(other, node);
    if (left.kind == _Value.nullValue) return fallback();
    final absent = _isNull(left);
    if (absent == null) return left;
    final type = model.promoteToNonNull(_typeOf(own));
    return _choose(
      absent,
      fallback,
      () => _present(left, type),
      _modified(other),
    );
  }

  /// [Null check](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.12/nnbd/feature-specification.md#L1408-L1413)
  _Typed _nonNull(Node operand, DartType result) {
    return _presentOrThrow(_expression(operand), result);
  }

  _Typed _presentOrThrow(_Typed value, DartType result) {
    if (value.kind == _Value.nullValue) _fail(.typeError);
    final absent = _isNull(value);
    if (absent == null) return value;
    _require(_define(_isZero(absent)), .typeError);
    return _present(value, result);
  }

  /// Whether [value] is a number or an address that the code has in it.
  bool _isFixed(ValueId value) => switch (operationOf(value)) {
    IntLiteral() || ConstantReference() => true,
    _ => false,
  };

  /// Whether [value] is some of the bits of a number that is not negative.
  bool _isMasked(ValueId value) => switch (operationOf(value)) {
    IntAnd(:final left, :final right) => [
      left,
      right,
    ].any((v) => (_constantOf(v) ?? -1) >= 0),
    _ => false,
  };

  /// The int that [value] is known to be from its definition in this block.
  int? _constantOf(ValueId value) {
    final op = operationOf(value);
    return op is IntLiteral ? op.value : null;
  }
}
