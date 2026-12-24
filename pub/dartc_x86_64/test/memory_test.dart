import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart';
import 'package:test/test.dart';

void main() {
  test('a sum stays in its loop register and reports where it runs', _sum);
  test('a function without a loop stays within its caller\'s', _leaf);

  test('binary64 reads go directly into SSE registers', () {
    const id = Declaration(library: 'test', name: 'difference');
    final f = WordBuilder(id), b = f.block(1);
    final x = b.add(LoadWord(b.parameters.single, .word, 16));
    final y = b.add(LoadWord(b.parameters.single, .word, 24));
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
  final (:start, :end) = fragment.loops.single;
  // ADD total,[RDI + 8*i], INC i, CMP i,RSI and JL, with no move between.
  expect(end - start, 12);
}

void _leaf() {
  const id = Declaration(library: 'test', name: 'leaf');
  final f = WordBuilder(id), b = f.block(2);
  b.end = Return(b.add(AddI64(b.parameters.first, b.parameters.last)));
  final leaf = compileFunction(f.finish(), id.name, (d) => d.name);
  expect(leaf.loops, [(start: 0, end: leaf.code.length)]);
}
