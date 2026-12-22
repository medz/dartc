import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:test/test.dart';

/// Extending an array can collect, after which the owner may be old and
/// nothing records the reference stored next.
void main() {
  test('a store after an array grows is remembered again', () {
    const v = ValueId.new;
    final body = MirFunction(
      (library: 'test', name: 'grow'),
      [
        BasicBlock(
          const BlockId(0),
          [v(0), v(1), v(2), v(3)],
          [
            (v(4), WriteField(v(0), 0, v(1), reference: true)),
            (v(5), ExtendArray(1, v(1), v(2), v(3), bytes: 8, reference: true)),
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
                when target == extendReferences || arguments.contains(v(0)))
              target,
      ],
      [rememberStore, extendReferences, rememberStore],
    );
  });
}
