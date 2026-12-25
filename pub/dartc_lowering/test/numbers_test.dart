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
