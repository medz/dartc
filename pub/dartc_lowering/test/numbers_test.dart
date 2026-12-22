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
}
