import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('a loop tells of its owner again only where something collects', _loop);
  test('a store of null tells nothing, and the next of an object does', () {
    const v = ValueId.new;
    final body = MirFunction(
      Declaration(library: 'test', name: 'replace'),
      [
        BasicBlock(
          const BlockId(0),
          [v(0), v(1)],
          [
            (v(2), NullLiteral()),
            (v(3), WriteField(v(0), 0, v(2), reference: true)),
            (v(4), WriteField(v(0), 1, v(1), reference: true)),
          ],
          Return(v(1)),
        ),
      ],
      signature: const CallSignature(
        references: {0, 1},
        returnsReference: true,
      ),
    ).lower();
    final stored = [
      for (final (_, op) in body.blocks.first.definitions)
        if (op case StoreWord(:final value)) value,
    ];
    expect(stored, [v(2), v(1)], reason: 'nothing comes between the stores');
    expect(body.blocks.first.end, isA<Branch>());
  });

  test('the collector is told of an element that is stored alone', () {
    const v = ValueId.new;
    List<Declaration> told(List<(ValueId, MirOp)> stores) {
      final body = MirFunction(
        Declaration(library: 'test', name: 'store'),
        [
          BasicBlock(
            const BlockId(0),
            [v(0), v(1), v(2), v(3)],
            [
              ...stores,
              // More than the barrier calls something, so it does not end here.
              (v(9), NewArray(1, v(1), reference: true)),
            ],
            Return(v(9)),
          ),
        ],
        signature: const CallSignature(
          references: {0, 3},
          returnsReference: true,
        ),
      ).lower();
      return [
        for (final block in body.blocks)
          for (final (_, op) in block.definitions)
            if (op case CallDirect(:final target, :final arguments)
                when arguments.contains(v(0)))
              target,
      ];
    }

    (ValueId, MirOp) store(int id, int index) =>
        (v(id), WriteElement(v(0), v(index), v(3), reference: true));
    expect(told([store(4, 1)]), [rememberElement]);
    expect(told([store(4, 1), store(5, 2)]), [rememberStore]);
    expect(told([(v(4), IntLiteral(2)), store(5, 4)]), [rememberStore]);
  });

  // A new array can collect, after which the owner may be old and nothing
  // records the reference stored next.
  test('a store after a new array is remembered again', () {
    const v = ValueId.new;
    final body = MirFunction(
      Declaration(library: 'test', name: 'renew'),
      [
        BasicBlock(
          const BlockId(0),
          [v(0), v(1), v(2)],
          [
            (v(4), WriteField(v(0), 0, v(1), reference: true)),
            (v(5), NewArray(1, v(2), reference: true)),
            (v(6), WriteField(v(0), 0, v(5), reference: true)),
          ],
          Return(v(5)),
        ),
      ],
      signature: const CallSignature(
        references: {0, 1},
        returnsReference: true,
      ),
    ).lower();
    expect(
      [
        for (final block in body.blocks)
          for (final (_, op) in block.definitions)
            if (op case CallDirect(:final target, :final arguments)
                when target == allocateReferences || arguments.contains(v(0)))
              target,
      ],
      [rememberStore, allocateReferences, rememberStore],
    );
  });
}

/// `for (i = 0; i < n; i++) array[i] = array[i] ?? Object();` where the test
/// finds no object only on a rare path.
void _loop() {
  const v = ValueId.new, b = BlockId.new;
  final body = MirFunction(Declaration(library: 'test', name: 'fill'), [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [(v(2), IntLiteral(0))],
      Jump(Edge(b(1), [v(2)])),
    ),
    BasicBlock(
      b(1),
      [v(3)],
      [(v(4), IntLess(v(3), v(1)))],
      Branch(v(4), Edge(b(2)), Edge(b(5))),
    ),
    BasicBlock(b(2), [], [
      (v(5), ReadElement(v(0), v(3), reference: true)),
    ], Branch(v(5), Edge(b(4), [v(5)]), Edge(b(3)))),
    BasicBlock(
      b(3),
      [],
      [(v(6), NewArray(1, v(1), reference: true))],
      Jump(Edge(b(4), [v(6)])),
      cold: true,
    ),
    BasicBlock(
      b(4),
      [v(7)],
      [
        (v(8), WriteElement(v(0), v(3), v(7), reference: true)),
        (v(9), IntLiteral(1)),
        (v(10), IntAdd(v(3), v(9))),
      ],
      Jump(Edge(b(1), [v(10)])),
    ),
    BasicBlock(b(5), [], [], Return(v(3))),
  ], signature: const CallSignature(references: {0})).lower();
  final loop = body.dominators.loops.values.single;
  final tests = [
    for (final block in body.blocks)
      for (final (_, op) in block.definitions)
        if (op is LoadWord && op.width == .byte) loop.contains(block.id),
  ];
  expect(tests, [false]);
  final calls = [
    for (final id in loop)
      for (final (_, op) in body.blockTable[id]!.definitions)
        if (op is CallDirect) op.target,
  ];
  expect(calls, [allocateReferences, rememberStore]);
}
