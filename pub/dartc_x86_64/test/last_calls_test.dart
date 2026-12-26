import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart';
import 'package:test/test.dart';

void main() {
  test('only a matching result register permits a tail jump', () {
    const fn = Declaration(library: 'test', name: 'forward');
    const callee = Declaration(library: 'test', name: 'callee');
    for (final floating in [false, true]) {
      final builder = WordBuilder(fn), block = builder.block();
      final signature = CallSignature(returnsDouble: floating);
      block.end = Return(
        block.add(CallDirect(callee, const [], signature: signature)),
      );
      final code = compileFunction(builder.finish(), fn.name, (d) => d.name);
      final offset = code.relocations.single.offset;
      expect(code.code[offset - 1], floating ? 0xe8 : 0xe9);
    }
  });

  test('a small constant is short where the code is rare', () {
    const callee = Declaration(library: 'test', name: 'callee');
    for (final cold in [false, true]) {
      final fn = LirFunction(Declaration(library: 'test', name: 'rare'), [
        BasicBlock(
          BlockId(0),
          const [ValueId(0)],
          [
            (ValueId(1), ConstI64(24)),
            (ValueId(2), CallDirect(callee, [ValueId(1)])),
          ],
          Return(ValueId(2)),
          cold: cold,
        ),
      ]);
      final code = compileFunction(fn, 'rare', (d) => d.name).code;
      // PUSH 24 and POP RDI, or MOV EDI, 24.
      expect(
        code,
        containsAllInOrder(cold ? [0x6a, 24, 0x5f] : [0xbf, 24, 0, 0, 0]),
      );
    }
  });

  test('a last call takes its address before the frame ends', () {
    const callee = Declaration(library: 'test', name: 'callee');
    final builder = WordBuilder(Declaration(library: 'test', name: 'last'));
    final block = builder.block(2);
    final [address, value] = block.parameters;
    final given = block.add(CallDirect(callee, [value]));
    block.end = Return(
      block.add(CallAddress(address, [given], abi: const CallSignature())),
    );
    final code = compileFunction(builder.finish(), 'last', (d) => d.name).code;
    // The address was in RBX, which the frame gives back, and is now in RAX.
    expect(code, containsAllInOrder([0x48, 0x89, 0xd8, 0x5b, 0xff, 0xe0]));
  });
}
