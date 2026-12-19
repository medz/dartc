import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

void main() {
  test('a step on the false edge keeps its comparison', () {
    const b = BlockId.new, v = ValueId.new;
    // Counts tests while `i` is at or above `n`, through the wrap.
    final f = MirFunction(
      (library: 'test', name: 'visits'),
      [
        BasicBlock(
          b(0),
          [v(0), v(1)],
          [(v(2), IntLiteral(0))],
          Jump(Edge(b(1), [v(0), v(2)])),
        ),
        BasicBlock(
          b(1),
          [v(3), v(4)],
          [
            (v(5), IntLiteral(1)),
            (v(6), IntAdd(v(3), v(5))),
            (v(7), IntAdd(v(4), v(5))),
            (v(8), IntLess(v(3), v(1))),
          ],
          Branch(v(8), Edge(b(2)), Edge(b(1), [v(6), v(7)])),
        ),
        BasicBlock(b(2), [], [], Return(v(7))),
      ],
    ).lower();
    final header = f.blocks.singleWhere(
      (block) => block.end.edges.any((e) => e.block == block.id),
    );
    expect(header.definitions.map((d) => d.$2), contains(isA<SignedLessI64>()));
    expect(
      f.blocks.first.definitions.map((d) => d.$2),
      isNot(contains(isA<SubI64>())),
    );
  });
}
