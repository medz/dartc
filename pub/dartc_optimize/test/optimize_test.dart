import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _sum = (library: 'test', name: 'sum');

void main() {
  test('a test used only on the back edge keeps its operands', () {
    const v = ValueId.new, b = BlockId.new;
    final blocks = pruneUnusedTests([
      BasicBlock(
        b(0),
        [v(0)],
        [(v(1), IntLiteral(0))],
        Jump(Edge(b(1), [v(1)])),
      ),
      BasicBlock(
        b(1),
        [v(2)],
        [
          (v(3), IntLiteral(7)),
          (v(4), IntLess(v(0), v(3))),
          (v(5), IntLiteral(9)),
          (v(6), WordEquals(v(0), v(5))),
        ],
        Branch(v(2), Edge(b(2)), Edge(b(1), [v(4)])),
      ),
      BasicBlock(b(2), [], [], Return(v(2))),
    ]);
    expect(blocks[1].definitions.map((d) => d.$1), [v(3), v(4)]);
  });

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

  test('a second writer can erase the products of an earlier row', () {
    const v = ValueId.new, b = BlockId.new;
    // Row two marks six. If row three clears it before filling, the
    // traversal must keep the original first product of row three.
    MirFunction table(bool clear) => MirFunction(
      (library: 'test', name: 'marks'),
      [
        BasicBlock(
          b(0),
          [v(0)],
          [
            (v(1), IntLiteral(1)),
            (v(2), IntLiteral(2)),
            (v(3), IntAdd(v(0), v(1))),
            (v(13), IntLiteral(0)),
            (v(4), NewByteList(0, v(3))),
          ],
          Jump(Edge(b(1), [v(2), v(13)])),
        ),
        BasicBlock(
          b(1),
          [v(5), v(16)],
          [
            (v(15), ReadByte(v(4), v(0))),
            (v(17), IntAdd(v(16), v(15))),
            (v(6), IntLess(v(0), v(5))),
          ],
          Branch(v(6), Edge(b(6)), Edge(b(2))),
        ),
        BasicBlock(b(2), [], [
          (v(7), IntAdd(v(5), v(5))),
          if (clear) (v(14), WriteByte(v(4), v(0), v(13))),
        ], Jump(Edge(b(3), [v(7)]))),
        BasicBlock(
          b(3),
          [v(8)],
          [(v(9), IntLess(v(0), v(8)))],
          Branch(v(9), Edge(b(5)), Edge(b(4))),
        ),
        BasicBlock(b(4), [], [
          (v(10), FillBits(v(4), v(8), v(0), v(5), 1)),
        ], Jump(Edge(b(5)))),
        BasicBlock(b(5), [], [
          (v(11), IntLiteral(1)),
          (v(12), IntAdd(v(5), v(11))),
        ], Jump(Edge(b(1), [v(12), v(17)]))),
        BasicBlock(b(6), [], [], Return(v(17))),
      ],
    );
    final single = table(false), shared = table(true);
    expect(optimizeByteLoops(single).result, isNot(same(single)));
    expect(optimizeByteLoops(shared).result, same(shared));
  });
}
