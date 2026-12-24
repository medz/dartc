import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _name = Declaration(library: 'test', name: 'walk');
const _step = Declaration(library: 'test', name: 'step');
const _next = Declaration(library: 'test', name: 'next');
const _pair = CallSignature(resultLanes: [.word, .word]);

/// What an iteration tells of its next element, whether there is one and the
/// element, is known on each way to the test of it.
void main() {
  const v = ValueId.new, b = BlockId.new;

  test('a way that decides a test goes straight to its arm', () {
    final f = MirFunction(_name, [
      BasicBlock(b(0), [v(0)], [], Jump(Edge(b(1), [v(0)]))),
      BasicBlock(
        b(1),
        [v(1)],
        [(v(2), IntLiteral(9)), (v(3), WordEquals(v(1), v(2)))],
        Branch(v(3), Edge(b(2)), Edge(b(3))),
      ),
      BasicBlock(b(2), [], [
        (v(4), IntLiteral(0)),
      ], Jump(Edge(b(4), [v(4), v(4)]))),
      BasicBlock(b(3), [], [
        (v(5), StaticCall(_step, [v(1)])),
        (v(6), IntLiteral(1)),
      ], Jump(Edge(b(4), [v(6), v(5)]))),
      // As the end of a function that was inlined, behind which its caller tests.
      BasicBlock(b(4), [v(7), v(8)], [], Jump(Edge(b(5), [v(7), v(8)]))),
      BasicBlock(b(5), [v(9), v(10)], [], Branch(v(9), Edge(b(6)), Edge(b(7)))),
      BasicBlock(b(6), [], [
        (v(11), StaticCall(_step, [v(10)])),
      ], Jump(Edge(b(1), [v(11)]))),
      BasicBlock(b(7), [], [], Return(v(1))),
    ]).optimize();
    expect(f.blocks.where((b) => b.end is Branch), hasLength(1));
  });

  test('ways that decide a test can come together before it', _together);

  test('ways that decide a test can share an arm with others', _sharedArm);

  test('a choice by a word that each way knows is made on the way', _choice);

  test('no way that knows its result makes it to test it', _madeResult);

  test('a place that was not found is not asked for again', _found);

  test('a loop does not ask for a state that each way to it knows', _states);

  test('the lanes of a body that moves go on as words', () {
    final callee = MirFunction(_next, [
      BasicBlock(b(0), [v(0)], [], Branch(v(0), Edge(b(1)), Edge(b(2)))),
      BasicBlock(b(1), [], [
        (v(1), ConstructRecord([v(0), v(0)])),
      ], Return(v(1))),
      BasicBlock(b(2), [], [
        (v(2), IntLiteral(7)),
        (v(3), ConstructRecord([v(0), v(2)])),
      ], Return(v(3))),
    ], signature: _pair);
    final caller = MirFunction(_name, [
      BasicBlock(
        b(0),
        [v(0)],
        [
          (v(1), StaticCall(_next, [v(0)], signature: _pair)),
          (v(2), ProjectRecord(v(1), 1)),
          (v(3), StaticCall(_step, [v(2)])),
        ],
        Return(v(3)),
      ),
    ]);
    final f = LeafInliner(
      {_name: caller, _next: callee},
      roots: {_name},
    ).inline(caller, maxValues: 100).optimize();
    expect(f.callees, [_step]);
  });
}

void _together() {
  const v = ValueId.new, b = BlockId.new;
  final f = MirFunction(_name, [
    BasicBlock(b(0), [v(0), v(1)], [], Branch(v(0), Edge(b(1)), Edge(b(2)))),
    BasicBlock(b(1), [], [
      (v(2), IntLiteral(0)),
      (v(3), IntLiteral(1)),
    ], Branch(v(1), Edge(b(3), [v(2)]), Edge(b(3), [v(3)]))),
    BasicBlock(b(2), [], [(v(4), IntLiteral(0))], Jump(Edge(b(4), [v(4)]))),
    BasicBlock(b(3), [v(5)], [], Jump(Edge(b(4), [v(5)]))),
    BasicBlock(b(4), [v(6)], [], Branch(v(6), Edge(b(5)), Edge(b(6)))),
    BasicBlock(b(5), [], [
      (v(7), StaticCall(_step, [v(1)])),
    ], Return(v(7))),
    BasicBlock(b(6), [], [], Return(v(1))),
  ]).optimize();
  expect(
    [
      for (final b in f.blocks)
        if (b.end case Branch(:final condition)) condition,
    ],
    [v(0), v(1)],
  );
}

void _sharedArm() {
  const v = ValueId.new, b = BlockId.new;
  // Only the last way still has to test. All leave through one block.
  final f = MirFunction(_name, [
    BasicBlock(b(0), [v(0), v(1)], [], Branch(v(0), Edge(b(1)), Edge(b(5)))),
    BasicBlock(b(1), [], [
      (v(2), StaticCall(_step, [v(1)])),
      (v(3), IntLiteral(0)),
    ], Branch(v(2), Edge(b(3), [v(3)]), Edge(b(2)))),
    BasicBlock(b(2), [], [
      (v(4), StaticCall(_step, [v(2)])),
    ], Jump(Edge(b(3), [v(4)]))),
    BasicBlock(b(3), [v(5)], [], Branch(v(5), Edge(b(4)), Edge(b(5)))),
    BasicBlock(b(4), [], [
      (v(6), StaticCall(_step, [v(1)])),
    ], Return(v(6))),
    BasicBlock(b(5), [], [], Return(v(1))),
  ]).optimize();
  final decided = f.blocks.singleWhere(
    (b) => b.end.edges.any((e) => e.block == BlockId(2)),
  );
  expect(decided.end.edges.map((e) => e.block), contains(b(5)));
}

/// As a call that was inlined in another, which tells whether it gave null.
void _madeResult() {
  const v = ValueId.new, b = BlockId.new;
  final f = MirFunction(_name, [
    BasicBlock(b(0), [v(0), v(1)], [], Branch(v(0), Edge(b(1)), Edge(b(4)))),
    BasicBlock(b(1), [], [], Branch(v(1), Edge(b(2)), Edge(b(3)))),
    BasicBlock(b(2), [], [
      (v(2), ConstantReference('found')),
    ], Jump(Edge(b(5), [v(2)]))),
    BasicBlock(b(3), [], [(v(3), NullLiteral())], Jump(Edge(b(5), [v(3)]))),
    BasicBlock(b(4), [], [
      (v(4), StaticCall(_step, [v(1)])),
    ], Jump(Edge(b(6), [v(4)]))),
    BasicBlock(
      b(5),
      [v(5)],
      [
        (v(6), IsNull(v(5))),
        (v(7), IntLiteral(0)),
        (v(8), WordEquals(v(6), v(7))),
      ],
      Jump(Edge(b(6), [v(8)])),
    ),
    BasicBlock(b(6), [v(9)], [], Branch(v(9), Edge(b(7)), Edge(b(8)))),
    BasicBlock(b(7), [], [(v(10), StaticCall(_next, []))], Return(v(10))),
    BasicBlock(b(8), [], [(v(11), IntLiteral(7))], Return(v(11))),
  ]).optimize();
  final made = f.blocks.expand((b) => b.definitions.map((d) => d.$2));
  expect(made.whereType<IsNull>(), isEmpty);
}

void _choice() {
  const v = ValueId.new, b = BlockId.new;
  // The read between the join and the choice serves both arms.
  final f = MirFunction(_name, [
    BasicBlock(
      b(0),
      [v(0), v(1), v(2)],
      [(v(3), IntLess(v(1), v(2)))],
      Branch(v(3), Edge(b(1)), Edge(b(2))),
    ),
    BasicBlock(b(1), [], [
      (v(4), StaticCall(_step, [v(1)])),
      (v(5), IntLiteral(1)),
    ], Jump(Edge(b(3), [v(5)]))),
    BasicBlock(b(2), [], [(v(6), IntLiteral(0))], Jump(Edge(b(3), [v(6)]))),
    BasicBlock(
      b(3),
      [v(7)],
      [(v(8), ReadField(v(0), 0))],
      Branch(v(7), Edge(b(4), [v(1)]), Edge(b(4), [v(2)])),
    ),
    BasicBlock(
      b(4),
      [v(9)],
      [
        (v(10), StaticCall(_next, [v(8), v(9)])),
      ],
      Return(v(10)),
    ),
  ], signature: const CallSignature(references: {0})).optimize();
  expect(f.blocks.where((b) => b.end is Branch), hasLength(1));
  final reads = f.blocks.expand((b) => b.definitions.map((d) => d.$2));
  expect(reads.whereType<ReadField>(), hasLength(1));
}

void _found() {
  const v = ValueId.new, b = BlockId.new;
  // Both the place and the count are read again behind the question.
  final f = MirFunction(_name, [
    BasicBlock(
      b(0),
      [v(0), v(1), v(2)],
      [(v(3), IntLess(v(1), v(2)))],
      Branch(v(3), Edge(b(1)), Edge(b(2))),
    ),
    BasicBlock(b(1), [], [
      (v(4), IntLiteral(-1)),
      (v(5), IntLiteral(0)),
    ], Jump(Edge(b(3), [v(4), v(5)]))),
    BasicBlock(b(2), [], [
      (v(6), StaticCall(_step, [v(1)])),
    ], Jump(Edge(b(3), [v(1), v(6)]))),
    BasicBlock(
      b(3),
      [v(7), v(8)],
      [
        (v(9), IntLiteral(1)),
        (v(10), IntAdd(v(8), v(9))),
        (v(11), IntLiteral(0)),
        (v(12), IntLess(v(7), v(11))),
      ],
      Branch(v(12), Edge(b(4)), Edge(b(5), [v(7)])),
    ),
    BasicBlock(b(4), [], [
      (v(13), StaticCall(_step, [v(2)])),
    ], Jump(Edge(b(5), [v(13)]))),
    BasicBlock(
      b(5),
      [v(14)],
      [
        (v(15), StaticCall(_next, [v(10), v(14)])),
      ],
      Return(v(15)),
    ),
  ], signature: const CallSignature(references: {0})).optimize();
  final ops = {
    for (final block in f.blocks)
      for (final (id, op) in block.definitions) id: op,
  };
  bool isAbsent(ValueId v) =>
      ops[v] is IntLiteral && (ops[v] as IntLiteral).value == -1;
  expect(ops.values.expand((op) => op.inputs).where(isAbsent), isEmpty);
  expect(f.blocks.expand((b) => b.end.inputs).where(isAbsent), isEmpty);
  expect(ops.values.whereType<IntAdd>(), hasLength(lessThan(2)));
}

void _states() {
  const v = ValueId.new, b = BlockId.new;
  // The states 0 and 1 take turns until a step tells to stop. Both count the
  // trip in the same block.
  final f = MirFunction(_name, [
    BasicBlock(
      b(0),
      [v(0)],
      [(v(1), IntLiteral(0))],
      Jump(Edge(b(1), [v(1), v(1)])),
    ),
    BasicBlock(
      b(1),
      [v(2), v(3)],
      [(v(4), IntLiteral(0)), (v(5), WordEquals(v(2), v(4)))],
      Branch(v(5), Edge(b(3)), Edge(b(2))),
    ),
    BasicBlock(b(2), [], [
      (v(6), IntLiteral(1)),
      (v(7), WordEquals(v(2), v(6))),
    ], Branch(v(7), Edge(b(4)), Edge(b(6)))),
    BasicBlock(b(3), [], [
      (v(8), StaticCall(_step, [v(3)])),
      (v(9), IntLiteral(1)),
    ], Jump(Edge(b(5), [v(9)]))),
    BasicBlock(b(4), [], [
      (v(10), StaticCall(_next, [v(3)])),
      (v(11), IntLiteral(0)),
      (v(12), IntLiteral(2)),
    ], Branch(v(10), Edge(b(5), [v(11)]), Edge(b(5), [v(12)]))),
    BasicBlock(
      b(5),
      [v(13)],
      [(v(14), IntLiteral(1)), (v(15), IntAdd(v(3), v(14)))],
      Jump(Edge(b(1), [v(13), v(15)])),
    ),
    BasicBlock(b(6), [], [], Return(v(3))),
  ]).optimize().settleLoops();
  // What is left to ask is the result of the call.
  final ends = [for (final block in f.blocks) block.end];
  expect(ends.whereType<Branch>(), hasLength(1));
  expect(f.dominators.isReducible, isTrue);
}
