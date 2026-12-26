import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:test/test.dart';

void main() {
  test(
    'reuse a bump only if every trip reserves, and reload after a refill',
    () {
      const make = Declaration(library: 'test', name: 'make');
      const b = BlockId.new, v = ValueId.new;
      const global = BindingWord(
        Declaration(library: 'test', name: 'saved'),
        0,
        traced: false,
      );
      List<BlockId> loads({
        bool skip = false,
        bool force = false,
        bool publish = false,
        bool reenter = false,
        bool rare = false,
      }) {
        final body = MirFunction(make, [
          BasicBlock(b(0), [v(0), v(1)], [], Jump(Edge(b(1), [v(0)]))),
          BasicBlock(b(1), [v(2)], [], Branch(v(2), Edge(b(2)), Edge(b(5)))),
          BasicBlock(
            b(2),
            [],
            [],
            skip ? Branch(v(1), Edge(b(3)), Edge(b(4))) : Jump(Edge(b(3))),
          ),
          BasicBlock(
            b(3),
            [],
            [
              (v(3), NewInstance(4, 1, storage: .heap)),
              (v(4), WriteField(v(3), 0, v(2))),
              if (publish) (v(7), WriteBinding(global, v(3))),
            ],
            Jump(Edge(b(4))),
            cold: rare,
          ),
          BasicBlock(b(4), [], [
            (v(5), IntLiteral(1)),
            (v(6), IntSubtract(v(2), v(5))),
          ], Jump(Edge(b(1), [v(6)]))),
          BasicBlock(
            b(5),
            [],
            [],
            reenter
                ? Branch(v(1), Edge(b(1), [v(2)]), Edge(b(6)))
                : Return(v(2)),
          ),
          if (reenter) BasicBlock(b(6), [], [], Return(v(2))),
        ]).lower(everyAllocation: force, bindings: {if (publish) global: 0});
        if (!skip && !force && !publish && !reenter && !rare) {
          _expectRefill(body);
        }
        return [
          for (final block in body.blocks)
            for (final (_, op) in block.definitions)
              if (op is LoadWord && op.offset == youngCursor) block.id,
        ];
      }

      final reads = loads();
      expect(reads, hasLength(2));
      expect(reads.first, b(0));
      expect(reads.last.index, greaterThan(5));
      expect(loads(skip: true), [b(3)]);
      expect(loads(force: true), [b(3)]);
      expect(loads(publish: true), [b(3)]);
      // A branch from after the loop cannot pass a cursor to its header.
      expect(loads(reenter: true), [b(3)]);
      // A call makes the object, so the loop has no cursor.
      expect(loads(rare: true), isEmpty);
    },
  );
}

/// Expects that what makes room in [body] tells of the cursor and reads it
/// again, and that otherwise only the block after the loop tells of it.
void _expectRefill(LirFunction body) {
  final cold = body.blocks.singleWhere((b) => b.cold);
  final calls = cold.definitions.map((d) => d.$2).whereType<CallDirect>();
  expect(calls.single.target, allocateObject);
  expect(calls.single.arguments, hasLength(1));
  final stores = [
    for (final block in body.blocks)
      for (final (_, op) in block.definitions)
        if (op is StoreWord && op.offset == youngCursor) block.id,
  ];
  expect(stores, [cold.id, const BlockId(5)]);
  expect(cold.definitions.first.$2, isA<StoreWord>());
  expect(cold.definitions.last.$2, isA<LoadWord>());
}
