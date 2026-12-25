import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

void main() {
  const v = ValueId.new, b = BlockId.new;
  const id = Declaration(library: 'test', name: 'f');

  test('a block that only one leads to joins it, and the next one too', () {
    final body = MirFunction(id, [
      BasicBlock(b(0), [v(0), v(1)], [], Jump(Edge(b(1), [v(1)]))),
      BasicBlock(
        b(1),
        [v(2)],
        [(v(3), IntAdd(v(0), v(2)))],
        Jump(Edge(b(2), [v(3)])),
      ),
      BasicBlock(b(2), [v(4)], [(v(5), IntMultiply(v(4), v(2)))], Return(v(5))),
    ]).lower();
    final block = body.blocks.single;
    expect(block.definitions.map((d) => d.$2), [
      isA<AddI64>()
          .having((o) => o.left, 'left', v(0))
          .having((o) => o.right, 'right', v(1)),
      isA<MulI64>()
          .having((o) => o.left, 'left', v(3))
          .having((o) => o.right, 'right', v(1)),
    ]);
  });

  test('the header of a loop and a cold block stay apart', () {
    final body = MirFunction(id, [
      BasicBlock(b(0), [v(0)], [], Jump(Edge(b(1), [v(0)]))),
      BasicBlock(b(1), [v(1)], [], Branch(v(1), Edge(b(2)), Edge(b(3)))),
      BasicBlock(b(2), [], [
        (v(2), IntLiteral(1)),
        (v(3), IntSubtract(v(1), v(2))),
      ], Jump(Edge(b(1), [v(3)]))),
      BasicBlock(b(3), [], [], Jump(Edge(b(4)))),
      BasicBlock(b(4), [], [], Return(v(0)), cold: true),
    ]).lower();
    expect(body.blocks.map((b) => b.id), [b(0), b(1), b(2), b(3), b(4)]);
  });

  test('a choice of one or zero is the comparison', () {
    LirFunction choose(int yes, int no) => MirFunction(id, [
      BasicBlock(
        b(0),
        [v(0), v(1)],
        [
          (v(2), IntLiteral(yes)),
          (v(3), IntLiteral(no)),
          (v(4), IntLess(v(0), v(1))),
        ],
        Branch(v(4), Edge(b(1), [v(2)]), Edge(b(1), [v(3)])),
      ),
      BasicBlock(b(1), [v(5)], [(v(6), IntAdd(v(0), v(5)))], Return(v(6))),
    ]).lower();
    Iterable<WordOp> ops(LirFunction f) =>
        f.blocks.expand((b) => b.definitions.map((d) => d.$2));
    expect(ops(choose(1, 0)), [isA<SignedLessI64>(), isA<AddI64>()]);
    expect(ops(choose(2, 0)), contains(isA<SelectI64>()));
  });
}
