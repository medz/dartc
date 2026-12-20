import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart';
import 'package:test/test.dart';

void main() {
  test('binary64 reads go directly into SSE registers', () {
    const id = (library: 'test', name: 'difference');
    final f = WordBuilder(id), b = f.block(1);
    final x = b.add(LoadF64(b.parameters.single, 16));
    final y = b.add(LoadF64(b.parameters.single, 24));
    b.end = Return(b.add(BinaryF64(.subtract, x, y)));
    final body = f.finish(signature: const CallSignature(returnsDouble: true));
    final code = compileFunction(body, id.name, (d) => d.name).code;
    // MOVSD XMM0,[RDI+16] and MOVSD XMM1,[RDI+24].
    expect(code.take(10), [
      0xf2,
      0x0f,
      0x10,
      0x47,
      16,
      0xf2,
      0x0f,
      0x10,
      0x4f,
      24,
    ]);
  });

  test('an indexed halfword load zero extends without a separate LEA', () {
    const id = (library: 'test', name: 'unit');
    final f = WordBuilder(id), b = f.block(2);
    final [base, index] = b.parameters;
    final at = b.add(SubProductI64(base, index, b.number(-2)));
    b.end = Return(b.add(LoadWord(at, .half)));
    final code = compileFunction(f.finish(), id.name, (d) => d.name).code;
    // MOVZX EAX, word ptr [RDI + 2*RSI], RET.
    expect(code, [0x0f, 0xb7, 0x04, 0x77, 0xc3]);
  });

  test('an in-place update can consume the source word in the add', () {
    const id = (library: 'test', name: 'advance');
    final builder = WordBuilder(id), block = builder.block(2);
    final [base, delta] = block.parameters;
    final word = block.add(LoadWord(base, .word));
    final sum = block.add(AddI64(word, delta));
    block.add(StoreWord(base, sum, .word, 8));
    block.end = Return(base);
    final fn = compileFunction(builder.finish(), id.name, (d) => d.name);
    // MOV RAX, RDI then ADD RSI, [RAX]. The pointer is still the result.
    expect(fn.code.skip(3).take(3), [0x48, 0x03, 0x30]);
  });

  test('a zero store outside initialization stays separate', () {
    const id = (library: 'test', name: 'publish');
    final f = WordBuilder(id), b = f.block(1);
    final p = b.parameters.single, zero = b.number(0);
    b.add(InitializeWord(p, zero));
    b.add(StoreWord(p, zero, .word, 8));
    b.end = Return(p);
    final bytes = compileFunction(f.finish(), id.name, (d) => d.name).code;
    // The two scalar writes use the returned address in RAX.
    expect(bytes.skip(3), [
      0x48,
      0xc7,
      0x00,
      0,
      0,
      0,
      0,
      0x48,
      0xc7,
      0x40,
      8,
      0,
      0,
      0,
      0,
      0xc3,
    ]);
  });
}
