import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart';
import 'package:test/test.dart';

const _rax = X64Assembler.rax, _rdi = X64Assembler.rdi;

/// The code that gives what [body] makes of an argument.
List<int> _code(ValueId Function(WordBlock, ValueId) body) {
  const id = Declaration(library: 'test', name: 'narrow');
  final f = WordBuilder(id), b = f.block(1);
  b.end = Return(body(b, b.parameters.single));
  return compileFunction(f.finish(), id.name, (d) => d.name).code;
}

List<int> _bytes(void Function(X64Assembler) body) {
  final a = X64Assembler();
  body(a);
  a.ret();
  return a.finish().text.bytes;
}

void main() {
  test('a small number joins a word without a register of its own', () {
    for (final (alu, op) in [
      (Alu.or, (ValueId x, ValueId n) => OrI64(x, n)),
      (Alu.xor, (ValueId x, ValueId n) => XorI64(x, n)),
    ]) {
      final code = _code((b, x) => b.add(op(x, b.number(4))));
      expect(
        code,
        _bytes((a) {
          a
            ..mov(_rax, _rdi)
            ..binaryImmediate(alu, _rax, 4);
        }),
      );
    }
  });

  test('a sum of half words takes 32 bits and one of words does not', () {
    List<int> twice(AccessWidth width) => _code((b, x) {
      final half = b.add(LoadWord(x, width));
      return b.add(AddI64(half, half));
    });
    const at = Memory(_rdi);
    expect(
      twice(.half),
      _bytes((a) {
        a
          ..loadWidth(.half, _rax, at)
          ..binary(.add, _rax, _rax, narrow: true);
      }),
    );
    // The sum of two words of 32 bits can carry into the high half.
    expect(
      twice(.word32),
      _bytes((a) {
        a
          ..loadWidth(.word32, _rax, at)
          ..binary(.add, _rax, _rax);
      }),
    );
  });

  test('a shift on 32 bits copies no sign and counts at most 31', () {
    List<int> shifted(int bits) => _code(
      (b, x) =>
          b.add(ShiftRightI64(b.add(LoadWord(x, .word32)), bits, signed: true)),
    );
    for (final (bits, narrow) in [(4, true), (36, false)]) {
      expect(
        shifted(bits),
        _bytes((a) {
          a
            ..loadWidth(.word32, _rax, const Memory(_rdi))
            ..shiftImmediate(.shr, _rax, bits, narrow: narrow);
        }),
      );
    }
  });

  test('a number that a loop counts up can use the whole word', () {
    const id = Declaration(library: 'test', name: 'count');
    final f = WordBuilder(id), entry = f.block(1);
    final head = f.block(1), step = f.block(), done = f.block();
    final i = head.parameters.single;
    entry.end = Jump(Edge(head.id, [entry.number(0)]));
    final more = head.add(SignedLessI64(i, entry.parameters.single));
    head.end = Branch(more, Edge(step.id), Edge(done.id));
    step.end = Jump(Edge(head.id, [step.add(AddI64(i, step.number(1)))]));
    done.end = Return(i);
    final code = compileFunction(f.finish(), id.name, (d) => d.name).code;
    final increment = [0x48, 0xff, 0xc0];
    expect(code.join(' '), contains(increment.join(' ')));
  });
}
