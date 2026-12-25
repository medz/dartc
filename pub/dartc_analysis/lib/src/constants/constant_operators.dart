import 'package:dartc_syntax/dartc_syntax.dart';

import '../ids.dart';
import 'constants.dart';

/// The operators of numbers, texts and booleans, which run while the program is
/// compiled.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L8780-L8900)
final class ConstantOperators(final Constants _constants) {
  /// What the operator [kind] makes of the constant [value], or none if that is
  /// no constant.
  ConstantId prefixed(Kind kind, ConstantId value) => switch ((
    kind,
    _constants.kind(value),
  )) {
    (.negate, .integer) => _constants.integer(-_constants.integerOf(value)),
    (.negate, .floating) => _constants.floating(-_constants.floatOf(value)),
    (.complement, .integer) => _constants.integer(~_constants.integerOf(value)),
    (.not, .trueValue) => .falseValue,
    (.not, .falseValue) => .trueValue,
    _ => .none,
  };

  /// What the operator [kind] makes of [left] and [right], or none if that is
  /// no constant or if it throws.
  ConstantId between(Kind kind, ConstantId left, ConstantId right) {
    final a = _numberOf(left), b = _numberOf(right);
    if (a is int && b is int) {
      return _ofIntegers(kind, a, b) ?? _ofNumbers(kind, a, b);
    }
    if (a != null && b != null) return _ofNumbers(kind, a, b);
    if (_constants.kind(left) == .text && _constants.kind(right) == .text) {
      return kind == .add
          ? _constants.text(_constants.textOf(left) + _constants.textOf(right))
          : .none;
    }
    if (!_isBool(left) || !_isBool(right)) return .none;
    final first = left == .trueValue, second = right == .trueValue;
    return switch (kind) {
      .and => .ofBool(first & second),
      .or => .ofBool(first | second),
      .xor => .ofBool(first ^ second),
      _ => .none,
    };
  }

  /// Whether two constants are equal, of which the first is null, a number or
  /// something whose operator is that of an object.
  bool areEqual(ConstantId left, ConstantId right) {
    final a = _numberOf(left), b = _numberOf(right);
    return a != null && b != null ? _order(a, b) == 0 : left == right;
  }

  /// What a constant is in a text, or null if it can not be in one.
  String? textOf(ConstantId value) => switch (_constants.kind(value)) {
    .nullValue => 'null',
    .trueValue => 'true',
    .falseValue => 'false',
    .text => _constants.textOf(value),
    .integer => '${_constants.integerOf(value)}',
    .floating => '${_constants.floatOf(value)}',
    _ => null,
  };

  bool _isBool(ConstantId value) => value == .trueValue || value == .falseValue;

  num? _numberOf(ConstantId value) => switch (_constants.kind(value)) {
    .integer => _constants.integerOf(value),
    .floating => _constants.floatOf(value),
    _ => null,
  };

  ConstantId? _ofIntegers(Kind kind, int a, int b) {
    final isShift = switch (kind) {
      .shiftLeft || .shiftRight || .shiftRightUnsigned => true,
      _ => false,
    };
    if (isShift && b < 0) return .none;
    if (kind == .truncatingDivide && b == 0) return .none;
    if (kind == .modulo && b == 0) return .none;
    final value = switch (kind) {
      .add => a + b,
      .subtract => a - b,
      .multiply => a * b,
      .truncatingDivide => a ~/ b,
      .modulo => a % b,
      .and => a & b,
      .or => a | b,
      .xor => a ^ b,
      .shiftLeft => a << b,
      .shiftRight => a >> b,
      .shiftRightUnsigned => a >>> b,
      _ => null,
    };
    return value == null ? null : _constants.integer(value);
  }

  /// Whether [a] is less than [b], the same, or more, by the sign of what this
  /// returns, or null if one is no number. No integer is rounded, whatever
  /// compiled this.
  int? _order(num a, num b) => switch ((a, b)) {
    (final int a, final int b) => a.compareTo(b),
    (final double a, final int b) => switch (_orderMixed(b, a)) {
      null => null,
      final order => -order,
    },
    (final int a, final double b) => _orderMixed(a, b),
    _ when a.isNaN || b.isNaN => null,
    _ => a < b ? -1 : (a > b ? 1 : 0),
  };

  int? _orderMixed(int a, double b) {
    const limit = 9223372036854775808.0;
    if (b.isNaN) return null;
    if (b >= limit) return -1;
    if (b < -limit) return 1;
    final whole = b.truncate();
    return a != whole ? a.compareTo(whole) : _order(whole.toDouble(), b);
  }

  ConstantId _ofNumbers(Kind kind, num a, num b) {
    switch (kind) {
      case .less:
        return .ofBool((_order(a, b) ?? 0) < 0);
      case .greater:
        return .ofBool((_order(a, b) ?? 0) > 0);
      case .lessEqual:
        return .ofBool((_order(a, b) ?? 1) <= 0);
      case .greaterEqual:
        return .ofBool((_order(a, b) ?? -1) >= 0);
      case .truncatingDivide:
        final result = a / b;
        return result.isFinite ? _constants.integer(result.truncate()) : .none;
      default:
        break;
    }
    final x = a.toDouble(), y = b.toDouble();
    final value = switch (kind) {
      .add => x + y,
      .subtract => x - y,
      .multiply => x * y,
      .divide => x / y,
      .modulo => x % y,
      _ => null,
    };
    return value == null ? .none : _constants.floating(value);
  }
}
