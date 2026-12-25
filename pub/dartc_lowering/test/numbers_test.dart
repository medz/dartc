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

  test('a comparison of words with both signs turned has none', () {
    MirFunction less(MirOp left, MirOp right) =>
        MirFunction(Declaration(library: 'test', name: 'below'), [
          BasicBlock(
            BlockId(0),
            [v(0), v(1)],
            [
              (v(2), IntLiteral(-0x8000000000000000)),
              (v(3), left),
              (v(4), right),
              (v(5), IntLess(v(3), v(4))),
            ],
            Return(v(5)),
          ),
        ]);
    WordOp test(MirOp left, MirOp right) =>
        less(left, right).lower().blocks.single.definitions.last.$2;
    final turned = IntXor(v(0), v(2)), other = IntXor(v(2), v(1));
    expect(
      test(turned, other),
      isA<UnsignedLessI64>()
          .having((o) => o.left, 'left', v(0))
          .having((o) => o.right, 'right', v(1)),
    );
    // A number is turned when the code is made.
    expect(test(turned, IntLiteral(5)), isA<UnsignedLessI64>());
    expect(test(IntLiteral(4), IntLiteral(5)), isA<SignedLessI64>());
    expect(test(turned, IntAdd(v(1), v(1))), isA<SignedLessI64>());
  });
}
