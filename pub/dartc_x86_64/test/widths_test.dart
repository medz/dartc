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
  _testMasks();
  _testConversions();
  _testRanges();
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

void _testMasks() {
  test('a rotation of 32 bits leaves zeros above', () {
    final code = _code((b, x) => b.add(RotateRightI32(x, 7)));
    expect(
      code,
      _bytes((a) {
        a
          ..mov(_rax, _rdi)
          ..shiftImmediate(.ror, _rax, 7, narrow: true);
      }),
    );
  });

  test('arithmetic under a mask of 32 bits takes 32 bits', () {
    final code = _code((b, x) {
      final sum = b.add(AddI64(x, x)), mask = b.number(0xffffffff);
      return b.add(AndI64(sum, mask));
    });
    expect(
      code,
      _bytes((a) {
        a.lea(_rax, const Memory(_rdi, index: _rdi), narrow: true);
      }),
    );
  });

  test('a mask is a move where nothing computes the word', () {
    final code = _code((b, x) => b.add(AndI64(x, b.number(0xffffffff))));
    expect(code, _bytes((a) => a.extend32(_rax, _rdi, signed: false)));
  });

  test('a mask stays where something reads the whole word under it', () {
    final code = _code((b, x) {
      final sum = b.add(AddI64(x, x)), mask = b.number(0xffffffff);
      final low = b.add(AndI64(sum, mask));
      return b.add(ShiftRightByI64(sum, low, signed: false));
    });
    expect(
      code.join(' '),
      contains(
        _bytes((a) => a.lea(_rax, const Memory(_rdi, index: _rdi)))
            .take(4)
            .join(' '),
      ),
    );
  });

  test('a mask between two sums goes', () {
    final code = _code((b, x) {
      final mask = b.number(0xffffffff);
      final low = b.add(AndI64(b.add(AddI64(x, x)), mask));
      return b.add(AndI64(b.add(AddI64(low, x)), mask));
    });
    expect(
      code,
      _bytes((a) {
        a
          ..lea(_rax, const Memory(_rdi, index: _rdi), narrow: true)
          ..binary(.add, _rax, _rdi, narrow: true);
      }),
    );
  });
}

void _testConversions() {
  test('a conversion that repeats does not wait for the time before', () {
    // XORPS of a register with itself, then CVTSI2SD to it.
    bool isFresh(List<int> code) {
      final at = [
        for (var i = 0; i + 4 < code.length; i++)
          if (code[i] == 0xf2 && code[i + 2] == 0xf && code[i + 3] == 0x2a) i,
      ].single;
      final result = code[at + 4] >> 3 & 7;
      return at >= 3 &&
          code[at - 3] == 0xf &&
          code[at - 2] == 0x57 &&
          code[at - 1] == 0xc0 | result << 3 | result;
    }

    const id = Declaration(library: 'test', name: 'sum');
    const signature = CallSignature(returnsDouble: true);
    bool converts(WordBuilder f) => isFresh(
      compileFunction(
        f.finish(signature: signature),
        id.name,
        (d) => d.name,
      ).code,
    );

    /// Goes down from its argument, and converts what is left or the end.
    WordBuilder loop({required bool inside}) {
      final f = WordBuilder(id);
      final start = f.block(1), trip = f.block(2), done = f.block(1);
      final none = start.number(0);
      start.end = Jump(trip.edge([start.parameters.single, none]));
      final [left, sum] = trip.parameters;
      final next = inside
          ? trip.add(BinaryF64(.add, sum, trip.add(SignedI64ToF64(left))))
          : trip.add(BinaryF64(.add, sum, sum));
      final rest = trip.add(SubI64(left, trip.number(1)));
      trip.end = Branch(rest, trip.edge([rest, next]), done.edge([next]));
      final [last] = done.parameters;
      done.end = Return(
        inside
            ? last
            : done.add(
                BinaryF64(
                  .add,
                  last,
                  done.add(SignedI64ToF64(start.parameters.single)),
                ),
              ),
      );
      return f;
    }

    expect(converts(loop(inside: true)), isTrue);
    expect(converts(loop(inside: false)), isFalse);

    // A loop may call a function that has none.
    final once = WordBuilder(id), b = once.block(1);
    b.end = Return(b.add(SignedI64ToF64(b.parameters.single)));
    expect(converts(once), isTrue);
  });
}

void _testRanges() {
  test('how far a half word is above the start of a range takes 32 bits', () {
    void same(AccessWidth width, int from, int count, {required bool narrow}) {
      final code = _code((b, x) {
        final far = b.offset(b.add(LoadWord(x, width)), -from);
        return b.add(UnsignedLessI64(far, b.number(count)));
      });
      expect(
        code,
        _bytes((a) {
          a
            ..loadWidth(width, _rax, const Memory(_rdi))
            ..lea(_rax, Memory(_rax, offset: -from), narrow: narrow)
            ..binaryImmediate(.cmp, _rax, count, narrow: narrow)
            ..setByte(_rax, .below)
            ..extendByte(_rax, _rax);
        }),
      );
    }

    same(.half, 48, 10, narrow: true);
    same(.word32, 48, 10, narrow: true);
    same(.word, 48, 10, narrow: false);
    // Neither the end of the range nor the sum of both numbers is a word.
    final far = _code((b, x) {
      final sum = b.offset(b.add(LoadWord(x, .word32)), -0x7ffffffffffffffe);
      return b.add(UnsignedLessI64(sum, b.number(3)));
    });
    final whole = _bytes((a) => a.binaryImmediate(.cmp, _rax, 3));
    expect(far.join(' '), contains(whole.sublist(0, 4).join(' ')));
  });
}
