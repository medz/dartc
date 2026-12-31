import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _name = Declaration(library: 'test', name: 'bounds');

/// The comparisons that stay of a function that returns another word where
/// [first] and then [second] hold of its parameter. Its second block also has
/// [between].
List<Type> _tests(
  BinaryWord Function(ValueId n, ValueId low, ValueId high) first,
  BinaryWord Function(ValueId n, ValueId low, ValueId high) second, {
  int low = 3,
  int high = 9,
  MirOp? between,
}) {
  const v = ValueId.new, b = BlockId.new;
  final f = MirFunction(_name, [
    BasicBlock(
      b(0),
      [v(0)],
      [
        (v(1), IntLiteral(low)),
        (v(2), IntLiteral(high)),
        (v(3), first(v(0), v(1), v(2))),
      ],
      Branch(v(3), Edge(b(1)), Edge(b(3))),
    ),
    BasicBlock(b(1), [], [
      if (between != null) (v(4), between),
      (v(5), second(v(0), v(1), v(2))),
    ], Branch(v(5), Edge(b(2)), Edge(b(3)))),
    BasicBlock(b(2), [], [(v(6), IntAdd(v(0), v(2)))], Return(v(6))),
    BasicBlock(b(3), [], [(v(7), IntMultiply(v(0), v(0)))], Return(v(7))),
  ]).optimize();
  return [
    for (final block in f.blocks)
      for (final (_, op) in block.definitions)
        if (op is IntLess || op is IntBelow) op.runtimeType,
  ];
}

IntLess _above(ValueId n, ValueId low, ValueId _) => IntLess(low, n);
IntLess _below(ValueId n, ValueId _, ValueId high) => IntLess(n, high);

void main() {
  test('both ends of a range take one test, in either order', () {
    expect(_tests(_above, _below), [IntBelow]);
    expect(_tests(_below, _above), [IntBelow]);
    expect(_tests(_above, _below, low: -1), [IntBelow]);
  });
  test('two tests of the same end and a range without numbers stay', () {
    expect(_tests(_above, (n, _, high) => IntLess(high, n)), [
      IntLess,
      IntLess,
    ]);
    expect(_tests(_above, _below, low: 9, high: 3), isNot(contains(IntBelow)));
  });
  test('ends too far from each other for a word stay', () {
    expect(_tests(_above, _below, low: -1 << 62, high: 5), [IntLess, IntLess]);
  });
  test('what only happens between the tests keeps them apart', () {
    final print = StaticCall(
      const Declaration(library: 'test', name: 'print'),
      const [],
    );
    expect(_tests(_above, _below, between: print), [IntLess, IntLess]);
  });
}
