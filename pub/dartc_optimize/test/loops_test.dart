import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _sum = (library: 'test', name: 'sum');

void main() {
  test('code after a chained loop reads the chain', _chainExit);
  test('a header with an effect keeps its loop', _effectfulHeader);
  test('a loop whose test is read later keeps it', _testReadLater);
  test('a counted trip that changes nothing exits the loop', _idleTrip);
  test('an idle arm leaves its sibling arm at the latch', _idleSibling);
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
  expect(header.parameters, isEmpty);
}

/// `for (var i = 0; i < n; i++) if (node != null) { sum += node.value;
/// node = node.next; }` stops at the first null.
void _idleTrip() {
  const v = ValueId.new, b = BlockId.new;
  MirFunction walk({required bool countRead}) => MirFunction(_sum, [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [(v(2), IntLiteral(0))],
      Jump(Edge(b(1), [v(2), v(2), v(1)])),
    ),
    BasicBlock(
      b(1),
      [v(3), v(4), v(5)],
      [(v(6), IntLess(v(3), v(0)))],
      Branch(v(6), Edge(b(2)), Edge(b(5))),
    ),
    BasicBlock(b(2), [], [
      (v(7), IsNull(v(5))),
    ], Branch(v(7), Edge(b(4), [v(4), v(5)]), Edge(b(3)))),
    BasicBlock(b(3), [], [
      (v(8), ReadField(v(5), 0)),
      (v(9), IntAdd(v(4), v(8))),
      (v(10), ReadField(v(5), 1, reference: true)),
    ], Jump(Edge(b(4), [v(9), v(10)]))),
    BasicBlock(
      b(4),
      [v(11), v(12)],
      [(v(13), IntLiteral(1)), (v(14), IntAdd(v(3), v(13)))],
      Jump(Edge(b(1), [v(14), v(11), v(12)])),
    ),
    BasicBlock(b(5), [], [
      if (countRead) (v(15), IntAdd(v(4), v(3))),
    ], Return(countRead ? v(15) : v(4))),
  ], signature: const CallSignature(references: {1})).optimize();
  final exited = walk(countRead: false);
  final blocks = {for (final b in exited.blocks) b.id: b};
  expect((blocks[b(2)]!.end as Branch).yes.block, b(5));
  expect(blocks.keys, isNot(contains(b(4))));
  expect((blocks[b(3)]!.end as Jump).edge.arguments.skip(1), [v(9), v(10)]);
  // The count read after the loop must reach its bound.
  final counted = walk(countRead: true);
  expect(
    (counted.blocks.firstWhere((x) => x.id == b(2)).end as Branch).yes.block,
    b(4),
  );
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
  final word = (getter: (library: 'test', name: 'count'), bound: false);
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

/// Both arms of `b(6)` reach the latch, and only the idle one exits.
void _idleSibling() {
  const v = ValueId.new, b = BlockId.new;
  final optimized = MirFunction(_sum, [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [(v(2), IntLiteral(0))],
      Jump(Edge(b(1), [v(2), v(2), v(1)])),
    ),
    BasicBlock(
      b(1),
      [v(3), v(4), v(5)],
      [(v(6), IntLess(v(3), v(0)))],
      Branch(v(6), Edge(b(2)), Edge(b(5))),
    ),
    BasicBlock(b(2), [], [
      (v(7), IsNull(v(5))),
    ], Branch(v(7), Edge(b(6)), Edge(b(3)))),
    BasicBlock(b(3), [], [
      (v(8), ReadField(v(5), 0)),
      (v(9), IntAdd(v(4), v(8))),
      (v(10), ReadField(v(5), 1, reference: true)),
    ], Jump(Edge(b(4), [v(9), v(10)]))),
    BasicBlock(
      b(4),
      [v(11), v(12)],
      [(v(13), IntLiteral(1)), (v(14), IntAdd(v(3), v(13)))],
      Jump(Edge(b(1), [v(14), v(11), v(12)])),
    ),
    BasicBlock(b(5), [], [], Return(v(4))),
    BasicBlock(b(6), [], [
      (v(15), IntLiteral(7)),
    ], Branch(v(7), Edge(b(4), [v(4), v(5)]), Edge(b(4), [v(15), v(5)]))),
  ], signature: const CallSignature(references: {1})).optimize();
  final ids = {for (final b in optimized.blocks) b.id};
  for (final block in optimized.blocks) {
    expect(ids, containsAll(block.end.edges.map((e) => e.block)));
  }
}
