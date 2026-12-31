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

  test('a choice on a comparison being false tests the comparison', _negated);

  test('a branch on a byte being no zero tests the byte', _byte);

  test('results of integers and of doubles stay on their paths', _paths);

  test('a number that a loop carries is in both kinds of register', _carried);

  test('a choice between lanes stays a branch', _lanes);

  test('a carried choice can split a complete set of cases by bit', _cases);
}

/// A select takes a word, which is half of lanes.
void _lanes() {
  const b = BlockId.new, v = ValueId.new;
  for (final (arm, selects) in [(1, 0), (2, 0), (3, 1)]) {
    final f = MirFunction(Declaration(library: 'test', name: 'pick'), [
      BasicBlock(
        b(0),
        [v(0), v(1), v(2)],
        [(v(3), JoinedHalves(v(1), v(2))), (v(4), JoinedHalves(v(2), v(1)))],
        // Either both ways lead to the join, or one passes an empty block.
        Branch(v(0), Edge(b(2), [v(3), v(1)]), switch (arm) {
          1 => Edge(b(1)),
          2 => Edge(b(2), [v(4), v(1)]),
          _ => Edge(b(2), [v(3), v(2)]),
        }),
      ),
      if (arm == 1) BasicBlock(b(1), [], [], Jump(Edge(b(2), [v(4), v(1)]))),
      BasicBlock(
        b(2),
        [v(5), v(6)],
        [(v(7), HalfOf(v(5), 1)), (v(8), DoubleArithmetic(.add, v(7), v(6)))],
        Return(v(8)),
      ),
    ], signature: const CallSignature(doubles: {1, 2})).lower();
    expect(f.operations.values.whereType<SelectI64>(), hasLength(selects));
    expect(f.blocks.where((b) => b.end is Branch), hasLength(1 - selects));
  }
}

void _cases() {
  const b = BlockId.new, v = ValueId.new;
  List<int> masks(int mask, {bool shared = false}) {
    final f = MirFunction(Declaration(library: 'test', name: 'pick'), [
      BasicBlock(b(0), [v(0), v(1)], [], Jump(Edge(b(1), [v(0), v(1)]))),
      BasicBlock(b(1), [v(2), v(3)], [], Branch(v(2), Edge(b(2)), Edge(b(7)))),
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
      BasicBlock(b(6), [v(15), v(16)], [], Jump(Edge(b(1), [v(15), v(16)]))),
      BasicBlock(b(7), [], [], Return(v(3))),
    ]).lower();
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
}

void _exceptionalReturn() {
  const b = BlockId.new, v = ValueId.new;
  LirFunction choose(MirOp other, {bool leaf = false}) => MirFunction(
    Declaration(library: 'test', name: 'choose'),
    [
      BasicBlock(
        b(0),
        [v(0), v(1)],
        [
          if (!leaf)
            (
              v(4),
              StaticCall(Declaration(library: 'test', name: 'observe'), [v(0)]),
            ),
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
  final f = MirFunction(Declaration(library: 'test', name: 'clamp'), [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [(v(2), IntLess(v(0), v(1))), (v(3), IntMultiply(v(1), v(2)))],
      Return(v(3)),
    ),
  ]).lower();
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
  final f = MirFunction(Declaration(library: 'test', name: 'sum'), [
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
  ]).lower();
  return f.operations.values.any((op) => op is SelectI64);
}

ValueId _v(int index) => ValueId(index);

/// Two numbers in order, where one test chooses both.
void _negated() {
  final f = MirFunction(Declaration(library: 'test', name: 'ordered'), [
    BasicBlock(
      BlockId(0),
      [_v(0), _v(1)],
      [
        (_v(2), IntLess(_v(0), _v(1))),
        (_v(3), IntLiteral(0)),
        (_v(4), WordEquals(_v(2), _v(3))),
      ],
      Branch(
        _v(4),
        Edge(BlockId(1), [_v(1), _v(0)]),
        Edge(BlockId(1), [_v(0), _v(1)]),
      ),
    ),
    BasicBlock(
      BlockId(1),
      [_v(5), _v(6)],
      [(_v(7), IntSubtract(_v(5), _v(6)))],
      Return(_v(7)),
    ),
  ]).lower();
  final ops = f.blocks.expand((b) => b.definitions).map((d) => d.$2);
  expect(ops.whereType<EqualI64>(), isEmpty);
  expect(
    [for (final s in ops.whereType<SelectI64>()) (s.condition, s.ifTrue)],
    [(_v(2), _v(0)), (_v(2), _v(1))],
  );
}

/// `loadUint8(address) != 0` is false if the comparison with zero is true.
void _byte() {
  final f = MirFunction(Declaration(library: 'test', name: 'marked'), [
    BasicBlock(
      BlockId(0),
      [_v(0), _v(1)],
      [
        (_v(2), NullLiteral()),
        (_v(3), IntLiteral(0)),
        (_v(4), ReadSpan(_v(2), _v(0), _v(3), bytes: 1)),
        (_v(5), WordEquals(_v(4), _v(3))),
        (_v(6), WordEquals(_v(5), _v(3))),
      ],
      Branch(_v(6), Edge(BlockId(1)), Edge(BlockId(2))),
    ),
    BasicBlock(BlockId(1), [], [], Return(_v(0))),
    BasicBlock(BlockId(2), [], [
      (_v(7), StaticCall(Declaration(library: 'test', name: 'mark'), [_v(1)])),
    ], Return(_v(7))),
  ]).lower();
  final Branch(:condition, :yes) = f.blocks.first.end as Branch;
  final MapEntry(key: byte) = {
    for (final (id, op) in f.blocks.first.definitions)
      if (op is LoadWord) id: op,
  }.entries.single;
  expect((condition, yes.block), (byte, BlockId(1)));
}

/// Adds to a number as an integer or as a double in each trip.
void _carried() {
  final ops = MirFunction(Declaration(library: 'test', name: 'total'), [
    BasicBlock(
      BlockId(0),
      [_v(0), _v(1), _v(2)],
      [],
      Jump(Edge(BlockId(1), [_v(0), _v(1)])),
    ),
    BasicBlock(
      BlockId(1),
      [_v(3), _v(4)],
      [],
      Branch(_v(3), Edge(BlockId(2)), Edge(BlockId(5))),
    ),
    BasicBlock(BlockId(2), [], [
      (_v(5), StaticCall(Declaration(library: 'test', name: 'next'), [_v(3)])),
    ], Branch(_v(2), Edge(BlockId(3)), Edge(BlockId(4)))),
    BasicBlock(BlockId(3), [], [
      (_v(6), IntAdd(_v(4), _v(5))),
    ], Jump(Edge(BlockId(1), [_v(5), _v(6)]))),
    BasicBlock(BlockId(4), [], [
      (_v(7), DoubleArithmetic(.add, _v(4), _v(5))),
    ], Jump(Edge(BlockId(1), [_v(5), _v(7)]))),
    BasicBlock(BlockId(5), [], [], Return(_v(4))),
  ]).lower().operations;
  expect((ops[_v(6)] as AddI64).left, _v(4));
  expect((ops[_v(7)] as BinaryF64).left, isNot(_v(4)));
}

Edge _to(int block, ValueId argument) => Edge(BlockId(block), [argument]);

void _paths() {
  expect(_sums(IntAdd(_v(0), _v(1))).whereType<SelectI64>(), isEmpty);
  final doubles = _sums(DoubleArithmetic(.subtract, _v(0), _v(1)));
  expect(doubles.whereType<SelectI64>(), hasLength(1));
}

/// What a choice between [first] and a sum of doubles lowers to.
Iterable<WordOp> _sums(MirOp first) =>
    MirFunction(Declaration(library: 'test', name: 'sum'), [
      BasicBlock(
        BlockId(0),
        [_v(0), _v(1), _v(2)],
        [],
        Branch(_v(2), Edge(BlockId(1)), Edge(BlockId(2))),
      ),
      BasicBlock(BlockId(1), [], [(_v(3), first)], Jump(_to(3, _v(3)))),
      BasicBlock(BlockId(2), [], [
        (_v(4), DoubleArithmetic(.add, _v(0), _v(1))),
      ], Jump(_to(3, _v(4)))),
      BasicBlock(BlockId(3), [_v(5)], [], Return(_v(5))),
    ]).lower().blocks.expand((b) => b.definitions).map((d) => d.$2);
