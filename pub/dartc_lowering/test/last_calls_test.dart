import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

void main() {
  test('calls whose results are all that is returned are the last thing', () {
    const v = ValueId.new, b = BlockId.new;
    const other = (library: 'test', name: 'other');
    const another = (library: 'test', name: 'another');
    // Work between the call and the return needs the frame anyway.
    for (final (added, returns) in [(false, 2), (true, 1)]) {
      final f = MirFunction(
        (library: 'test', name: 'pick'),
        [
          BasicBlock(b(0), [v(0)], [], Branch(v(0), Edge(b(1)), Edge(b(2)))),
          BasicBlock(b(1), [], [
            (v(1), StaticCall(other, [v(0)])),
          ], Jump(Edge(b(3), [v(1)]))),
          BasicBlock(b(2), [], [
            (v(2), StaticCall(another, [v(0)])),
            if (added) (v(3), IntAdd(v(2), v(0))),
          ], Jump(Edge(b(3), [added ? v(3) : v(2)]))),
          BasicBlock(b(3), [v(4)], [], Jump(Edge(b(4), [v(4)]))),
          BasicBlock(b(4), [v(5)], [], Return(v(5))),
        ],
      ).lower();
      expect(f.blocks.where((b) => b.end is Return), hasLength(returns));
      expect(f.blocks, hasLength(added ? 5 : 3));
    }

    // The callee gives only the first of the results.
    final pair = MirFunction(
      (library: 'test', name: 'pair'),
      [
        BasicBlock(
          b(0),
          [v(0)],
          [
            (v(1), StaticCall(other, [v(0)])),
          ],
          Jump(Edge(b(1), [v(1)])),
        ),
        BasicBlock(b(1), [v(2)], [], Return(v(2), [v(0)])),
      ],
    ).lower();
    expect((pair.blocks.last.end as Return).rest, hasLength(1));
  });

  test('nothing follows a call that never returns', () {
    const v = ValueId.new, b = BlockId.new;
    const twice = CallSignature(resultLanes: [.word, .word]);
    final f = MirFunction(
      (library: 'test', name: 'checked'),
      [
        BasicBlock(b(0), [v(0)], [], Branch(v(0), Edge(b(1)), Edge(b(2)))),
        BasicBlock(b(1), [], [
          (v(1), StaticCall(throwObject, [v(0)], signature: twice)),
          (v(2), IntAdd(v(0), v(0))),
        ], Return(v(1))),
        BasicBlock(b(2), [], [
          (v(3), ConstructRecord([v(0), v(0)])),
        ], Return(v(3))),
      ],
      signature: twice,
    ).lower();
    final failure = f.blocks.singleWhere((b) => b.end is Stop);
    expect(failure.definitions.single.$1, v(1));
  });
}
