import 'package:dartc_ir/lir.dart' show EqualI64;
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
    expect(hit.block, b(1));
    expect(cold.arguments, [v(6), v(7)]);
    expect((miss.end as Jump).edge.arguments, miss.parameters);
  });

  test('a counted walk leaves by its count before it predicts', _countedWalk);
  test(
    'a null test that passes its own value on stays after the count',
    _forwardingTest,
  );
  test(
    'a predicted trip keeps the null test whose values the body reads',
    _liveThrough,
  );
}

void _liveThrough() {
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
        Branch(v(4), Edge(b(3)), Edge(b(2), [v(2), v(3)])),
      ),
      // The body reads the header's accumulator, not its own copy.
      BasicBlock(
        b(2),
        [v(5), v(6)],
        [
          (v(7), ReadField(v(5), 0)),
          (v(8), IntAdd(v(3), v(7))),
          (v(9), ReadField(v(5), 1, reference: true)),
        ],
        Jump(Edge(b(1), [v(9), v(8)])),
      ),
      BasicBlock(b(3), [], [], Return(v(3))),
    ],
  ).lower();
  final entries = [
    for (final block in f.blocks)
      if (block.end.edges.any((e) => e.block == b(2))) block.id,
  ];
  expect(entries, [b(1)]);
}

void _forwardingTest() {
  const b = BlockId.new, v = ValueId.new;
  final f = MirFunction(
    (library: 'test', name: 'sum'),
    [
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
        Branch(v(6), Edge(b(2)), Edge(b(4))),
      ),
      BasicBlock(b(2), [], [
        (v(7), IsNull(v(5))),
        (v(8), IntLiteral(1)),
      ], Branch(v(7), Edge(b(4)), Edge(b(3), [v(8)]))),
      BasicBlock(
        b(3),
        [v(9)],
        [
          (v(10), ReadField(v(5), 0)),
          (v(11), IntAdd(v(4), v(10))),
          (v(12), ReadField(v(5), 1, reference: true)),
          (v(13), IntAdd(v(3), v(9))),
        ],
        Jump(Edge(b(1), [v(13), v(11), v(12)])),
      ),
      BasicBlock(b(4), [], [], Return(v(4))),
    ],
  ).lower();
  final header = f.blocks.first.end.edges.single.block;
  expect(
    f.blocks.singleWhere((x) => x.id == header).definitions.map((d) => d.$2),
    isNot(contains(isA<EqualI64>())),
  );
}

void _countedWalk() {
  const b = BlockId.new, v = ValueId.new;
  final f = MirFunction(
    (library: 'test', name: 'sum'),
    [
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
        Branch(v(6), Edge(b(2)), Edge(b(4))),
      ),
      // The count and the null test leave through the same edge.
      BasicBlock(b(2), [], [
        (v(7), IsNull(v(5))),
        (v(8), IntLiteral(0)),
        (v(9), WordEquals(v(7), v(8))),
      ], Branch(v(9), Edge(b(3)), Edge(b(4)))),
      BasicBlock(b(3), [], [
        (v(10), ReadField(v(5), 0)),
        (v(11), IntAdd(v(4), v(10))),
        (v(12), ReadField(v(5), 1, reference: true)),
        (v(13), IntLiteral(1)),
        (v(14), IntAdd(v(3), v(13))),
      ], Jump(Edge(b(1), [v(14), v(11), v(12)]))),
      BasicBlock(b(4), [], [], Return(v(4))),
    ],
  ).lower();
  final blocks = {for (final block in f.blocks) block.id: block};
  bool tests(Edge e) => switch (blocks[e.block]!.end) {
    Jump(:final edge) => edge.block == b(2),
    _ => false,
  };
  // A predicted trip enters the body, and only a miss tests for null.
  final step = f.blocks.singleWhere(
    (block) =>
        block.end.edges.any((e) => e.block == b(3)) &&
        block.end.edges.any(tests),
  );
  final miss = blocks[step.end.edges.singleWhere(tests).block]!;
  expect(miss.definitions, isEmpty);
  // The trip leaves by its count before it predicts.
  final decides = f.blocks.singleWhere(
    (block) => block.end.edges.any((e) => e.block == step.id),
  );
  expect(decides.end.edges.map((e) => e.block), contains(b(4)));
  // Only code before the loop enters the header.
  final entries = [
    for (final block in f.blocks)
      if (block.end.edges.any((e) => e.block == b(1))) block.id,
  ];
  expect(entries, [b(0)]);
}
