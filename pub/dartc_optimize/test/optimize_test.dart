import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _sum = (library: 'test', name: 'sum');

void main() {
  test('a block that only returned what the recursive arms add is removed '
      'once both arms loop', () {
    BasicBlock<MirOp> arm(int id, int added) => BasicBlock(
      BlockId(id),
      const [],
      [
        (ValueId(10 * id), IntLiteral(added)),
        (ValueId(10 * id + 1), IntSubtract(ValueId(0), ValueId(10 * id))),
        (ValueId(10 * id + 2), StaticCall(_sum, [ValueId(10 * id + 1)])),
        (ValueId(10 * id + 3), IntAdd(ValueId(10 * id), ValueId(10 * id + 2))),
      ],
      Jump(Edge(BlockId(3), [ValueId(10 * id + 3)])),
    );
    final optimized = MirFunction(_sum, [
      BasicBlock(
        BlockId(0),
        [ValueId(0)],
        const [],
        Branch(ValueId(0), Edge(BlockId(5)), Edge(BlockId(4))),
      ),
      BasicBlock(
        BlockId(5),
        const [],
        const [],
        Branch(ValueId(0), Edge(BlockId(1)), Edge(BlockId(2))),
      ),
      arm(1, 1),
      arm(2, 2),
      BasicBlock(BlockId(3), [ValueId(6)], const [], Return(ValueId(6))),
      BasicBlock(BlockId(4), const [], [
        (ValueId(7), IntLiteral(0)),
      ], Return(ValueId(7))),
    ]).optimize();
    expect(optimized.blocks.map((b) => b.id), isNot(contains(BlockId(3))));
  });
}
