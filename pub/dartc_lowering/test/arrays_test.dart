import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

/// The lanes of one element lie next to each other.
void main() {
  test('elements a number apart share an address until a call', () {
    const v = ValueId.new;
    const other = (library: 'test', name: 'other');
    for (final (calls, addresses) in [(false, 1), (true, 2)]) {
      final body = MirFunction(
        (library: 'test', name: 'pair'),
        [
          BasicBlock(
            const BlockId(0),
            [v(0), v(1)],
            [
              (v(2), ReadElement(v(0), v(1), reference: false)),
              if (calls) (v(3), StaticCall(other, const [])),
              (v(4), IntLiteral(1)),
              (v(5), IntAdd(v(1), v(4))),
              (v(6), ReadElement(v(0), v(5), reference: false)),
              (v(7), IntAdd(v(2), v(6))),
            ],
            Return(v(7)),
          ),
        ],
        signature: const CallSignature(references: {0}),
      ).lower();
      final ops = body.blocks.expand((b) => b.definitions).map((d) => d.$2);
      expect(ops.whereType<SubProductI64>(), hasLength(addresses));
      expect(ops.whereType<LoadWord>().map((o) => o.offset).toSet(), {24, 32});
    }
  });
}
