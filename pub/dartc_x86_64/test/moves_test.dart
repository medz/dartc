import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart';
import 'package:test/test.dart';

const _id = Declaration(library: 'test', name: 'moves');

const _ax = X64Assembler.rax, _cx = X64Assembler.rcx;
const _di = X64Assembler.rdi, _si = X64Assembler.rsi;

/// The code of a function that [write] builds from its parameters.
List<int> _code(
  int parameters,
  ValueId Function(WordBlock, List<ValueId>) write, {
  CallSignature signature = const CallSignature(),
}) {
  final f = WordBuilder(_id), b = f.block(parameters);
  b.end = Return(write(b, b.parameters));
  final body = f.finish(signature: signature);
  return compileFunction(body, _id.name, (d) => d.name).code;
}

List<int> _bytes(X64Assembler expected) => expected.finish().text.bytes;

void main() {
  test('an int becomes 2n+1 in one sum that tells whether it fits', () {
    final f = WordBuilder(_id), b = f.block(1), large = f.block();
    final done = f.block(1), n = b.parameters.single;
    final small = b.add(AddI64(b.add(AddI64(n, n)), b.number(1)));
    final half = b.add(ShiftRightI64(small, 1, signed: true));
    b.end = Branch(b.add(EqualI64(half, n)), done.edge([small]), large.edge());
    large.end = Jump(done.edge([large.add(LoadWord(n, .word))]));
    done.end = Return(done.parameters.single);
    final code = compileFunction(f.finish(), _id.name, (d) => d.name).code;
    // MOV RAX, RDI, STC, ADC RAX, RAX and a jump on overflow.
    expect(code.take(7), [0x48, 0x89, 0xf8, 0xf9, 0x48, 0x11, 0xc0]);
    expect(code[7] & 0xfe, 0x70);
  });

  test('a half that is read again is made', () {
    final f = WordBuilder(_id), b = f.block(1), yes = f.block(), no = f.block();
    final n = b.parameters.single;
    final small = b.add(AddI64(b.add(AddI64(n, n)), b.number(1)));
    final half = b.add(ShiftRightI64(small, 1, signed: true));
    b.end = Branch(b.add(EqualI64(half, n)), yes.edge(), no.edge());
    yes.end = Return(small);
    no.end = Return(half);
    final code = compileFunction(f.finish(), _id.name, (d) => d.name).code;
    expect(code, containsAllInOrder([0x48, 0xd1])); // SAR by one
    expect(code, isNot(contains(0xf9)));
  });

  test('a sign extension that nothing reads is not made', () {
    final code = _code(1, (b, p) {
      b.add(SignExtendI32(b.add(LoadWord(p.single, .word32))));
      return p.single;
    });
    expect(code, isNot(contains(0x63))); // MOVSXD
  });

  test('a shift keeps RCX only for what is read later', () {
    final dead = _code(2, (b, p) => b.add(ShiftLeftI64(p.first, p.last)));
    expect(
      dead,
      _bytes(
        X64Assembler()
          ..mov(_ax, _di)
          ..mov(_cx, _si)
          ..shiftByCl(.shl, _ax)
          ..ret(),
      ),
    );
    final live = _code(4, (b, p) {
      final shifted = b.add(ShiftLeftI64(p.first, p[1]));
      return b.add(XorI64(shifted, p.last));
    });
    expect(
      live,
      _bytes(
        X64Assembler()
          ..mov(_ax, _di)
          ..mov(X64Assembler.r11, _cx)
          ..mov(_cx, _si)
          ..shiftByCl(.shl, _ax)
          ..mov(_cx, X64Assembler.r11)
          ..binary(.xor, _ax, _cx)
          ..ret(),
      ),
    );
  });

  _branches();
  _reads();
}

void _branches() {
  test('a branch tests the bit at an index in place', () {
    for (final inverted in [false, true]) {
      final f = WordBuilder(_id), b = f.block(2);
      final set = f.block(), clear = f.block();
      final [word, index] = b.parameters;
      final shifted = b.add(ShiftRightByI64(word, index, signed: true));
      final bit = b.add(AndI64(shifted, b.number(1)));
      b.end = inverted
          ? Branch(b.add(EqualI64(bit, b.number(0))), clear.edge(), set.edge())
          : Branch(bit, set.edge(), clear.edge());
      set.end = Return(set.number(1));
      clear.end = Return(clear.number(0));
      final code = compileFunction(f.finish(), _id.name, (d) => d.name).code;
      // BT RDI, RSI, and JAE to where the bit is clear or JB to where it is
      // not.
      expect(code.take(4), [0x48, 0x0f, 0xa3, 0xf7]);
      expect(code[4] & 0xfe, 0x72);
    }
  });

  test('a difference is made where its second operand was', () {
    const callee = Declaration(library: 'test', name: 'callee');
    final f = WordBuilder(_id), b = f.block();
    b.end = Return(
      b.add(SubI64(b.number(2), b.add(CallDirect(callee, const [])))),
    );
    final code = compileFunction(f.finish(), _id.name, (d) => d.name).code;
    // NEG RAX and ADD RAX, 2 behind the call.
    expect(
      code,
      containsAllInOrder([0xe8, 0x48, 0xf7, 0xd8, 0x48, 0x83, 0xc0, 2]),
    );
    expect(code, isNot(contains(0xb8)));
  });
}

void _reads() {
  test('a signed half is extended as it is read', () {
    final code = _code(1, (b, p) {
      return b.add(SignExtendI32(b.add(LoadWord(p.single, .word32, 8))));
    });
    // MOVSXD RAX, [RDI+8]
    expect(code, [0x48, 0x63, 0x47, 8, 0xc3]);
  });

  test('doubles are copied only where one is read again', () {
    const signature = CallSignature(doubles: {1, 2}, returnsDouble: true);
    // XMM0 - [RDI] and XMM1 * XMM0 leave nothing to copy.
    final product = _code(3, signature: signature, (b, p) {
      final word = b.add(LoadWord(p.first, .word));
      final other = b.add(LoadWord(p.first, .word, 8));
      final difference = b.add(BinaryF64(.subtract, p[1], word));
      final sum = b.add(BinaryF64(.add, other, p[2]));
      return b.add(BinaryF64(.multiply, sum, difference));
    });
    expect(
      product,
      _bytes(
        X64Assembler()
          ..sseAt(.subsd, 0, const Memory(_di))
          ..sseAt(.addsd, 1, const Memory(_di, offset: 8))
          ..sse(.mulsd, 0, 1)
          ..ret(),
      ),
    );
  });

  test('a word is not read behind a store', () {
    final code = _code(3, (b, p) {
      final word = b.add(LoadWord(p.first, .word));
      b.add(StoreWord(p[1], p.last, .word));
      return b.add(AddI64(p.last, word));
    });
    // The load from [RDI] comes before the store to [RSI].
    expect(code.take(3), [0x48, 0x8b, 0x07]);
  });
}
