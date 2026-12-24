import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

const _other = Declaration(library: 'test', name: 'other');

/// The reference in a field is read only to keep its object. That takes a
/// load if something could collect the object meanwhile, on any path.
void main() {
  test('a reference is only retained past what collects', () {
    const v = ValueId.new, b = BlockId.new;
    bool loads({required bool calls, required bool before}) {
      final call = [
        if (calls) (v(3), StaticCall(_other, [v(1)])),
      ];
      final f = MirFunction(
        Declaration(library: 'test', name: 'keep'),
        [
          BasicBlock(
            b(0),
            [v(0), v(1)],
            [if (before) ...call, (v(2), ReadField(v(0), 0, reference: true))],
            Branch(v(1), Edge(b(1)), Edge(b(2))),
          ),
          BasicBlock(b(1), [], [if (!before) ...call], Jump(Edge(b(2)))),
          BasicBlock(b(2), [], [(v(4), KeepAlive(v(2)))], Return(v(1))),
        ],
        signature: const CallSignature(references: {0}),
      ).lower(heapCalls: (collecting: {_other}, retainingNothing: {}));
      return f.operations.values.any((op) => op is LoadReference);
    }

    expect(loads(calls: false, before: false), isFalse);
    expect(loads(calls: true, before: true), isFalse);
    expect(loads(calls: true, before: false), isTrue);
  });
}
