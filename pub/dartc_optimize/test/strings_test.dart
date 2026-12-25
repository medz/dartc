import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _sum = Declaration(library: 'test', name: 'sum');

void main() {
  test('a loop to the length of a String reads and checks it once', _length);
}

/// `for (var i = 0; i < s.length; i++) sum += s.codeUnitAt(i);`
void _length() {
  const v = ValueId.new, b = BlockId.new;
  MirFunction scan({required int first}) => MirFunction(_sum, [
    BasicBlock(
      b(0),
      [v(0)],
      [(v(1), IntLiteral(first)), (v(2), IntLiteral(0))],
      Jump(Edge(b(1), [v(1), v(2)])),
    ),
    BasicBlock(
      b(1),
      [v(3), v(4)],
      [(v(5), StringLength(v(0), 5)), (v(6), IntLess(v(3), v(5)))],
      Branch(v(6), Edge(b(2)), Edge(b(4))),
    ),
    BasicBlock(b(2), [], [
      (v(7), StringLength(v(0), 5)),
      (v(8), IntBelow(v(3), v(7))),
    ], Branch(v(8), Edge(b(3)), Edge(b(5)))),
    BasicBlock(b(3), [], [
      (v(10), IntAdd(v(4), v(3))),
      (v(11), IntLiteral(1)),
      (v(12), IntAdd(v(3), v(11))),
    ], Jump(Edge(b(1), [v(12), v(10)]))),
    BasicBlock(b(4), [], [], Return(v(4))),
    BasicBlock(b(5), [], [(v(13), IntLiteral(-1))], Return(v(13))),
  ], signature: const CallSignature(references: {0})).optimize();
  for (final (first, checks) in [(0, 0), (-1, 1)]) {
    final f = scan(first: first);
    final [entry, ...rest] = f.blocks;
    bool length((ValueId, MirOp) d) => d.$2 is StringLength;
    expect(entry.definitions.where(length), hasLength(1));
    final ops = rest.expand((b) => b.definitions).toList();
    expect(ops.where(length), isEmpty);
    // A loop that starts below zero must still fail on its first read.
    expect(ops.where((d) => d.$2 is IntBelow), hasLength(checks));
  }
}
