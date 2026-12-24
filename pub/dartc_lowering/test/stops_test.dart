import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

void main() {
  test('nothing follows a call that never returns', () {
    const v = ValueId.new, b = BlockId.new;
    const twice = CallSignature(resultLanes: [.word, .word]);
    final f = MirFunction(Declaration(library: 'test', name: 'checked'), [
      BasicBlock(b(0), [v(0)], [], Branch(v(0), Edge(b(1)), Edge(b(2)))),
      BasicBlock(b(1), [], [
        (v(1), StaticCall(throwObject, [v(0)], signature: twice)),
        (v(2), IntAdd(v(0), v(0))),
      ], Return(v(1))),
      BasicBlock(b(2), [], [
        (v(3), ConstructRecord([v(0), v(0)])),
      ], Return(v(3))),
    ], signature: twice).lower();
    final failure = f.blocks.singleWhere((b) => b.end is Stop);
    expect(failure.definitions.single.$1, v(1));
  });
}
