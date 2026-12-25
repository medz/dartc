import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

void main() {
  test('only the bytes of a field that a mask keeps are read', () {
    const b = BlockId.new, v = ValueId.new;
    for (final (mask, isWritten, width) in [
      (0xffffffff, false, AccessWidth.word32),
      (0xff, false, AccessWidth.byte),
      (0xfff, false, AccessWidth.word),
      (0xffffffff, true, AccessWidth.word),
    ]) {
      final lowered = MirFunction(Declaration(library: 'test', name: 'low'), [
        BasicBlock(
          b(0),
          [v(0)],
          [
            (v(1), ReadField(v(0), 1)),
            (v(2), IntLiteral(mask)),
            if (isWritten) (v(3), WriteField(v(0), 1, v(2))),
            (v(4), IntAnd(v(1), v(2))),
          ],
          Return(v(4)),
        ),
      ], signature: const CallSignature(references: {0})).lower();
      final reads = lowered.blocks
          .expand((b) => b.definitions.map((d) => d.$2))
          .whereType<LoadWord>();
      expect(reads.map((r) => r.width), [width], reason: '$mask $isWritten');
    }
  });
}
