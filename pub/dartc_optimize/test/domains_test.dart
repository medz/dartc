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

  test('the power threshold requires a nonnegative base and exponent ≥ 1', () {
    expect(_powerCalls(), isEmpty);
    // A negative base may have a non-integral exponent. Even for
    // a positive base a tiny exponent can round the result to 1.
    expect(_powerCalls(positive: false), contains(NumericFunction.power));
    expect(_powerCalls(grows: false), contains(NumericFunction.power));
  });

  test('only separated angles can discard the horizontal magnitude', () {
    final fixed = _angle(integer: true);
    expect(_calls(fixed), [NumericFunction.sine]);
    // The conversion can vanish but the evaluation of its input cannot.
    expect(fixed.values.whereType<StaticCall>().single.target.name, 'read');
    final free = _angle(integer: false);
    expect(_calls(free), [
      NumericFunction.sine,
      NumericFunction.cosine,
      NumericFunction.arcCosine,
    ]);
  });

  test('an angle with horizontal -0 may point left', () {
    expect(_keepsAngle(0), isFalse);
    expect(_keepsAngle(0x8000000000000000), isTrue);
    // At four, two subnormal units can also round to zero.
    expect(_keepsAngle(0x400fffffffffffff), isFalse);
    expect(_keepsAngle(0x4010000000000000), isTrue);
  });
}

List<NumericFunction> _powerCalls({bool positive = true, bool grows = true}) {
  const v = ValueId.new;
  final body = MirFunction(
    (library: 'test', name: 'level'),
    [
      BasicBlock(
        BlockId(0),
        [v(0), v(1)],
        [
          if (positive) (v(2), DoubleSqrt(v(0))),
          if (grows) (v(3), DoubleSqrt(v(1))),
          (v(4), NumericCall(.exponential, [grows ? v(3) : v(1)])),
          (v(5), NumericCall(.power, [positive ? v(2) : v(0), v(4)])),
          (v(6), NumericCall(.logarithm, [v(5)])),
          (v(7), DoubleSqrt(v(6))),
          (v(8), DoubleEquals(v(7), v(7))),
        ],
        Return(v(8)),
      ),
    ],
    signature: const CallSignature(doubles: {0, 1}),
  );

  return _calls(body.optimize().indexDefinitions());
}

List<NumericFunction> _calls(Map<ValueId, MirOp> definitions) => [
  for (final call in definitions.values.whereType<NumericCall>()) call.function,
];

bool _keepsAngle(int axis) {
  const v = ValueId.new;
  final body = MirFunction(
    (library: 'test', name: 'direction'),
    [
      BasicBlock(
        BlockId(0),
        [v(0)],
        [
          (v(1), IntLiteral(axis)),
          (v(2), NumericCall(.arcTangent2, [v(0), v(1)])),
          (v(3), DoubleSqrt(v(2))),
          (v(4), DoubleEquals(v(3), v(3))),
        ],
        Return(v(4)),
      ),
    ],
    signature: const CallSignature(doubles: {0}),
  );
  return body.optimize().indexDefinitions()[v(2)] is NumericCall;
}

Map<ValueId, MirOp> _angle({required bool integer}) {
  const v = ValueId.new;
  return MirFunction(
    (library: 'test', name: 'angle'),
    [
      BasicBlock(
        BlockId(0),
        [v(0)],
        [
          if (integer) (v(1), IntToDouble(v(0))),
          (v(2), NumericCall(.sine, [integer ? v(1) : v(0)])),
          (v(3), StaticCall((library: 'test', name: 'read'), [])),
          (v(4), IntToDouble(v(3))),
          (v(5), NumericCall(.cosine, [v(4)])),
          (v(6), NumericCall(.arcCosine, [v(5)])),
          (v(7), NumericCall(.arcTangent2, [v(2), v(6)])),
          (v(8), DoubleSqrt(v(7))),
          (v(9), DoubleEquals(v(8), v(8))),
        ],
        Return(v(9)),
      ),
    ],
    signature: CallSignature(doubles: {if (!integer) 0}),
  ).optimize().indexDefinitions();
}
