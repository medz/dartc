import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

void main() {
  const v = ValueId.new;

  test('double self-comparison tests only for NaN', () {
    final body = MirFunction(Declaration(library: 'test', name: 'numeric'), [
      BasicBlock(
        BlockId(0),
        [v(0)],
        [(v(1), DoubleEquals(v(0), v(0)))],
        Return(v(1)),
      ),
    ], signature: const CallSignature(doubles: {0})).lower();
    final [(_, check)] = body.blocks.single.definitions;
    check as LessF64;
    expect((check.left, check.right, check.orEqual), (v(0), v(0), true));
  });

  test('an index test bounds the number that a constant divides', () {
    const b = BlockId.new;
    final body = MirFunction(Declaration(library: 'test', name: 'digits'), [
      BasicBlock(
        b(0),
        [v(0)],
        [(v(1), IntLiteral(100000000)), (v(2), IntBelow(v(0), v(1)))],
        Branch(v(2), Edge(b(1)), Edge(b(2))),
      ),
      BasicBlock(b(1), [], [
        (v(3), IntLiteral(10000)),
        (v(4), IntQuotient(v(0), v(3))),
      ], Return(v(4))),
      BasicBlock(b(2), [], [], Return(v(0))),
    ]).lower();
    // One word holds the product, and a power of two divides it.
    expect(
      body.blocks[1].definitions
          .map((d) => d.$2)
          .where((op) => op is! ConstI64 && op is! CopyI64),
      [isA<MulI64>(), isA<UnsignedDivideI64>()],
    );
  });

  test('a multiple that only a sum takes scales its address', _multiples);

  test('two shifts of a word turn it if no bit is left to both', _turns);

  test('a product divides by a number in a loop', () {
    const b = BlockId.new;
    Iterable<WordOp> divide(BlockId next) =>
        MirFunction(Declaration(library: 'test', name: 'quotient'), [
          BasicBlock(b(0), [v(0)], [], Jump(Edge(b(1), [v(0)]))),
          BasicBlock(
            b(1),
            [v(1)],
            [(v(2), IntLiteral(10)), (v(3), IntQuotient(v(1), v(2)))],
            Branch(v(3), Edge(next, [v(3)]), Edge(b(2), [v(3)])),
          ),
          BasicBlock(b(2), [v(4)], [], Return(v(4))),
        ]).lower().blocks.expand((block) => block.definitions).map((d) => d.$2);
    expect(divide(b(1)).whereType<MultiplyHighI64>(), hasLength(1));
    expect(divide(b(1)).whereType<DivideI64>(), isEmpty);
    expect(divide(b(2)).whereType<SignedDivideI64>(), hasLength(1));
  });
}

void _turns() {
  const v = ValueId.new, b0 = BlockId(0);
  List<WordOp> joined(int up, int down, {bool signed = false}) =>
      MirFunction(Declaration(library: 'test', name: 'turned'), [
            BasicBlock(
              b0,
              [v(0)],
              [
                (v(1), IntLiteral(up)),
                (v(2), IntShiftLeft(v(0), v(1))),
                (v(3), IntLiteral(down)),
                (v(4), IntShiftRight(v(0), v(3), signed: signed)),
                (v(5), IntXor(v(2), v(4))),
              ],
              Return(v(5)),
            ),
          ])
          .lower()
          .blocks
          .single
          .definitions
          .map((d) => d.$2)
          .where((op) => op is! ConstI64)
          .toList();

  final [turn as RotateRightI64] = joined(25, 39);
  expect((turn.value, turn.bits), (v(0), 39));
  for (final operations in [
    joined(25, 38),
    joined(25, 39, signed: true),
    joined(64, 0),
  ]) {
    expect(operations.whereType<RotateRightI64>(), isEmpty);
  }
}

void _multiples() {
  const v = ValueId.new;
  for (final (op, factor, scale) in [
    (IntAdd(v(0), v(3)), 4, -4),
    (IntAdd(v(3), v(0)), 8, -8),
    (IntSubtract(v(0), v(3)), 8, 8),
    (IntAdd(v(0), v(3)), 16, null),
    (IntSubtract(v(3), v(0)), 8, null),
  ]) {
    final body = MirFunction(Declaration(library: 'test', name: 'place'), [
      BasicBlock(
        const BlockId(0),
        [v(0), v(1)],
        [
          (v(2), IntLiteral(factor)),
          (v(3), IntMultiply(v(1), v(2))),
          (v(4), op),
        ],
        Return(v(4)),
      ),
    ]).lower();
    final ops = {for (final (id, op) in body.blocks.single.definitions) id: op};
    final sum = ops[v(4)];
    if (scale == null) {
      expect(sum, isNot(isA<SubProductI64>()));
      continue;
    }
    sum as SubProductI64;
    expect((sum.from, sum.left), (v(0), v(1)));
    expect((ops[sum.right] as ConstI64).bits, scale);
  }
}
