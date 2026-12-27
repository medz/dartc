import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _name = Declaration(library: 'test', name: 'numbers');
const _call = Declaration(library: 'test', name: 'other');
const _reference = CallSignature(returnsReference: true);

void main() {
  test('a small number costs a body only as an operand in a register', _small);

  test('literals decide a sum, a comparison and its branch', () {
    final f = MirFunction(_name, [
      BasicBlock(
        b(0),
        [v(0)],
        [
          (v(1), IntLiteral(40)),
          (v(2), IntLiteral(2)),
          (v(3), IntAdd(v(0), v(1))),
          (v(4), IntAdd(v(3), v(2))),
          (v(5), IntLess(v(2), v(1))),
        ],
        Branch(v(5), Edge(b(1)), Edge(b(2))),
      ),
      BasicBlock(b(1), [], [], Return(v(4))),
      BasicBlock(b(2), [], [(v(6), StaticCall(_call, const []))], Return(v(6))),
    ]).optimize();
    final [(_, literal), (_, sum)] = f.blocks.single.definitions;
    expect((literal as IntLiteral).value, 42);
    expect((sum as IntAdd).left, v(0));
  });

  test('values take new numbers without gaps', () {
    MirFunction sum(int second) => MirFunction(_name, [
      BasicBlock(
        b(0),
        [v(0)],
        [(v(second), IntAdd(v(0), v(0)))],
        Jump(Edge(b(1), [v(second)])),
      ),
      BasicBlock(b(1), [v(second + 1)], [], Return(v(second + 1))),
    ]);
    final [first, last] = numberValues(sum(40)).blocks;
    final [(result, op)] = first.definitions;
    expect((result, (op as IntAdd).left), (v(1), v(0)));
    expect(first.end.edges.single.arguments, [v(1)]);
    expect([...last.parameters, ...last.end.inputs], [v(2), v(2)]);
    final dense = sum(1);
    expect(numberValues(dense), same(dense));
  });

  _singles();
  _facts();

  test('only the same operation gives the same word', () {
    for (final (second, results) in [
      (FloatArithmetic.subtract, 2),
      (FloatArithmetic.add, 1),
    ]) {
      final f = MirFunction(
        _name,
        [
          BasicBlock(
            b(0),
            [v(0), v(1)],
            [
              (v(2), DoubleArithmetic(.add, v(0), v(1))),
              (v(3), DoubleArithmetic(second, v(0), v(1))),
              (v(4), DoubleArithmetic(.multiply, v(2), v(3))),
            ],
            Return(v(4)),
          ),
        ],
        signature: const CallSignature(doubles: {0, 1}, returnsDouble: true),
      ).optimize();
      expect(f.blocks.single.definitions, hasLength(results + 1));
    }
  });

  test('a test holds on the paths it chose and only there', _held);
}

void _held() {
  // The test is repeated on the path of the first, where both of its paths
  // have met, or where one meets them that never made it, by the same edge. A
  // test against the number of a value's name is another one.
  for (final (inside, other, number, branches) in [
    (true, false, false, 1),
    (false, false, false, 1),
    (false, true, false, 3),
    (false, false, true, 2),
  ]) {
    final met = Edge(b(3));
    final f = MirFunction(_name, [
      BasicBlock(
        b(0),
        [v(0), v(1), v(5)],
        [],
        other ? Branch(v(5), Edge(b(1)), met) : Jump(Edge(b(1))),
      ),
      BasicBlock(b(1), [], [
        (v(2), IntLess(v(0), v(1))),
      ], Branch(v(2), Edge(b(2)), Edge(b(inside ? 4 : 3)))),
      BasicBlock(b(2), [], [(v(3), StaticCall(_call, const []))], Jump(met)),
      BasicBlock(b(3), [], [
        (v(6), IntLiteral(1)),
        (v(4), IntLess(v(0), v(number ? 6 : 1))),
      ], Branch(v(4), Edge(b(5)), Edge(b(4)))),
      BasicBlock(b(4), [], [], Return(v(1))),
      BasicBlock(b(5), [], [], Return(v(0))),
    ]).optimize();
    expect(f.blocks.where((b) => b.end is Branch), hasLength(branches));
    if (other) expect(f.incoming[b(3)], hasLength(1));
  }
}

void _small() {
  expect(_callsOf(IntAdd.new), 0);
  expect(_callsOf(IntAnd.new), 0);
  expect(_callsOf(IntMultiply.new), 2);
  // A mask of 32 bits is part of its instruction too, and others are not.
  expect(_callsOf(IntAnd.new, 0xffffffff), 0);
  expect(_callsOf(IntAnd.new, 0xfffffffff), 2);
}

/// How many of two calls to [_call] stay in a function with a third call, if the
/// body of [_call] applies [op] with [number] or a small one three times.
int _callsOf(MirOp Function(ValueId, ValueId) op, [int? number]) {
  final callee = MirFunction(_call, [
    BasicBlock(
      b(0),
      [v(0)],
      [
        for (var i = 0; i < 3; i++) ...[
          (v(2 * i + 1), IntLiteral(number ?? i + 3)),
          (v(2 * i + 2), op(v(2 * i), v(2 * i + 1))),
        ],
      ],
      Return(v(6)),
    ),
  ]);
  final caller = MirFunction(_name, [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [
        (v(2), StaticCall(_call, [v(0)])),
        (v(3), StaticCall(_call, [v(1)])),
        (
          v(4),
          StaticCall(const Declaration(library: 'test', name: 'third'), [v(0)]),
        ),
        (v(5), IntAdd(v(2), v(3))),
      ],
      Return(v(5)),
    ),
  ]);
  return LeafInliner({_call: callee, _name: caller})
      .inline(caller, maxValues: 100)
      .blocks
      .expand((b) => b.definitions)
      .where((d) => d.$2.callees.contains(_call))
      .length;
}

ValueId v(int i) => ValueId(i);
BlockId b(int i) => BlockId(i);

void _distance() {
  final f = MirFunction(_name, [
    BasicBlock(
      b(0),
      [v(0)],
      [
        (v(1), IntLiteral(1)),
        (v(2), IntSubtract(v(0), v(1))),
        (v(3), IntAdd(v(2), v(1))),
        (v(4), IntSubtract(v(3), v(2))),
      ],
      Return(v(4)),
    ),
  ]).optimize();
  expect(
    f.blocks.single.definitions.single.$2,
    isA<IntLiteral>().having((o) => o.value, 'value', 1),
  );
}

/// Two ways to compare, where one also asks what always holds.
void _bits() {
  final f = MirFunction(_name, [
    BasicBlock(
      b(0),
      [v(0), v(1), v(2)],
      [],
      Branch(v(2), Edge(b(1)), Edge(b(2))),
    ),
    BasicBlock(b(1), [], [
      (v(3), WordEquals(v(0), v(1))),
    ], Jump(Edge(b(3), [v(3)]))),
    BasicBlock(b(2), [], [
      (v(4), WordEquals(v(0), v(1))),
      (v(5), IntLiteral(1)),
      (v(6), IntAnd(v(4), v(5))),
    ], Jump(Edge(b(3), [v(6)]))),
    BasicBlock(b(3), [v(7)], [], Return(v(7))),
  ]).optimize();
  expect(f.blocks.single.definitions.single.$2, isA<WordEquals>());
}

void _null() {
  final f = MirFunction(_name, [
    BasicBlock(
      b(0),
      [v(0)],
      [(v(1), StringLiteral('a')), (v(2), IsNull(v(1)))],
      Branch(v(2), Edge(b(1)), Edge(b(2))),
    ),
    BasicBlock(b(1), [], [], Return(v(1))),
    BasicBlock(b(2), [], [], Branch(v(0), Edge(b(3)), Edge(b(4)))),
    BasicBlock(b(3), [], [], Jump(Edge(b(5)))),
    BasicBlock(b(4), [], [], Jump(Edge(b(5)))),
    BasicBlock(b(5), [], [(v(3), StaticCall(_call, const []))], Return(v(3))),
  ]).optimize();
  expect(f.blocks, hasLength(1));
}

void _tags() {
  const tags = (
    none: 0,
    boolean: 1,
    integer: 2,
    floating: 3,
    narrow: 4,
    wide: 5,
  );
  // The second test is on the path where the first held, or where it did not.
  MirFunction tested(int second, {required bool held}) => MirFunction(_name, [
    BasicBlock(b(0), [v(0)], [], Branch(v(0), Edge(b(1)), Edge(b(4)))),
    BasicBlock(b(1), [], [
      (v(1), ValueTag(v(0), tags)),
      (v(2), IntLiteral(3)),
      (v(3), WordEquals(v(1), v(2))),
    ], Branch(v(3), Edge(b(held ? 2 : 4)), Edge(b(held ? 4 : 2)))),
    BasicBlock(b(2), [], [
      (v(4), ValueTag(v(0), tags)),
      (v(5), IntLiteral(second)),
      (v(6), WordEquals(v(4), v(5))),
    ], Branch(v(6), Edge(b(3)), Edge(b(5)))),
    BasicBlock(b(3), [], [(v(7), StaticCall(_call, const []))], Return(v(7))),
    BasicBlock(b(4), [], [], Return(v(0))),
    BasicBlock(b(5), [], [], Return(v(1))),
  ], signature: const CallSignature(references: {0})).optimize();
  for (final (second, held, branches) in [
    (3, true, 2),
    (4, true, 2),
    (3, false, 2),
    (4, false, 3),
  ]) {
    final f = tested(second, held: held);
    final read = f.blocks.expand((b) => b.definitions).map((d) => d.$2);
    expect(read.whereType<ValueTag>().single.present, isTrue);
    expect(f.blocks.where((b) => b.end is Branch), hasLength(branches));
  }
}

void _groups() {
  final f = MirFunction(_name, [
    BasicBlock(
      b(0),
      [v(0), v(1), v(2)],
      [],
      Branch(v(0), Edge(b(1)), Edge(b(2), [v(0)])),
    ),
    BasicBlock(b(1), [], [], Jump(Edge(b(2), [v(1)]))),
    BasicBlock(b(2), [v(3)], [], Jump(Edge(b(3), [v(2), v(3)]))),
    BasicBlock(
      b(3),
      [v(4), v(5)],
      [(v(6), IntSubtract(v(4), v(5)))],
      Return(v(6)),
    ),
  ]).optimize();
  final sum = f.blocks.expand((b) => b.definitions).single.$2 as IntSubtract;
  expect(sum.left, v(2));
  expect(sum.right, isNot(v(2)));
}

void _doubles() {
  int? result(FloatArithmetic operation, int left, int right) {
    final f = MirFunction(_name, [
      BasicBlock(b(0), [], [
        (v(0), IntLiteral(left)),
        (v(1), IntLiteral(right)),
        (v(2), IntToDouble(v(0))),
        (v(3), IntToDouble(v(1))),
        (v(4), DoubleArithmetic(operation, v(2), v(3))),
      ], Return(v(4))),
    ], signature: const CallSignature(returnsDouble: true)).optimize();
    final (_, op) = f.blocks.single.definitions.last;
    return op is IntLiteral ? op.value : null;
  }

  expect(result(.divide, 1, 4), 0x3fd0000000000000);
  expect(result(.multiply, 0, -1), -0x8000000000000000);
  expect(result(.divide, 0, 0), isNull);
}

void _singles() {
  test('singles stay singles where doubles are only between', () {
    for (final (index, result) in [(0, IntOr), (1, IntLiteral)]) {
      final f = MirFunction(_name, [
        BasicBlock(
          b(0),
          [v(0), v(1)],
          [
            for (final i in [0, 1]) ...[
              (v(i + 2), ReadSpan(v(i), v(i), v(i), bytes: 4)),
              (v(i + 4), SingleToDouble(v(i + 2))),
            ],
            (v(6), JoinedHalves(v(4), v(5))),
            (v(7), SinglesOf(v(6))),
            (v(8), HalfOf(v(7), index)),
          ],
          Return(v(8)),
        ),
      ]).optimize();
      final ops = f.operations;
      expect(ops[(f.blocks.single.end as Return).value].runtimeType, result);
      expect(
        f.blocks.single.definitions.map((d) => d.$2),
        isNot(contains(isA<SinglesOf>())),
      );
    }
  });

  test('a single that was a double in between keeps its low half', () {
    for (final (signed, masks) in [(false, 0), (true, 1)]) {
      final f = MirFunction(_name, [
        BasicBlock(
          b(0),
          [v(0)],
          [
            (v(1), ReadSpan(v(0), v(0), v(0), bytes: 4, signed: signed)),
            (v(2), SingleToDouble(v(1))),
            (v(3), DoubleToSingle(v(2))),
          ],
          Return(v(3)),
        ),
      ]).optimize();
      final ops = f.blocks.single.definitions.map((d) => d.$2);
      expect(ops.whereType<IntAnd>(), hasLength(masks));
      expect(ops, isNot(contains(isA<DoubleToSingle>())));
    }
  });
}

void _facts() {
  test('doubles are computed, except a NaN', _doubles);
  test('a literal is not null, and a branch to one place is a jump', _null);
  test('a literal that every way into a join makes is known there', _joined);
  test(
    'a parameter is not the value that has the number of its group',
    _groups,
  );
  test('the class of a value is read once and decides later tests', _tags);
  test('the class of a new object decides a range of tags', _made);
  test('the distance of two words from a third is known', _distance);
  test('a comparison and one is the comparison', _bits);
}

void _joined() {
  final f = MirFunction(_name, [
    BasicBlock(b(0), [v(0)], [], Branch(v(0), Edge(b(1)), Edge(b(2)))),
    BasicBlock(b(1), [], [
      (v(1), StaticCall(_call, const [])),
      (v(2), IntLiteral(1)),
    ], Jump(Edge(b(3), [v(1), v(2)]))),
    BasicBlock(b(2), [], [
      (v(3), IntLiteral(1)),
    ], Jump(Edge(b(3), [v(0), v(3)]))),
    BasicBlock(b(3), [v(4), v(5)], [], Branch(v(5), Edge(b(4)), Edge(b(5)))),
    BasicBlock(b(4), [], [], Return(v(4))),
    BasicBlock(b(5), [], [], Return(v(0))),
  ]).optimize();
  final branches = f.blocks.map((b) => b.end).whereType<Branch>();
  expect(branches.single.condition, v(0));
}

void _made() {
  final f = MirFunction(_name, [
    BasicBlock(b(0), [], [
      (v(0), NewInstance(7, 0, storage: .heap)),
      (v(1), ClassTag(v(0))),
      (v(2), IntLiteral(9)),
      (v(3), IntLess(v(1), v(2))),
    ], Branch(v(3), Edge(b(1)), Edge(b(2)))),
    BasicBlock(b(1), [], [], Return(v(0))),
    BasicBlock(b(2), [], [
      (v(4), StaticCall(_call, const [], signature: _reference)),
    ], Return(v(4))),
  ], signature: _reference).optimize();
  expect(f.blocks.single.definitions.single.$2, isA<NewInstance>());
}
