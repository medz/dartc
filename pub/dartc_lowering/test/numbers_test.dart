import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

void main() {
  test('double self-comparison tests only for NaN', () {
    const v = ValueId.new;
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
    final ops = body.indexDefinitions();
    final check = ops[v(1)] as UnsignedLessI64;
    final magnitude = ops[check.left] as AndI64;
    expect(magnitude.left, v(0));
    expect((ops[magnitude.right] as ConstI64).bits, 0x7fffffffffffffff);
    expect((ops[check.right] as ConstI64).bits, 0x7ff0000000000001);
  });
}
