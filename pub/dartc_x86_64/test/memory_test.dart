import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart';
import 'package:test/test.dart';

void main() {
  test('a sum stays in its loop register and reports where it runs', _sum);
  test('a function without a loop stays within its caller\'s', _leaf);

  test('binary64 arithmetic reads its second operand from memory', () {
    const id = Declaration(library: 'test', name: 'difference');
    final f = WordBuilder(id), b = f.block(1);
    final x = b.add(LoadWord(b.parameters.single, .word, 16));
    final y = b.add(LoadWord(b.parameters.single, .word, 24));
    b.end = Return(b.add(BinaryF64(.subtract, x, y)));
    final body = f.finish(signature: const CallSignature(returnsDouble: true));
    final code = compileFunction(body, id.name, (d) => d.name).code;
    // MOVSD XMM0,[RDI+16] and SUBSD XMM0,[RDI+24].
    const load = [0xf2, 0x0f, 0x10, 0x47, 16], subtract = [0x5c, 0x47, 24];
    expect(code, [...load, 0xf2, 0x0f, ...subtract, 0xc3]);
  });

  test('an indexed halfword load zero extends without a separate LEA', () {
    const id = Declaration(library: 'test', name: 'unit');
    final f = WordBuilder(id), b = f.block(2);
    final [base, index] = b.parameters;
    final at = b.add(SubProductI64(base, index, b.number(-2)));
    b.end = Return(b.add(LoadWord(at, .half)));
    final code = compileFunction(f.finish(), id.name, (d) => d.name).code;
    // MOVZX EAX, word ptr [RDI + 2*RSI], RET.
    expect(code, [0x0f, 0xb7, 0x04, 0x77, 0xc3]);
  });

  test('a word of an isolate is read at its distance from the isolate', () {
    const id = Declaration(library: 'test', name: 'word');
    List<int> code({required bool passes}) {
      final f = WordBuilder(id), b = f.block(0);
      final words = b.add(DataAddress('words'));
      final word = b.add(LoadWord(words, .word, 16));
      b.end = Return(passes ? b.add(AddI64(word, words)) : word);
      return compileFunction(
        f.finish(),
        id.name,
        (d) => d.name,
        isolated: {'words': 0x110},
      ).code;
    }

    // MOV RAX, [R15 + 0x120], RET.
    expect(code(passes: false), [0x49, 0x8b, 0x87, 0x20, 0x01, 0, 0, 0xc3]);
    // An address that is a value too is formed once: LEA RAX, [R15 + 0x110].
    expect(code(passes: true).take(7), [0x49, 0x8d, 0x87, 0x10, 0x01, 0, 0]);
  });

  _updates();
  _updatesInPlace();
  _singleBits();
}

void _updates() {
  test('a bitmap update can discard only a dead old word', () {
    const id = Declaration(library: 'test', name: 'toggle');
    List<int> code(bool readBack) {
      final f = WordBuilder(id), b = f.block(2);
      final [base, argument] = b.parameters;
      final mask = b.add(XorI64(argument, b.number(-1)));
      final old = b.add(LoadWord(base, .word));
      final next = b.add(XorI64(old, mask));
      b.add(StoreWord(base, next, .word));
      b.end = Return(readBack ? old : base);
      return compileFunction(f.finish(), id.name, (d) => d.name).code;
    }

    // After MOV RAX, RDI come NOT RSI and XOR [RAX], RSI. A live old value
    // needs its own load.
    expect(code(false).skip(3), [0x48, 0xf7, 0xd6, 0x48, 0x31, 0x30, 0xc3]);
    expect(code(true).sublist(3, 6), [0x48, 0x8b, 0x07]);
  });

  test('an in-place update can consume the source word in the add', () {
    const id = Declaration(library: 'test', name: 'advance');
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
    const id = Declaration(library: 'test', name: 'publish');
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

void _updatesInPlace() {
  test('a word in memory takes a number or a register in place', () {
    const id = Declaration(library: 'test', name: 'update');
    const rdi = X64Assembler.rdi, rsi = X64Assembler.rsi;
    void check(
      AccessWidth width,
      WordOp Function(WordBlock, ValueId old, ValueId argument) change,
      void Function(X64Assembler, Memory at, {required bool narrow}) expected, {
      int? scale,
    }) {
      final f = WordBuilder(id), b = f.block(3);
      final [base, argument, index] = b.parameters;
      final at = scale == null
          ? base
          : b.add(SubProductI64(base, index, b.number(-scale)));
      final old = b.add(LoadWord(at, width, scale == null ? 8 : 0));
      final next = b.add(change(b, old, argument));
      b.add(StoreWord(at, next, width, scale == null ? 8 : 0));
      b.end = Return(b.number(0));
      final code = compileFunction(f.finish(), id.name, (d) => d.name).code;
      final a = X64Assembler();
      final place = scale == null
          ? const Memory(rdi, offset: 8)
          : Memory(rdi, index: X64Assembler.rdx, shift: scale == 8 ? 3 : 2);
      expected(a, place, narrow: width == .word32);
      final bytes = a.finish().text.bytes;
      expect(code.take(bytes.length), bytes);
    }

    for (final width in [AccessWidth.word, AccessWidth.word32]) {
      for (final scale in [null, width.bytes]) {
        check(
          width,
          scale: scale,
          (b, old, _) => AddI64(old, b.number(1)),
          (a, at, {required narrow}) =>
              a.binaryImmediateAt(.add, at, 1, narrow: narrow),
        );
        check(
          width,
          scale: scale,
          (b, old, _) => AndI64(b.number(-300), old),
          (a, at, {required narrow}) =>
              a.binaryImmediateAt(.and, at, -300, narrow: narrow),
        );
        check(
          width,
          scale: scale,
          (b, old, argument) => SubI64(old, argument),
          (a, at, {required narrow}) =>
              a.binaryAt(.sub, at, rsi, narrow: narrow),
        );
      }
    }
    // The upper half of a number does not count for half a word.
    check(
      .word32,
      (b, old, _) => OrI64(old, b.number(0xf0000000)),
      (a, at, {required narrow}) =>
          a.binaryImmediateAt(.or, at, -0x10000000, narrow: narrow),
    );
  });
}

void _singleBits() {
  test('an operation on other words leaves the word before it alone', () {
    const id = Declaration(library: 'test', name: 'others');
    // What comes first is for the caller alone.
    List<int> code(WordOp Function(WordBlock, ValueId, ValueId) first) {
      final f = WordBuilder(id), b = f.block(3);
      final [place, x, y] = b.parameters;
      final result = b.add(first(b, place, x));
      b.add(StoreWord(place, b.add(OrI64(x, y)), .word));
      b.end = Return(result);
      return compileFunction(f.finish(), id.name, (d) => d.name).code;
    }

    List<int> bytes(void Function(X64Assembler) body) {
      final a = X64Assembler();
      body(a);
      return a.finish().text.bytes;
    }

    const rax = X64Assembler.rax, at = Memory(X64Assembler.rdi);
    final loads = bytes((a) => a.load(rax, at));
    final both = bytes((a) => a.store(X64Assembler.rsi, at)).join(' ');
    final loaded = code((b, place, x) => LoadWord(place, .word));
    expect(loaded.take(loads.length), loads);
    expect(loaded.join(' '), contains(both));
    final shifted = code((b, place, x) => ShiftLeftI64(b.number(1), x));
    expect(shifted.join(' '), contains(both));
    final sets = bytes((a) => a.setBit(X64Assembler.rdx, X64Assembler.rsi));
    expect(shifted.join(' '), isNot(contains(sets.join(' '))));
  });

  test('an instruction sets or turns one bit', () {
    const id = Declaration(library: 'test', name: 'bit');
    const rax = X64Assembler.rax, rsi = X64Assembler.rsi;
    for (final turns in [false, true]) {
      final f = WordBuilder(id), b = f.block(2);
      final [word, index] = b.parameters;
      final bit = b.add(ShiftLeftI64(b.number(1), index));
      b.end = Return(b.add(turns ? XorI64(word, bit) : OrI64(bit, word)));
      final a = X64Assembler()..mov(rax, X64Assembler.rdi);
      turns ? a.turnBit(rax, rsi) : a.setBit(rax, rsi);
      a.ret();
      expect(
        compileFunction(f.finish(), id.name, (d) => d.name).code,
        a.finish().text.bytes,
      );
    }
  });
}

void _sum() {
  const id = Declaration(library: 'test', name: 'sum');
  final f = WordBuilder(id), entry = f.block(2);
  final [base, count] = entry.parameters;
  final head = f.block(2), body = f.block(), done = f.block();
  final [i, total] = head.parameters;
  final zero = entry.number(0);
  entry.end = Jump(Edge(head.id, [zero, zero]));
  head.end = Branch(
    head.add(SignedLessI64(i, count)),
    Edge(body.id),
    Edge(done.id),
  );
  final at = body.add(SubProductI64(base, i, body.number(-8)));
  final sum = body.add(AddI64(total, body.add(LoadWord(at, .word))));
  body.end = Jump(Edge(head.id, [body.add(AddI64(i, body.number(1))), sum]));
  done.end = Return(total);
  final fragment = compileFunction(f.finish(), id.name, (d) => d.name);
  final (start, end) = fragment.loops.single;
  // ADD total,[RDI + 8*i], INC i, CMP i,RSI and JL, with no move between.
  expect(end - start, 12);
}

void _leaf() {
  const id = Declaration(library: 'test', name: 'leaf');
  final f = WordBuilder(id), b = f.block(2);
  b.end = Return(b.add(AddI64(b.parameters.first, b.parameters.last)));
  final leaf = compileFunction(f.finish(), id.name, (d) => d.name);
  expect(leaf.loops, [(0, leaf.code.length)]);
}
