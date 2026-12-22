import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _sum = (library: 'test', name: 'sum');

void main() {
  test('only one internal edge removes both entry calls', _entries);

  test('a body that no other call needs moves into its caller', _moves);
}

void _entries() {
  const v = ValueId.new, b = BlockId.new;
  const leaf = (library: 'test', name: 'smaller');
  const other = (library: 'test', name: 'other');
  final args = [v(0), v(1)];
  final smaller = MirFunction(leaf, [
    BasicBlock(b(0), args, [
      (v(2), IntLess(v(0), v(1))),
    ], Branch(v(2), Edge(b(1)), Edge(b(2)))),
    BasicBlock(b(1), [], [], Return(v(0))),
    BasicBlock(b(2), [], [], Return(v(1))),
  ]);
  MirFunction forward(Declaration id, Declaration target) => MirFunction(id, [
    BasicBlock(b(0), args, [(v(2), StaticCall(target, args))], Return(v(2))),
  ]);
  final caller = forward(_sum, leaf);
  Iterable<Declaration> calls(Set<Declaration> entries, [Declaration? from]) {
    final inliner = LeafInliner(
      {
        _sum: caller,
        leaf: smaller,
        if (from != null) other: forward(other, from),
      },
      returningEntries: entries,
      roots: entries,
    );
    return inliner.inline(caller, maxValues: 100).callees;
  }

  const both = {_sum, leaf};
  expect(calls(both), isEmpty);
  // Without an entry of its own the leaf has no other use.
  expect(calls({_sum}), isEmpty);
  expect(calls(both, leaf), [leaf]);
  expect(calls(both, _sum), [leaf]);
}

/// The callee chooses between its arguments. The caller goes on with the
/// result in a loop.
void _moves() {
  const v = ValueId.new, b = BlockId.new;
  const larger = (library: 'test', name: 'larger');
  final callee = MirFunction(larger, [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [(v(2), IntLess(v(0), v(1)))],
      Branch(v(2), Edge(b(1)), Edge(b(2))),
    ),
    BasicBlock(b(1), [], [(v(3), IntAdd(v(1), v(1)))], Return(v(3))),
    BasicBlock(b(2), [], [(v(4), IntAdd(v(0), v(0)))], Return(v(4))),
  ]);
  MirFunction caller({bool cold = false, int calls = 1}) => MirFunction(_sum, [
    BasicBlock(b(0), [v(0)], [], Jump(Edge(b(1), [v(0)]))),
    BasicBlock(
      b(1),
      [v(1)],
      [
        for (var i = 0; i < calls; i++)
          (v(2 + i), StaticCall(larger, [v(1), v(0)])),
      ],
      Branch(v(2), Edge(b(1), [v(2)]), Edge(b(2))),
      cold: cold,
    ),
    BasicBlock(b(2), [], [], Return(v(1))),
  ]);
  MirFunction inline(MirFunction f, [Set<Declaration> roots = const {_sum}]) =>
      LeafInliner({
        _sum: f,
        larger: callee,
      }, roots: roots).inline(f, maxValues: 100);

  final moved = inline(caller());
  expect(moved.callees, isEmpty);
  // Only the back edge leads to an earlier or equal number.
  final back = [
    for (final block in moved.blocks)
      for (final edge in block.end.edges)
        if (edge.block.index <= block.id.index) edge.block,
  ];
  expect(back, [b(1)]);
  final aside = inline(caller(cold: true));
  expect(aside.callees, isEmpty);
  expect(aside.blocks.where((b) => b.cold), hasLength(5));
  expect(inline(caller(calls: 2)).callees, [larger]);
  expect(inline(caller(), const {_sum, larger}).callees, [larger]);
}
