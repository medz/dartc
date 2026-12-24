import 'package:dartc_isa/dartc_isa.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart';
import 'package:test/test.dart';

void main() {
  test('the accumulator takes a direct full-width immediate', () {
    final a = X64Assembler()
      ..binaryImmediate(.and, 0, -(1 << 27))
      ..binaryImmediate(.and, 0, 255)
      ..binaryImmediate(.cmp, 0, -128);
    expect(a.finish().text.bytes, [
      0x48, 0x25, 0, 0, 0, 0xf8, // AND RAX, -2^27
      0x25, 255, 0, 0, 0, // AND EAX, 255
      0x48, 0x83, 0xf8, 0x80, // CMP RAX, -128
    ]);
  });

  test('mandatory prefixes precede REX and extended register fields', () {
    final a = X64Assembler()
      ..storeWidth(.byte, 6, const Memory(0))
      ..storeWidth(.half, 8, const Memory(13))
      ..load(
        10,
        const Memory(12, index: 9, shift: 2, offset: -129),
        float: true,
      )
      ..sse(.cvtss2sd, 10, 10);
    expect(a.finish().text.bytes, [
      0x40, 0x88, 0x30, // MOV [rax], sil
      0x66, 0x45, 0x89, 0x45, 0, // MOV [r13], r8w
      0xf2, 0x47, 0x0f, 0x10, 0x94, 0x8c, 0x7f, 0xff, 0xff, 0xff,
      0xf3, 0x45, 0x0f, 0x5a, 0xd2,
    ]);
  });

  test('MOV distinguishes zero extension, sign extension and imm64', () {
    final a = X64Assembler()
      ..constant(8, 0xffffffff)
      ..constant(9, -0x80000000)
      ..constant(10, 0x100000000);
    expect(a.finish().text.bytes, [
      0x41, 0xb8, 0xff, 0xff, 0xff, 0xff, //
      0x49, 0xc7, 0xc1, 0, 0, 0, 0x80, //
      0x49, 0xba, 0, 0, 0, 0, 1, 0, 0, 0,
    ]);
  });

  test('a widening forward jump pushes a backward jump out of reach', () {
    final a = X64Assembler(), start = CodeLabel(), end = CodeLabel();
    a
      ..bind(start)
      ..jump(end);
    while (a.offset < 126) {
      a.ret();
    }
    a
      ..jumpIf(.equal, start)
      ..lea(11, const Memory.relative('data'))
      ..bind(end);
    final code = a.finish({'end': end.offset});
    final bytes = code.text.bytes;
    expect(bytes.take(5), [0xe9, 137, 0, 0, 0]);
    expect(bytes.skip(129), [
      0x0f, 0x84, 0x79, 0xff, 0xff, 0xff, //
      0x4c, 0x8d, 0x1d, 0, 0, 0, 0,
    ]);
    expect(code.text.relocations.single.offset, 138);
    expect(code.text.symbols['end'], bytes.length);
    expect(code.finalOffset!(126), 129);
  });
}
