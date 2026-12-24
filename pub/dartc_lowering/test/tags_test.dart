import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

void main() {
  test('the length of a text and a question about its width read it once', () {
    const b = BlockId.new, v = ValueId.new;
    final lowered = MirFunction(Declaration(library: 'test', name: 'width'), [
      BasicBlock(
        b(0),
        [v(0)],
        [(v(1), StringLength(v(0), 9))],
        Branch(v(1), Edge(b(1)), Edge(b(2))),
      ),
      BasicBlock(b(1), [], [(v(2), ClassTag(v(0)))], Return(v(2))),
      BasicBlock(b(2), [], [], Return(v(1))),
    ], signature: const CallSignature(references: {0})).lower();
    final reads = lowered.blocks.expand((b) => b.definitions.map((d) => d.$2));
    // The bytes and the class.
    expect(reads.whereType<LoadWord>(), hasLength(2));
  });
}
