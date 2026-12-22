import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

void main() {
  test('a predicted walk passes its actual trip to the cold block', () {
    const b = BlockId.new, v = ValueId.new;
    final f = MirFunction(
      (library: 'test', name: 'sum'),
      [
        BasicBlock(
          b(0),
          [v(0)],
          [(v(1), IntLiteral(0))],
          Jump(Edge(b(1), [v(0), v(1)])),
        ),
        BasicBlock(
          b(1),
          [v(2), v(3)],
          [(v(4), IsNull(v(2)))],
          Branch(v(4), Edge(b(3)), Edge(b(2))),
        ),
        BasicBlock(b(2), [], [
          (v(5), ReadField(v(2), 0)),
          (v(6), ReadField(v(2), 1, reference: true)),
          (v(7), IntAdd(v(3), v(5))),
        ], Jump(Edge(b(1), [v(6), v(7)]))),
        BasicBlock(b(3), [], [], Return(v(3))),
      ],
    ).lower();
    final miss = f.blocks.singleWhere((block) => block.cold);
    // Nothing the trip computes is read past its own block.
    expect(miss.parameters, hasLength(2));
    expect(miss.definitions, isEmpty);
    final step = f.blocks.singleWhere(
      (block) => block.end.edges.any((e) => e.block == miss.id),
    );
    final [hit, cold] = step.end.edges;
    // The instance expected is not null, so its trip needs no test.
    expect(hit.block, step.id);
    expect(step.parameters, hasLength(2));
    expect(cold.arguments, [v(6), v(7)]);
    expect((miss.end as Jump).edge.arguments, miss.parameters);
  });

  test('a trip keeps the null test whose values it leaves with', _leaves);
}

/// The body can leave by itself, and what follows reads the header's sum.
void _leaves() {
  const b = BlockId.new, v = ValueId.new;
  final f = MirFunction(
    (library: 'test', name: 'sum'),
    [
      BasicBlock(
        b(0),
        [v(0)],
        [(v(1), IntLiteral(0))],
        Jump(Edge(b(1), [v(0), v(1)])),
      ),
      BasicBlock(
        b(1),
        [v(2), v(3)],
        [(v(4), IsNull(v(2)))],
        Branch(v(4), Edge(b(4)), Edge(b(2))),
      ),
      BasicBlock(b(2), [], [
        (v(5), ReadField(v(2), 0)),
      ], Branch(v(5), Edge(b(3)), Edge(b(4)))),
      BasicBlock(b(3), [], [
        (v(6), IntAdd(v(3), v(5))),
        (v(7), ReadField(v(2), 1, reference: true)),
      ], Jump(Edge(b(1), [v(7), v(6)]))),
      BasicBlock(b(4), [], [], Return(v(3))),
    ],
  ).lower();
  final entries = [
    for (final block in f.blocks)
      if (block.end.edges.any((e) => e.block == b(2))) block.id,
  ];
  expect(entries, [b(1)]);
}
