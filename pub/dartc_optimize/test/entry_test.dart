import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _sum = (library: 'test', name: 'sum');

void main() {
  test('only one internal edge removes both entry calls', _entries);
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
    final inliner = LeafInliner({
      _sum: caller,
      leaf: smaller,
      if (from != null) other: forward(other, from),
    }, returningEntries: entries);
    return inliner.inline(caller, maxValues: 100).callees;
  }

  const both = {_sum, leaf};
  expect(calls(both), isEmpty);
  expect(calls({_sum}), [leaf]);
  expect(calls(both, leaf), [leaf]);
  expect(calls(both, _sum), [leaf]);
}
