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

  test('only adjacent stores to the result cover its fields', _reservation);

  test('leaf growth widens a jump and preserves a tail relocation', () {
    final body = (X64Assembler()..constant(0, 1 << 40)).finish().text;
    final calls = NativeCalls({'outer'}, (_) => body.bytes);
    final a = X64Assembler(calls), end = CodeLabel();
    a
      ..jump(end)
      ..call('leaf');
    while (a.offset < 129) {
      a.nop();
    }
    a
      ..bind(end)
      ..tailCall('later');
    final image = a.finish({'outer': 0});
    final text = image.text;
    expect(text.bytes.take(5), [0xe9, 132, 0, 0, 0]);
    expect(text.inlined[('outer', 'leaf')]!.pc, 5);
    expect(text.bytes.skip(5).take(10), body.bytes);
    expect(image.finalOffset!(end.offset), 137);
    expect(text.bytes[137], 0xe9);
    expect(text.relocations.single.offset, 138);
  });

  test('IDIV needs both original operands and a signed high half', () {
    for (final overwritten in [11, 12, 2]) {
      final a = X64Assembler()
        ..constant(11, 3)
        ..mov(0, 12)
        ..mov(overwritten, 10);
      if (overwritten != 2) a.cqo();
      final start = a.offset;
      a.idiv(11);
      expect(a.finish().text.bytes.skip(start), [0x49, 0xf7, 0xfb]);
    }
  });

  test('a second entry at CQO invalidates the dividend and divisor', () {
    final overflow = CodeLabel(), entry = CodeLabel();
    final a = X64Assembler()
      ..jumpIf(.equal, entry)
      ..constant(11, 50)
      ..mov(0, 12)
      ..binaryImmediate(.cmp, 11, -1)
      ..jumpIf(.equal, overflow)
      ..bind(entry)
      ..cqo()
      ..idiv(11)
      ..bind(overflow);
    final bytes = a.finish().text.bytes;
    expect(bytes.skip(bytes.length - 5), [0x48, 0x99, 0x49, 0xf7, 0xfb]);
  });

  _encodingTests();
}

void _encodingTests() {
  test('mandatory prefixes precede REX and extended register fields', () {
    final a = X64Assembler()
      ..storeWidth(.u8, 6, const Memory(0), scratch: 0)
      ..storeWidth(.u16, 8, const Memory(13), scratch: 0)
      ..loadWidth(.f32, 10, const Memory(12, index: 9, shift: 2, offset: -129))
      ..sse(.cmpleps, 14, 15);
    expect(a.finish().text.bytes, [
      0x40, 0x88, 0x30, // MOV [rax], sil
      0x66, 0x45, 0x89, 0x45, 0, // MOV [r13], r8w
      0xf3, 0x47, 0x0f, 0x10, 0x94, 0x8c, 0x7f, 0xff, 0xff, 0xff,
      0xf3, 0x45, 0x0f, 0x5a, 0xd2,
      0x45, 0x0f, 0xc2, 0xf7, 2,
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
      a.nop();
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

void _reservation() {
  final ends = <int>[];
  Null guard(int bytes, int end) {
    expect(bytes, 24);
    ends.add(end);
    return null;
  }

  final reserve = (symbol: 'reserve', payload: 8, guard: guard);
  final a = X64Assembler(
    NativeCalls({'outer'}, (_) => null, reservation: reserve),
  );
  for (final index in [null, 3]) {
    a
      ..constant(X64Assembler.rsi, 24)
      ..call('reserve')
      ..mov(1, X64Assembler.rax)
      ..store(3, const Memory(1, offset: 8))
      ..store(2, Memory(1, offset: 16, index: index));
  }
  a
    ..constant(X64Assembler.rsi, 24)
    ..call('reserve')
    ..load(3, const Memory(0, offset: 8))
    ..store(3, const Memory(0, offset: 8))
    ..finish({'outer': 0});
  expect(ends, [24, 16, 8]);
}
