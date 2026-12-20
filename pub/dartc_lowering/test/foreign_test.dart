import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

void main() {
  test('a native name and the same Dart text have distinct bases', () {
    String symbol(MirOp source) {
      const v = ValueId.new;
      final body = MirFunction(
        (library: 'test', name: 'address'),
        [
          BasicBlock(BlockId(0), [], [(v(0), source)], Return(v(0))),
        ],
      ).lower(literal: (s) => s.cString ? 'bytes-${s.text}' : 'text-${s.text}');
      final (_, op) = body.blocks.single.definitions.single;
      return (op as DataAddress).symbol;
    }

    expect(symbol(ForeignName('é')), 'bytes-é');
    expect(symbol(StringLiteral('é')), 'text-é');
    expect(symbol(StringLiteral('é\x00')), 'text-é\x00');
  });

  test('a carried library keeps its address when the next one opens', () {
    const v = ValueId.new;
    final cells = mapMirInputs(NewCells(2, [v(3)]), (_) => v(0));
    expect(mirInputs(cells), [v(0)]);
    final f = MirFunction(
      (library: 'test', name: 'borrow'),
      [
        BasicBlock(BlockId(0), [v(0)], [(v(1), cells)], Return(v(1))),
      ],
    ).lower();
    final ops = f.indexDefinitions();
    final choice = ops[v(1)]! as SelectI64;
    final held = ops[choice.condition]! as EqualI64;
    expect(held.left, v(0));
    expect(held.right, choice.ifFalse);
    final next = ops[choice.ifTrue]! as AddI64;
    expect(next.left, choice.ifFalse);
    expect((ops[next.right]! as ConstI64).bits, 16);
    expect((ops[choice.ifFalse]! as StackSpace).bytes, 32);
  });

  test('only a stable binding may leave the repeated call', () {
    bool revisitsSlot({bool effect = false, bool handler = false}) {
      final f = _program(effect, handler).lower();
      final call = f.blocks.singleWhere(
        (b) => b.definitions.any((d) => d.$2 is CallAddress),
      );
      final lookup = f.blocks.singleWhere(
        (b) => b.definitions.any((d) => d.$2 is DataAddress),
      );
      final blocks = f.indexBlocks();
      final seen = <BlockId>{}, pending = [call.id];
      while (pending.isNotEmpty) {
        final id = pending.removeLast();
        if (seen.add(id)) {
          pending.addAll(blocks[id]!.end.edges.map((e) => e.block));
        }
      }
      return seen.contains(lookup.id);
    }

    expect(revisitsSlot(), isFalse);
    expect(revisitsSlot(effect: true), isTrue);
    expect(revisitsSlot(handler: true), isTrue);
  });
}

MirFunction _program(bool effect, bool handler) {
  const b = BlockId.new, v = ValueId.new;
  const word = ForeignValue(
    ForeignStorage(.signed, 8),
    [false],
    stride: 8,
    stack: null,
    indirect: false,
  );
  const prototype = ForeignPrototype([word], word, 0);
  const resolve = (library: 'external', name: 'resolve');
  return MirFunction(
    (library: 'test', name: 'run'),
    [
      BasicBlock(
        b(0),
        [v(0), v(1), v(2)],
        [(v(3), IntLiteral(1))],
        Jump(Edge(b(1), [v(0), v(2)])),
      ),
      BasicBlock(
        b(1),
        [v(4), v(5)],
        [(v(6), IntLess(v(4), v(1)))],
        Branch(v(6), Edge(b(2)), Edge(b(6))),
      ),
      BasicBlock(b(2), [], [
        if (effect) (v(15), StaticCall((library: 'test', name: 'before'), [])),
        (v(7), ForeignSlot('binding')),
        (v(8), ReadCell(v(7), 0)),
      ], Branch(v(8), Edge(b(5), [v(8)]), Edge(b(3)))),
      BasicBlock(b(3), [], [
        (v(9), StaticCall(resolve, [])),
      ], Branch(v(9), Edge(b(4)), Edge(b(7)))),
      BasicBlock(b(4), [], [
        (v(10), WriteCell(v(7), 0, v(9))),
      ], Jump(Edge(b(5), [v(9)]))),
      BasicBlock(
        b(5),
        [v(11)],
        [
          (v(12), ForeignCall(v(11), prototype, [v(5)])),
          (v(13), IntAdd(v(4), v(3))),
        ],
        Jump(Edge(b(1), [v(13), v(12)])),
      ),
      BasicBlock(b(6), [], [], Return(v(5))),
      BasicBlock(b(7), [], [], Return(handler ? v(5) : v(2))),
    ],
  );
}
