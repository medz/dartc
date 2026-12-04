import 'dart:math';

import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/src/optimize/reduce.dart';
import 'package:test/test.dart';

bool _holds(HirRelation relation, num a, num b) => switch (relation) {
  .equal => a == b,
  .notEqual => a != b,
  .less => a < b,
  .lessOrEqual => a <= b,
  .greater => a > b,
  .greaterOrEqual => a >= b,
};

HirConst _value(HirCompare compare, HirValue value) =>
    identical(value, compare.left) || identical(value, compare.right)
    ? value as HirConst
    : throw StateError('$value is not an operand.');

/// Checks that each comparison that [compare] implies has the answer it says,
/// whichever answer [compare] has.
void _expectImplied(HirCompare compare) {
  final HirCompare(:relation, :left, :right) = compare;
  final holds = _holds(
    relation,
    (left as HirConst).value as num,
    (right as HirConst).value as num,
  );
  for (final (implied, answer) in impliedBy(compare, holds: holds)) {
    final a = _value(compare, implied.left).value as num;
    final b = _value(compare, implied.right).value as num;
    expect(
      _holds(implied.relation, a, b),
      answer,
      reason:
          '$a ${relation.symbol} $b is $holds, so '
          '${implied.relation.symbol} of the operands is $answer',
    );
  }
}

void main() {
  final random = Random(7);
  final integers = [0, 1, -1, 1 << 62, -(1 << 63), (1 << 63) - 1];
  final floats = [0.0, -0.0, 1.5, -1.5, double.nan, double.infinity];

  test('comparisons of integers imply what they say', () {
    for (var i = 0; i < 2000; i++) {
      int pick() => i.isEven
          ? integers[random.nextInt(integers.length)]
          : random.nextInt(5) - 2;
      for (final relation in HirRelation.values) {
        _expectImplied(
          HirCompare(relation, HirConst(pick()), HirConst(pick())),
        );
      }
    }
  });

  test('comparisons of doubles imply what they say, also with NaN', () {
    for (final a in floats) {
      for (final b in floats) {
        for (final relation in HirRelation.values) {
          _expectImplied(HirCompare(relation, HirConst(a), HirConst(b)));
        }
      }
    }
  });
}
