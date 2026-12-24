import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _sum = Declaration(library: 'test', name: 'sum');

void main() {
  test('code after a chained loop reads the chain', _chainExit);
  test('a header with an effect keeps its loop', _effectfulHeader);
  test('a loop whose test is read later keeps it', _testReadLater);
  test('counters that move together are one', () => _counters(1, 1));
  test('counters with different steps stay apart', () => _counters(2, 2));
  test('an index that is a product is stepped', _products);
  test('a loop reads a fixed field once, behind its first test', _testAhead);
  test('a loop chooses once what no trip changes', _fixedChoice);
  test('a loop that moves elements out of the way moves all at once', _shifts);
  test('the last of two calls to itself becomes a loop', _lastCall);
}

/// `f(n) => n < 2 ? n : f(n - 1) + f(n - 2)`, which threads could divide.
void _lastCall() {
  const v = ValueId.new, b = BlockId.new;
  final f = MirFunction(_sum, [
    BasicBlock(
      b(0),
      [v(0)],
      [(v(1), IntLiteral(2)), (v(2), IntLess(v(0), v(1)))],
      Branch(v(2), Edge(b(1)), Edge(b(2))),
    ),
    BasicBlock(b(1), [], [], Return(v(0))),
    BasicBlock(b(2), [], [
      (v(3), IntLiteral(-1)),
      (v(4), IntAdd(v(0), v(3))),
      (v(5), StaticCall(_sum, [v(4)])),
      (v(6), IntLiteral(-2)),
      (v(7), IntAdd(v(0), v(6))),
      (v(8), StaticCall(_sum, [v(7)])),
      (v(9), IntAdd(v(5), v(8))),
    ], Return(v(9))),
  ]).optimize();
  int calls(MirFunction f) =>
      f.operations.values.whereType<StaticCall>().length;
  expect((calls(f), calls(f.settleLoops())), (2, 1));
}

/// `for (i = 0; i < n; i++) list[i * n] = n * m;` multiplies once.
void _products() {
  const v = ValueId.new, b = BlockId.new;
  final optimized = MirFunction(_sum, [
    BasicBlock(
      b(0),
      [v(0), v(1), v(2)],
      [(v(3), IntLiteral(0))],
      Jump(Edge(b(1), [v(3)])),
    ),
    BasicBlock(
      b(1),
      [v(4)],
      [(v(5), IntLess(v(4), v(0)))],
      Branch(v(5), Edge(b(2)), Edge(b(3))),
    ),
    BasicBlock(b(2), [], [
      (v(6), IntMultiply(v(4), v(0))),
      (v(7), IntMultiply(v(0), v(1))),
      (v(8), WriteElement(v(2), v(6), v(7), reference: false)),
      (v(9), IntLiteral(1)),
      (v(10), IntAdd(v(4), v(9))),
    ], Jump(Edge(b(1), [v(10)]))),
    BasicBlock(b(3), [], [], Return(v(4))),
  ], signature: const CallSignature(references: {2})).settleLoops();
  Iterable<IntMultiply> products(Iterable<BlockId> ids) => ids
      .expand((id) => optimized.blockTable[id]!.definitions)
      .map((d) => d.$2)
      .whereType();
  final loop = Dominators(optimized.blocks).loops.values.single;
  expect(products(loop), isEmpty);
  expect(products(optimized.blocks.map((b) => b.id)), hasLength(1));
}

/// `for (i = 0, j = 0; i < n; i++, j += step) read(j); return j;`
void _counters(int step, int kept) {
  const v = ValueId.new, b = BlockId.new;
  final optimized = MirFunction(_sum, [
    BasicBlock(
      b(0),
      [v(0)],
      [(v(1), IntLiteral(0)), (v(2), IntLiteral(1)), (v(3), IntLiteral(step))],
      Jump(Edge(b(1), [v(1), v(1)])),
    ),
    BasicBlock(
      b(1),
      [v(4), v(5)],
      [(v(6), IntLess(v(4), v(0)))],
      Branch(v(6), Edge(b(2)), Edge(b(3))),
    ),
    BasicBlock(b(2), [], [
      (v(7), StaticCall(Declaration(library: 'test', name: 'read'), [v(5)])),
      (v(8), IntAdd(v(4), v(2))),
      (v(9), IntAdd(v(5), v(3))),
    ], Jump(Edge(b(1), [v(8), v(9)]))),
    BasicBlock(b(3), [], [], Return(v(5))),
  ]).optimize();
  expect(
    Dominators(optimized.blocks).loops.keys.map(
      (header) =>
          optimized.blocks.singleWhere((b) => b.id == header).parameters.length,
    ),
    [kept],
  );
}

/// `for (var i = 1; i <= n; i++) head = Node(i, head); return head;`
/// The return reads the header's value directly, not through the exit.
void _chainExit() {
  final optimized = _chainLoop().optimize();
  final blocks = {for (final b in optimized.blocks) b.id: b};
  final chained = optimized.blocks.singleWhere(
    (b) => b.definitions.any((d) => d.$2 is NewChain),
  );
  final made = chained.definitions.singleWhere((d) => d.$2 is NewChain).$1;
  final Jump(:edge) = chained.end as Jump;
  final join = blocks[edge.block]!;
  final returned = optimized.blocks
      .map((b) => b.end)
      .whereType<Return>()
      .single
      .value;
  expect(edge.arguments, [made]);
  expect(join.parameters, [returned]);
  // Only the entry reaches the header, which tests the entry's values.
  final chain = chained.definitions.single.$2 as NewChain;
  expect(chain.nonEmpty, isTrue);
  final header = optimized.blocks.singleWhere(
    (b) => b.end.edges.any((e) => e.block == chained.id),
  );
  expect(header, same(optimized.blocks.first));
}

/// The loop of [_chainExit], with [effect] at the start of its header.
MirFunction _chainLoop([(ValueId, MirOp)? effect, ValueId? result]) {
  const v = ValueId.new, b = BlockId.new;
  return MirFunction(_sum, [
    BasicBlock(
      b(0),
      [v(0)],
      [(v(1), IntLiteral(1)), (v(2), NullLiteral())],
      Jump(Edge(b(1), [v(1), v(2)])),
    ),
    BasicBlock(
      b(1),
      [v(3), v(4)],
      [
        ?effect,
        (v(5), IntLess(v(0), v(3))),
        (v(6), IntLiteral(0)),
        (v(7), WordEquals(v(5), v(6))),
      ],
      Branch(v(7), Edge(b(2)), Edge(b(3))),
    ),
    BasicBlock(b(2), [], [
      (v(8), NewInstance(5, 2, storage: .heap)),
      (v(9), WriteField(v(8), 0, v(3))),
      (v(10), WriteField(v(8), 1, v(4), reference: true)),
      (v(11), IntLiteral(1)),
      (v(12), IntAdd(v(3), v(11))),
    ], Jump(Edge(b(1), [v(12), v(8)]))),
    BasicBlock(b(3), [], [], Return(result ?? v(4))),
  ], signature: CallSignature(returnsReference: result == null));
}

/// The header runs once per condition test, so its effect cannot collapse
/// into one chain.
void _effectfulHeader() {
  const v = ValueId.new;
  final word = (
    getter: Declaration(library: 'test', name: 'count'),
    lane: 0,
    traced: false,
  );
  final optimized = _chainLoop((v(13), WriteBinding(word, v(3)))).optimize();
  final ops = [
    for (final b in optimized.blocks) ...b.definitions.map((d) => d.$2),
  ];
  expect(ops.whereType<NewChain>(), isEmpty);
  expect(ops.whereType<WriteBinding>(), hasLength(1));
}

/// Returning the header's last test reads a value the chain never computes.
void _testReadLater() {
  const v = ValueId.new;
  final optimized = _chainLoop(null, v(7)).optimize();
  final ops = [
    for (final b in optimized.blocks) ...b.definitions.map((d) => d.$2),
  ];
  expect(ops.whereType<NewChain>(), isEmpty);
}

/// `for (i = 0; i < n; i++) object.storage[i] = n;`
void _testAhead() {
  const v = ValueId.new, b = BlockId.new;
  final optimized = MirFunction(_sum, [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [(v(2), IntLiteral(0))],
      Jump(Edge(b(1), [v(2)])),
    ),
    BasicBlock(
      b(1),
      [v(3)],
      [(v(4), IntLess(v(3), v(0)))],
      Branch(v(4), Edge(b(2)), Edge(b(3))),
    ),
    BasicBlock(b(2), [], [
      (v(5), ReadField(v(1), 1, reference: true, size: 2)),
      (v(6), WriteElement(v(5), v(3), v(0), reference: false)),
      (v(7), IntLiteral(1)),
      (v(8), IntAdd(v(3), v(7))),
    ], Jump(Edge(b(1), [v(8)]))),
    BasicBlock(b(3), [], [], Return(v(0))),
  ], signature: const CallSignature(references: {1})).settleLoops();
  final reads = {
    for (final block in optimized.blocks)
      if (block.definitions.any((d) => d.$2 is ReadField)) block.id,
  };
  final loop = Dominators(optimized.blocks).loops.values.single;
  expect(reads, hasLength(1));
  expect(loop, isNot(contains(reads.single)));
  // The block that enters it all still reads nothing.
  expect(reads.single, isNot(b(0)));
}

/// `for (i = 0; i < n; i++) sum += a < 5 ? list[i] * 2 : list[i] * 3;`, where
/// each arm reads the element.
void _fixedChoice() {
  const v = ValueId.new, b = BlockId.new;
  BasicBlock<MirOp> arm(int id, int first, int by) => BasicBlock(b(id), [], [
    (v(first), ReadElement(v(2), v(4), reference: false)),
    (v(first + 1), IntLiteral(by)),
  ], Jump(Edge(b(5), [v(first), v(first + 1)])));
  final optimized = MirFunction(_sum, [
    BasicBlock(
      b(0),
      [v(0), v(1), v(2)],
      [(v(3), IntLiteral(0))],
      Jump(Edge(b(1), [v(3), v(3)])),
    ),
    BasicBlock(
      b(1),
      [v(4), v(5)],
      [(v(6), IntLess(v(4), v(0)))],
      Branch(v(6), Edge(b(2)), Edge(b(6))),
    ),
    BasicBlock(b(2), [], [
      (v(7), IntLiteral(5)),
      (v(8), IntLess(v(1), v(7))),
    ], Branch(v(8), Edge(b(3)), Edge(b(4)))),
    arm(3, 9, 2),
    arm(4, 11, 3),
    BasicBlock(
      b(5),
      [v(13), v(14)],
      [
        (v(15), IntMultiply(v(13), v(14))),
        (v(16), IntAdd(v(5), v(15))),
        (v(17), IntLiteral(1)),
        (v(18), IntAdd(v(4), v(17))),
      ],
      Jump(Edge(b(1), [v(18), v(16)])),
    ),
    BasicBlock(b(6), [], [], Return(v(5))),
  ], signature: const CallSignature(references: {2})).optimize().settleLoops();
  final inside = Dominators(optimized.blocks).loops.values.single;
  final loop = optimized.blocks.where((b) => inside.contains(b.id));
  final reads = optimized.operations.values.whereType<ReadElement>();
  expect(reads, hasLength(1));
  expect(loop.map((b) => b.end).whereType<Branch>(), hasLength(1));
}

/// `for (; first < n; first += step) list[first + to] = list[first];`, or
/// while `n < first` with a negative step.
void _shifts() {
  const v = ValueId.new, b = BlockId.new;
  for (final (step, to, atOnce) in [
    (1, -1, true),
    (1, 1, false),
    (-1, 1, true),
    (-1, -1, false),
    (2, -1, false),
  ]) {
    final (left, right) = step > 0 ? (v(3), v(1)) : (v(1), v(3));
    final settled = MirFunction(_sum, [
      BasicBlock(b(0), [v(0), v(1), v(2)], [], Jump(Edge(b(1), [v(0)]))),
      BasicBlock(
        b(1),
        [v(3)],
        [(v(4), IntLess(left, right))],
        Branch(v(4), Edge(b(2)), Edge(b(3), [v(3)])),
      ),
      BasicBlock(b(2), [], [
        (v(5), ReadElement(v(2), v(3), reference: false)),
        (v(6), IntLiteral(to)),
        (v(7), IntAdd(v(3), v(6))),
        (v(8), WriteElement(v(2), v(7), v(5), reference: false)),
        (v(9), IntLiteral(step)),
        (v(10), IntAdd(v(3), v(9))),
      ], Jump(Edge(b(1), [v(10)]))),
      BasicBlock(b(3), [v(11)], [], Return(v(11))),
    ], signature: const CallSignature(references: {2})).settleLoops();
    expect(
      settled.operations.values.whereType<MoveElements>(),
      hasLength(atOnce ? 1 : 0),
      reason: 'by $step to $to',
    );
    // Few elements still go one by one.
    expect(Dominators(settled.blocks).loops, hasLength(1));
  }
}
