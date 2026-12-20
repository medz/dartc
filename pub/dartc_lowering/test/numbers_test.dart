import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

void main() {
  const v = ValueId.new;

  Iterable<WordOp> lower(int mask, int divisor, NumericFunction fn) {
    final f = MirFunction(
      (library: 'test', name: 'interval'),
      [
        BasicBlock(
          const BlockId(0),
          [v(0)],
          [
            (v(1), IntLiteral(mask)),
            (v(2), IntAnd(v(0), v(1))),
            (v(3), IntLiteral(17)),
            (v(4), IntSubtract(v(2), v(3))),
            (v(5), IntToDouble(v(4))),
            (v(6), IntLiteral(divisor)),
            (v(7), NumericCall(fn, [v(5), v(6)])),
          ],
          Return(v(7)),
        ),
      ],
      signature: const CallSignature(returnsDouble: true),
    ).lower();
    return f.indexDefinitions().values;
  }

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
    final ops = body.indexDefinitions();
    final check = ops[v(1)] as UnsignedLessI64;
    final magnitude = ops[check.left] as AndI64;
    expect(magnitude.left, v(0));
    expect((ops[magnitude.right] as ConstI64).bits, 0x7fffffffffffffff);
    expect((ops[check.right] as ConstI64).bits, 0x7ff0000000000001);
  });

  test('dyadic residues keep their distinct sign rules', () {
    const divisor = 0x3ff4000000000000;
    final mod = lower(255, divisor, .modulo);
    final rem = lower(255, divisor, .remainder);
    for (final code in [mod, rem]) {
      expect(code.whereType<CallDirect>(), isEmpty);
      expect(code.whereType<SubProductI64>(), hasLength(1));
    }
    expect(rem.whereType<OrI64>(), hasLength(1));
    expect(mod.whereType<OrI64>(), isEmpty);
  });

  test('inexact inputs and unsafe scales retain the general operation', () {
    const half = 0x3fe0000000000000;
    const tiny = 0x3df0000000000000;
    for (final code in [
      lower(1 << 54, half, .modulo),
      lower(1 << 47, tiny, .remainder),
      lower(31, 0, .modulo),
    ]) {
      expect(code.whereType<CallDirect>(), hasLength(1));
    }
  });
}
