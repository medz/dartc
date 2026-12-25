import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _sum = Declaration(library: 'test', name: 'sum');

void main() {
  test('counters that move together are one', () => _counters(1, 1));
  test('counters with different steps stay apart', () => _counters(2, 2));
  test('a loop reads a fixed field once, behind its first test', _testAhead);
  test('a loop takes the length of an array once', _countsOnce);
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

/// `while (i < array.length) i += array[i];`
void _countsOnce() {
  const v = ValueId.new, b = BlockId.new;
  final f = MirFunction(_sum, [
    BasicBlock(b(0), [v(0)], [(v(1), IntLiteral(0))], Jump(Edge(b(1), [v(1)]))),
    BasicBlock(
      b(1),
      [v(3)],
      [(v(4), ElementCount(v(0), bytes: 8)), (v(5), IntLess(v(3), v(4)))],
      Branch(v(5), Edge(b(2)), Edge(b(3))),
    ),
    BasicBlock(b(2), [], [
      (v(2), ReadElement(v(0), v(3), reference: false)),
      (v(6), IntAdd(v(3), v(2))),
    ], Jump(Edge(b(1), [v(6)]))),
    BasicBlock(b(3), [], [], Return(v(3))),
  ], signature: const CallSignature(references: {0})).optimize();
  final loop = Dominators(f.blocks).loops.values.single;
  bool counts(BasicBlock<MirOp> b) =>
      b.definitions.any((d) => d.$2 is ElementCount);
  expect(f.blocks.where(counts), hasLength(1));
  expect(loop, isNot(contains(f.blocks.singleWhere(counts).id)));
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
