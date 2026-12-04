import 'dart:math';

import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/src/optimize/reduce.dart';
import 'package:test/test.dart';

const _edges = [0, 1, -1, 2, 63, 64, 1 << 62, -(1 << 63), (1 << 63) - 1];
const _floats = [0.0, -0.0, 1.5, -1.5, double.nan, double.infinity, -1e308];

int? _integer(HirIntOperator operator, int a, int b) => switch (operator) {
  .add => a + b,
  .subtract => a - b,
  .multiply => a * b,
  .divide => b == 0 ? null : a ~/ b,
  .modulo => b == 0 ? null : a % b,
  .and => a & b,
  .or => a | b,
  .xor => a ^ b,
  .shiftLeft => b < 0 ? null : a << b,
  .shiftRight => b < 0 ? null : a >> b,
  .shiftRightUnsigned => b < 0 ? null : a >>> b,
};

bool _holds(HirRelation relation, num a, num b) => switch (relation) {
  .equal => a == b,
  .notEqual => a != b,
  .less => a < b,
  .lessOrEqual => a <= b,
  .greater => a > b,
  .greaterOrEqual => a >= b,
};

/// What [value] gives where the parameter [x] is [given].
Object? _evaluate(HirValue value, HirValue x, Object given) {
  Object? of(HirValue v) => _evaluate(v, x, given);
  return switch (value) {
    _ when identical(value, x) => given,
    HirConst(:final value) => value,
    HirIntBinary(:final operator, :final left, :final right) => _integer(
      operator,
      of(left) as int,
      of(right) as int,
    ),
    HirCompare(:final relation, :final left, :final right) => _holds(
      relation,
      of(left) as num,
      of(right) as num,
    ),
    HirUnary(operator: .not, :final operand) => !(of(operand) as bool),
    _ => throw StateError('$value cannot be evaluated here.'),
  };
}

void _expectSame(HirInstruction instruction, HirValue x, List<Object> values) {
  final reduced = reduce(instruction);
  for (final given in values) {
    expect(
      _evaluate(reduced, x, given),
      _evaluate(instruction, x, given),
      reason: '$instruction with $given',
    );
  }
}

void main() {
  final random = Random(11);
  final integers = [
    ..._edges,
    for (var i = 0; i < 40; i++)
      random.nextInt(1 << 32) << 32 ^ random.nextInt(1 << 32),
  ];

  test('integer operations reduce to what gives the same', () {
    final x = HirBlock([.integer]).parameters.single;
    for (final operator in HirIntOperator.values) {
      for (final c in _edges) {
        final constant = HirConst(c);
        final values = [
          for (final v in integers)
            if (_integer(operator, v, c) != null &&
                _integer(operator, c, v) != null &&
                _integer(operator, v, v) != null)
              v,
        ];
        _expectSame(HirIntBinary(operator, x, constant), x, values);
        _expectSame(HirIntBinary(operator, constant, x), x, values);
        _expectSame(HirIntBinary(operator, x, x), x, values);
      }
    }
  });

  test('comparisons and their negations reduce to what gives the same', () {
    for (final (type, values) in [
      (HirType.integer, integers),
      (HirType.float, _floats),
    ]) {
      final x = HirBlock([type]).parameters.single;
      for (final relation in HirRelation.values) {
        for (final c in values.take(7)) {
          final constant = HirConst(c);
          for (final compare in [
            HirCompare(relation, x, constant),
            HirCompare(relation, x, x),
          ]) {
            _expectSame(compare, x, values);
            _expectSame(HirUnary(.not, compare), x, values);
          }
        }
      }
    }
  });
}
