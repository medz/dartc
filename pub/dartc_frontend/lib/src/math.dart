part of '../dartc_frontend.dart';

/// The functions of dart:math.
extension on _Builder {
  _Typed? _mathCall(String name, ArgumentList list) {
    final function = switch (name) {
      'sin' => NumericFunction.sine,
      'cos' => NumericFunction.cosine,
      'tan' => NumericFunction.tangent,
      'exp' => NumericFunction.exponential,
      'log' => NumericFunction.logarithm,
      'asin' => NumericFunction.arcSine,
      'acos' => NumericFunction.arcCosine,
      'atan' => NumericFunction.arcTangent,
      'atan2' => NumericFunction.arcTangent2,
      _ => null,
    };
    if (function == null && name != 'sqrt' && name != 'pow') return null;
    final args = [
      for (final a in _arguments(list))
        _checked(library.typeProvider.numType, a.value),
    ];
    if (name == 'pow') return _power(args.first, args.last);
    return .of(
      _Value.floating,
      _define(
        function == null
            ? DoubleSqrt(_asDouble(args.single))
            : NumericCall(function, [for (final a in args) _asDouble(a)]),
      ),
    );
  }

  /// The public result is num. An integral base and exponent still
  /// require a double when the exponent turns out to be negative.
  _Typed _power(_Typed base, _Typed exponent) {
    if (base.kind case final _Numbers numbers) {
      return _perNumber(base, numbers, (n) => _power(n, exponent));
    }
    if (exponent.kind case final _Numbers numbers) {
      return _perNumber(exponent, numbers, (n) => _power(base, n));
    }
    _Typed floating() => .of(
      _Value.floating,
      _define(NumericCall(.power, [_asDouble(base), _asDouble(exponent)])),
    );
    if (base.kind != _Value.integer || exponent.kind != _Value.integer) {
      return floating();
    }
    _Typed integer() => _integer(
      _define(NumericCall(.integerPower, [base.word, exponent.word])),
    );
    final constant = _constantOf(exponent.word);
    if (constant != null && constant >= 0) return integer();
    return _choose(
      _define(IntLess(exponent.word, _literal(0))),
      floating,
      integer,
    );
  }

  /// The int that [value] is known to be from its definition in this block.
  int? _constantOf(ValueId value) {
    for (final (id, op) in _current.definitions.reversed) {
      if (id == value) return op is IntLiteral ? op.value : null;
    }
    return null;
  }
}
