import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _name = (library: 'test', name: 'ranges');

/// The index checks that stay in a loop over a list of [length] words, which
/// starts at [start], runs while [more] and moves by [step].
int _checks({
  required int start,
  required int step,
  required BinaryWord Function(ValueId index, ValueId length) more,
}) {
  const v = ValueId.new, b = BlockId.new;
  final f = MirFunction(_name, [
    BasicBlock(
      b(0),
      [v(0)],
      [
        (v(1), NewArray(5, v(0), reference: false)),
        (v(2), IntLiteral(start)),
        (v(3), IntAdd(v(0), v(2))),
        (v(4), IntLiteral(step)),
        (v(5), IntLiteral(0)),
      ],
      Jump(Edge(b(1), [step > 0 ? v(2) : v(3)])),
    ),
    BasicBlock(
      b(1),
      [v(6)],
      [(v(7), more(v(6), step > 0 ? v(0) : v(5)))],
      Branch(v(7), Edge(b(2)), Edge(b(4))),
    ),
    BasicBlock(b(2), [], [
      (v(8), IntBelow(v(6), v(0))),
    ], Branch(v(8), Edge(b(3)), Edge(b(5)))),
    BasicBlock(b(3), [], [
      (v(9), WriteElement(v(1), v(6), v(6), reference: false)),
      (v(10), IntAdd(v(6), v(4))),
    ], Jump(Edge(b(1), [v(10)]))),
    BasicBlock(b(4), [], [], Return(v(5))),
    BasicBlock(b(5), [], [], Return(v(4))),
  ]).optimize();
  return f.blocks
      .expand((b) => b.definitions)
      .where((d) => d.$2 is IntBelow)
      .length;
}

void main() {
  test('counting up to the length stays inside', () {
    expect(_checks(start: 0, step: 1, more: IntLess.new), 0);
    expect(_checks(start: 3, step: 2, more: IntLess.new), 0);
  });
  test('counting from a negative index does not', () {
    expect(_checks(start: -1, step: 1, more: IntLess.new), 1);
  });
  test('counting down from the last index stays inside', () {
    BinaryWord above(ValueId i, ValueId zero) => IntLess(zero, i);
    expect(_checks(start: -1, step: -1, more: above), 0);
    expect(_checks(start: 0, step: -1, more: above), 1);
  });
}
