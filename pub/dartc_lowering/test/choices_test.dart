import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

void main() {
  test(
    'select an exceptional return without speculating a read',
    _exceptionalReturn,
  );

  test('a product with a comparison chooses between a word and zero', _product);

  test('a trip waits for no sum of doubles that it does not choose', () {
    expect(_choosesSum(carried: false), isTrue);
    expect(_choosesSum(carried: true), isFalse);
  });

  test('a carried choice can split a complete set of cases by bit', () {
    const b = BlockId.new, v = ValueId.new;
    List<int> masks(int mask, {bool shared = false}) {
      final f = MirFunction(
        (library: 'test', name: 'pick'),
        [
          BasicBlock(b(0), [v(0), v(1)], [], Jump(Edge(b(1), [v(0), v(1)]))),
          BasicBlock(
            b(1),
            [v(2), v(3)],
            [],
            Branch(v(2), Edge(b(2)), Edge(b(7))),
          ),
          BasicBlock(b(2), [], [
            (v(4), IntLiteral(mask)),
            (v(5), IntAnd(v(1), v(4))),
            (v(6), IntLiteral(4)),
            (v(7), WordEquals(v(5), v(6))),
          ], Branch(v(7), Edge(b(5), [v(1)]), Edge(b(3)))),
          BasicBlock(b(3), [], [
            (v(8), IntLiteral(0)),
            (v(9), WordEquals(v(5), v(8))),
          ], Branch(v(9), Edge(b(5), [shared ? v(5) : v(2)]), Edge(b(4)))),
          BasicBlock(b(4), [], [
            (v(10), IntLiteral(5)),
            (v(11), WordEquals(v(5), v(10))),
          ], Branch(v(11), Edge(b(5), [v(3)]), Edge(b(5), [v(6)]))),
          BasicBlock(
            b(5),
            [v(12)],
            [(v(13), IntLiteral(1)), (v(14), IntSubtract(v(2), v(13)))],
            Jump(Edge(b(6), [v(14), v(12)])),
          ),
          // The choice goes on through another join.
          BasicBlock(
            b(6),
            [v(15), v(16)],
            [],
            Jump(Edge(b(1), [v(15), v(16)])),
          ),
          BasicBlock(b(7), [], [], Return(v(3))),
        ],
      ).lower();
      final ops = f.operations;
      final made = [
        for (final b in f.blocks)
          for (final (_, op) in b.definitions) op,
      ];
      if (mask == 5 && !shared) {
        // Low bit clear gives 0 or 4. Low bit set gives 1 (default) or 5.
        final choices = made.whereType<SelectI64>();
        expect(choices.take(2).map((op) => (op.ifTrue, op.ifFalse)), [
          (v(2), v(1)),
          (v(6), v(3)),
        ]);
      }
      return [
        for (final and in made.whereType<AndI64>())
          (ops[and.right] as ConstI64).bits,
      ];
    }

    expect(masks(5), [4, 4, 1]);
    expect(masks(7), [7]);
    expect(masks(5, shared: true), [5]);
  });
}

void _exceptionalReturn() {
  const b = BlockId.new, v = ValueId.new;
  LirFunction choose(MirOp other, {bool leaf = false}) => MirFunction(
    (library: 'test', name: 'choose'),
    [
      BasicBlock(
        b(0),
        [v(0), v(1)],
        [
          if (!leaf)
            (v(4), StaticCall((library: 'test', name: 'observe'), [v(0)])),
        ],
        Branch(v(0), Edge(b(1)), Edge(b(2))),
      ),
      BasicBlock(b(1), [], [(v(2), IntLiteral(-1))], Return(v(2)), cold: true),
      BasicBlock(b(2), [], [(v(3), other)], Return(v(3))),
    ],
  ).lower();
  expect(
    choose(IntAdd(v(1), v(1))).blocks.single.definitions.last.$2,
    isA<SelectI64>(),
  );
  expect(choose(ReadCell(v(1), 0)).blocks, hasLength(3));
  expect(choose(IntAdd(v(1), v(1)), leaf: true).blocks, hasLength(3));
}

void _product() {
  const b = BlockId.new, v = ValueId.new;
  final f = MirFunction(
    (library: 'test', name: 'clamp'),
    [
      BasicBlock(
        b(0),
        [v(0), v(1)],
        [(v(2), IntLess(v(0), v(1))), (v(3), IntMultiply(v(1), v(2)))],
        Return(v(3)),
      ),
    ],
  ).lower();
  final ops = f.blocks.single.definitions.map((d) => d.$2);
  expect(ops, isNot(contains(isA<MulI64>())));
  expect(
    ops.whereType<SelectI64>().single,
    isA<SelectI64>()
        .having((s) => s.condition, 'condition', v(2))
        .having((s) => s.ifTrue, 'ifTrue', v(1)),
  );
}

/// Whether a loop computes both values that it chooses between, where one adds
/// two numbers. A [carried] one comes from the trip before.
bool _choosesSum({required bool carried}) {
  const b = BlockId.new, v = ValueId.new;
  final f = MirFunction(
    (library: 'test', name: 'sum'),
    [
      BasicBlock(b(0), [v(0), v(1)], [], Jump(Edge(b(1), [v(0), v(1)]))),
      BasicBlock(
        b(1),
        [v(2), v(3)],
        [
          (v(4), IntLiteral(1)),
          (v(5), IntSubtract(v(2), v(4))),
          (v(6), IntAnd(v(5), v(0))),
        ],
        Branch(v(2), Edge(b(2)), Edge(b(5))),
      ),
      BasicBlock(b(2), [], [], Branch(v(6), Edge(b(3)), Edge(b(4), [v(1)]))),
      BasicBlock(b(3), [], [
        (v(7), IntToDouble(v(5))),
        (v(8), DoubleArithmetic(.add, v(carried ? 3 : 1), v(7))),
      ], Jump(Edge(b(4), [v(8)]))),
      BasicBlock(b(4), [v(9)], [], Jump(Edge(b(1), [v(5), v(9)]))),
      BasicBlock(b(5), [], [], Return(v(3))),
    ],
  ).lower();
  return f.operations.values.any((op) => op is SelectI64);
}
