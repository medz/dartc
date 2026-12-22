import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

void main() {
  const v = ValueId.new;

  test('double self-comparison tests only for NaN', () {
    final body = MirFunction(
      (library: 'test', name: 'numeric'),
      [
        BasicBlock(
          BlockId(0),
          [v(0)],
          [(v(1), DoubleEquals(v(0), v(0)))],
          Return(v(1)),
        ),
      ],
      signature: const CallSignature(doubles: {0}),
    ).lower();
    final [(_, check)] = body.blocks.single.definitions;
    check as LessF64;
    expect((check.left, check.right, check.orEqual), (v(0), v(0), true));
  });

  test('an index test bounds the number that a constant divides', () {
    const b = BlockId.new;
    final body = MirFunction(
      (library: 'test', name: 'digits'),
      [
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
      ],
    ).lower();
    // One word holds the product, and a power of two divides it.
    expect(
      body.blocks[1].definitions
          .map((d) => d.$2)
          .where((op) => op is! ConstI64 && op is! CopyI64),
      [isA<MulI64>(), isA<UnsignedDivideI64>()],
    );
  });
}
