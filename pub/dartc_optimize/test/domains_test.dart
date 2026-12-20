import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

void main() {
  test('a numeric domain can replace only an unshared result', () {
    const v = ValueId.new;
    const read = (library: 'test', name: 'read');
    const save = (library: 'test', name: 'save');
    Map<ValueId, MirOp> program({bool bounded = false, bool shared = false}) =>
        MirFunction(
          (library: 'test', name: 'check'),
          [
            BasicBlock(BlockId(0), [], [
              (
                v(0),
                StaticCall(
                  read,
                  [],
                  signature: const CallSignature(returnsDouble: true),
                ),
              ),
              if (bounded) (v(1), NumericCall(.arcTangent, [v(0)])),
              (v(2), NumericCall(.cosine, [bounded ? v(1) : v(0)])),
              (v(3), DoubleSqrt(v(2))),
              if (shared)
                (
                  v(4),
                  StaticCall(save, [
                    v(3),
                  ], signature: const CallSignature(doubles: {0})),
                ),
              (v(5), DoubleEquals(v(3), v(3))),
            ], Return(v(5))),
          ],
        ).optimize().indexDefinitions();

    // An unrestricted cosine can be negative in infinitely many intervals.
    final unknown = program();
    expect(unknown[v(2)], isA<NumericCall>());
    expect(unknown.values.whereType<DoubleSqrt>(), isEmpty);
    final bounded = program(bounded: true);
    expect(bounded.values.whereType<StaticCall>().single.target, read);
    expect(
      bounded.values.whereType<NumericCall>().single.function,
      NumericFunction.arcTangent,
    );
    expect(bounded[v(5)], isA<IntLess>());
    final shared = program(bounded: true, shared: true);
    expect(shared[v(3)], isA<DoubleSqrt>());
    expect(shared[v(5)], isA<DoubleEquals>());
  });
}
