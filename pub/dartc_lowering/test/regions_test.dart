import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

void main() {
  test('nothing follows a caught call that reads what another allocated', () {
    const b = BlockId.new, v = ValueId.new;
    const make = (library: 'test', name: 'make');
    const read = (library: 'test', name: 'read');
    final lowered = MirFunction(
      (library: 'test', name: 'caught'),
      [
        BasicBlock(b(0), [], [
          (
            v(0),
            StaticCall(make, [], signature: const .new(returnsReference: true)),
          ),
          (
            v(1),
            StaticCall(read, [v(0)], signature: const .new(references: {0})),
          ),
        ], Catch(v(1), Edge(b(1)), Edge(b(2)))),
        BasicBlock(b(1), [], [], Return(v(1))),
        BasicBlock(b(2), [], [(v(2), IntLiteral(0))], Return(v(2))),
      ],
    ).lower(heapCalls: (collecting: {make}, retainingNothing: {make, read}));
    expect(lowered.blocks.first.definitions.last.$2, isA<CallDirect>());
  });
}
