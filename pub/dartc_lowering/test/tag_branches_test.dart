import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

const _tags = (
  none: 0,
  boolean: 1,
  integer: 2,
  floating: 3,
  narrow: 4,
  wide: 5,
);

/// Leads to the second block for the class [asked] of its parameter, to the
/// third for others. [yes] is what the second one computes.
LirFunction _lowered(
  int asked,
  List<(ValueId, MirOp)> yes,
  ValueId result, {
  bool tagIsNeeded = false,
}) {
  const b = BlockId.new, v = ValueId.new;
  return MirFunction(Declaration(library: 'test', name: 'asks'), [
    BasicBlock(
      b(0),
      [v(0)],
      [
        (v(1), ValueTag(v(0), _tags)),
        (v(2), IntLiteral(asked)),
        (v(3), WordEquals(v(1), v(2))),
      ],
      Branch(v(3), Edge(b(1)), Edge(b(2))),
    ),
    BasicBlock(b(1), [], yes, Return(result)),
    BasicBlock(b(2), [], [], Return(v(tagIsNeeded ? 1 : 2))),
  ], signature: const CallSignature(references: {0})).lower();
}

void main() {
  const v = ValueId.new;

  Iterable<WordOp> operations(LirFunction f) =>
      f.blocks.expand((b) => b.definitions.map((d) => d.$2));

  test('null and the scalars skip the comparison with a class', () {
    final lowered = _lowered(9, [], v(2));
    // Null and the scalars lead to the third block, and so does an object.
    final others = lowered.blocks
        .expand((b) => b.end.edges)
        .where((e) => e.block == const BlockId(2));
    expect(others, hasLength(3));
    expect(operations(lowered).whereType<LoadWord>(), hasLength(1));
  });

  test('an int that was asked for is taken out without another question', () {
    final lowered = _lowered(_tags.integer, [
      (v(4), FromGeneral(v(0), .integer)),
    ], v(4));
    final low = operations(lowered).whereType<AndI64>();
    // The lowest bit, then the three lowest.
    expect(low, hasLength(2));
    expect(operations(lowered).whereType<ShiftRightI64>(), hasLength(1));
    final block = lowered.blocks.singleWhere((b) => b.id == const BlockId(1));
    expect(block.parameters, [v(4)]);
  });

  test('a class that others need as well is still one value', () {
    final lowered = _lowered(9, [], v(2), tagIsNeeded: true);
    final others = lowered.blocks
        .expand((b) => b.end.edges)
        .where((e) => e.block == const BlockId(2));
    expect(others, hasLength(1));
  });
}
