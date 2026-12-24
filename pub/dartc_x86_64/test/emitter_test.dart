import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_isa/dartc_isa.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart';
import 'package:test/test.dart';

void _floatingTests() {
  test('a dying left operand stays in the SSE2 destination', _difference);
  test('arithmetic reads a constant where the program has it', _constantFactor);

  test('a branch on a mask tests the word in place', _maskedBranch);

  test('a polynomial step uses baseline SSE2', () {
    const id = Declaration(library: 'test', name: 'polynomial');
    final f = WordBuilder(id);
    final b = f.block(3);
    final [a, x, c] = b.parameters;
    b.end = Return(b.add(ProductF64(.accumulate, a, x, c)));
    final body = f.finish(
      signature: const CallSignature(doubles: {0, 1, 2}, returnsDouble: true),
    );
    final code = compileFunction(body, id.name, (d) => d.name).code;
    // MULSD XMM0,XMM1 and ADDSD XMM0,XMM14 after preserving the product.
    expect(code.take(4), [0xf2, 0xf, 0x59, 0xc1]);
    expect(code.skip(code.length - 6), [0xf2, 0x41, 0xf, 0x58, 0xc6, 0xc3]);
  });

  test('a double goes to memory and back in its own registers', () {
    const fn = Declaration(library: 'test', name: 'root');
    final builder = WordBuilder(fn), block = builder.block(2);
    final [pointer, value] = block.parameters;
    block.add(StoreWord(pointer, value, .word));
    final bits = block.add(LoadWord(pointer, .word));
    block.end = Return(block.add(SqrtF64(bits)));
    final code = compileFunction(
      builder.finish(
        signature: const CallSignature(doubles: {1}, returnsDouble: true),
      ),
      fn.name,
      (d) => d.name,
    );

    const at = Memory(X64Assembler.rdi);
    final expected = X64Assembler()
      ..store(0, at, float: true)
      ..load(0, at, float: true)
      ..sse(.sqrtsd, 0, 0)
      ..ret();
    expect(code.code, expected.finish().text.bytes);
  });
}

void _threadTests() {
  test('the System V thread pointer comes from FS at offset zero', () {
    final f = WordBuilder(Declaration(library: 'test', name: 'thread'));
    final b = f.block();
    b.end = Return(b.add(ThreadPointer()));
    final code = compileFunction(f.finish(), 'thread', (d) => d.name).code;
    expect(code, [0x64, 0x48, 0x8b, 4, 0x25, 0, 0, 0, 0, 0xc3]);
  });

  test('exchange with LOCK CMPXCHG and hand off with aligned words', () {
    final f = WordBuilder(Declaration(library: 'test', name: 'exchange'));
    final b = f.block(3);
    b.end = Return(b.add(CallDirect(compareExchange, b.parameters)));
    final code = compileFunction(f.finish(), 'exchange', (d) => d.name).code;
    // MOV rax, rsi, LOCK CMPXCHG [rdi], rdx, RET
    expect(code, [0x48, 0x89, 0xf0, 0xf0, 0x48, 0x0f, 0xb1, 0x17, 0xc3]);

    final release = WordBuilder(Declaration(library: 'test', name: 'release'));
    final p = release.block(1);
    final turn = p.add(AcquireWord(p.parameters.single));
    p
      ..add(ReleaseWord(p.parameters.single, turn))
      ..end = Return(p.parameters.single);
    final body = compileFunction(release.finish(), 'release', (d) => d.name);
    // MOV rax, rdi, MOV rdi, [rax], MOV [rax], rdi, RET
    const load = [0x48, 0x8b, 0x38], store = [0x48, 0x89, 0x38];
    expect(body.code, [0x48, 0x89, 0xf8, ...load, ...store, 0xc3]);
  });

  test('a word lock branches on the flags of its own atomic access', () {
    final f = WordBuilder(Declaration(library: 'test', name: 'word'));
    final b = f.block(1), busy = f.block(), held = f.block();
    final wake = f.block(), done = f.block();
    final lock = b.parameters.single;
    b.end = Branch(b.add(TryLock32(lock)), busy.edge(), held.edge());
    busy.end = Return(busy.number(1));
    held.end = Branch(held.add(ReleaseLock32(lock)), wake.edge(), done.edge());
    wake.end = Return(wake.number(2));
    done.end = Return(done.number(0));
    final code = compileFunction(f.finish(), 'word', (d) => d.name).code;
    // XOR eax, eax, LEA edx, [rax + 1], LOCK CMPXCHG [rdi], edx, then a
    // short JE or JNE on ZF, with no TEST between an access and its branch.
    const take = [0x31, 0xc0, 0x8d, 0x50, 1, 0xf0, 0x0f, 0xb1, 0x17];
    expect(code.sublist(0, take.length), take);
    expect(code[take.length], anyOf(0x74, 0x75));
    // LOCK DEC [rdi].
    final release = code.indexOf(0xff) - 1;
    expect(code.sublist(release, release + 3), [0xf0, 0xff, 0x0f]);
    expect(code[release + 3], anyOf(0x74, 0x75));
    expect(code, isNot(contains(0x85)));

    // A discarded result still takes and releases the word.
    final discard = WordBuilder(Declaration(library: 'test', name: 'discard'));
    final d = discard.block(1);
    d
      ..add(TryLock32(d.parameters.single))
      ..add(ReleaseLock32(d.parameters.single))
      ..end = Return(d.number(0));
    final both = compileFunction(discard.finish(), 'd', (d) => d.name).code;
    expect(both.sublist(0, take.length), take);
    expect(both.sublist(take.length, take.length + 3), [0xf0, 0xff, 0x0f]);

    // A released word kept as a value comes from XADD.
    final kept = WordBuilder(Declaration(library: 'test', name: 'kept'));
    final k = kept.block(1);
    k.end = Return(k.add(ReleaseLock32(k.parameters.single)));
    final value = compileFunction(kept.finish(), 'kept', (d) => d.name).code;
    // MOV r11d, -1, LOCK XADD [rdi], r11d, LEA eax, [r11 - 1], RET
    expect(value, [
      ...[0x41, 0xbb, 0xff, 0xff, 0xff, 0xff],
      ...[0xf0, 0x44, 0x0f, 0xc1, 0x1f],
      ...[0x41, 0x8d, 0x43, 0xff, 0xc3],
    ]);
  });
}

void main() {
  test('a choice to count adds the carry of its test', _countedChoice);
  _threadTests();
  _integerTests();

  test('an acquire used as a branch compares the whole 32-bit word', () {
    const id = Declaration(library: 'test', name: 'read');
    final f = WordBuilder(id);
    final b = f.block(), busy = f.block(), ready = f.block();
    b.add(LoadAcquire32(b.add(DataAddress('first'))));
    final flag = b.add(LoadAcquire32(b.add(DataAddress('second'))));
    b.end = Branch(flag, busy.edge(), ready.edge());
    busy.end = Return(busy.number(1));
    ready.end = Return(ready.number(0));
    final code = compileFunction(f.finish(), id.name, (d) => d.name);
    // The discarded read still occurs. CMP uses RIP after its immediate.
    expect(code.relocations.map((r) => (r.symbol, r.addend)), [
      ('first', 0),
      ('second', -1),
    ]);
    final at = code.relocations.last.offset;
    expect(code.code.sublist(at - 2, at), [0x83, 0x3d]);
  });

  test('a branch that returns the loaded byte must retain its value', () {
    const id = Declaration(library: 'test', name: 'flag');
    final f = WordBuilder(id);
    final b = f.block(1), yes = f.block(), no = f.block();
    final byte = b.add(LoadWord(b.parameters.single, .byte, 4));
    b.end = Branch(byte, yes.edge(), no.edge());
    yes.end = Return(byte);
    no.end = Return(no.number(0));
    final fn = compileFunction(f.finish(), id.name, (d) => d.name);
    // MOVZX EAX, byte [RDI+4] before the test of RAX.
    expect(fn.code.take(4), [0x0f, 0xb6, 0x47, 4]);
  });

  _floatingTests();
  test(
    'a field address can subtract a tag still live after the load',
    _liveIndex,
  );

  test('a field used after a product still has its own register', _liveProduct);
  test('a paired link load can separate a field from its sum', _pairedSum);
  test('only a low byte mask can test the low argument byte', _byteMask);
  _referenceTests();
}

void _referenceTests() {
  test('RIP uses the end of the instruction', _relativeState);
  test('a reference walk can branch back to its own load', () {
    const fn = Declaration(library: 'test', name: 'walk');
    final f = WordBuilder(fn);
    final start = f.block(1), loop = f.block(1), done = f.block();
    start.end = Jump(loop.edge(start.parameters));
    final next = loop.add(LoadReference(loop.parameters.single, 8));
    loop.end = Branch(next, loop.edge([next]), done.edge());
    done.end = Return(next);
    final code = compileFunction(
      f.finish(
        signature: const CallSignature(references: {0}, returnsReference: true),
      ),
      fn.name,
      (d) => d.name,
    );
    final read = CodeLabel();
    const result = X64Assembler.rax;
    final expected = X64Assembler()
      ..mov(result, X64Assembler.rdi)
      ..bind(read)
      ..load(result, const Memory(result, offset: 8))
      ..test(result, result)
      ..jumpIf(.notEqual, read)
      ..ret();
    expect(code.code, expected.finish().text.bytes);
  });

  test('a nullable field falls through to its non-null value', () {
    const fn = Declaration(library: 'test', name: 'payload');
    final f = WordBuilder(fn);
    final b = f.block(1), none = f.block(), read = f.block(), join = f.block(1);
    final p = b.add(LoadReference(b.parameters.single, 24));
    b.end = Branch(b.add(EqualI64(p, b.number(0))), none.edge(), read.edge());
    none.end = Jump(join.edge([none.number(42)]));
    read.end = Jump(join.edge([read.add(LoadWord(p, .word, 16))]));
    join.end = Return(join.parameters.single);
    final code = compileFunction(
      f.finish(signature: const CallSignature(references: {0})),
      fn.name,
      (d) => d.name,
    );
    final miss = CodeLabel(), done = CodeLabel();
    const r = X64Assembler.rax;
    final expected = X64Assembler()
      ..load(r, const Memory(X64Assembler.rdi, offset: 24))
      ..test(r, r)
      ..jumpIf(.equal, miss)
      ..load(r, const Memory(r, offset: 16))
      ..bind(done)
      ..ret()
      ..bind(miss)
      ..constant(r, 42)
      ..jump(done);
    expect(code.code, expected.finish().text.bytes);
  });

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

  test(
    'a widened jump moves the collecting call and its root map together',
    _branchRoots,
  );
}

void _relativeState() {
  const id = Declaration(library: 'test', name: 'state');
  final f = WordBuilder(id);
  final b = f.block(), yes = f.block(), no = f.block();
  b.add(StoreWord(b.add(DataAddress('state')), b.number(1), .word, 16));
  final flag = b.add(LoadWord(b.add(DataAddress('state')), .byte, 24));
  b.end = Branch(flag, yes.edge(), no.edge());
  yes.end = Return(yes.number(1));
  no.end = Return(no.number(0));
  final code = compileFunction(f.finish(), id.name, (d) => d.name);
  // MOV [RIP+disp32], imm32 and CMP byte [RIP+disp32], imm8.
  expect(code.relocations.map((r) => (r.symbol, r.addend)), [
    ('state', 16 - 4),
    ('state', 24 - 1),
  ]);
}

void _pairedSum() {
  // The walk keeps its node past the link load, which leaves the address
  // intact; overwriting the node instead would keep a separate field load.
  List<int> walk({required bool keep}) {
    final f = WordBuilder(Declaration(library: 'test', name: 'walk'));
    final entry = f.block(1), test = f.block(3), step = f.block();
    final done = f.block(1);
    final first = entry.parameters.single;
    entry.end = Jump(test.edge([first, entry.number(0), first]));
    final [node, sum, last] = test.parameters;
    test.end = Branch(
      test.add(EqualI64(node, test.number(0))),
      done.edge([test.add(AddI64(sum, last))]),
      step.edge(),
    );
    final value = step.add(LoadWord(node, .word, 8));
    final next = step.add(LoadReference(node, 16));
    final sum2 = step.add(AddI64(sum, value));
    step.end = Jump(test.edge([next, sum2, if (keep) node else next]));
    done.end = Return(done.parameters.single);
    final body = f.finish(signature: const CallSignature(references: {0}));
    return compileFunction(body, 'walk', (d) => d.name).code;
  }

  bool adds(List<int> code) => [
    for (var i = 0; i + 3 < code.length; i++)
      if (code[i] == 0x48 && code[i + 1] == 0x03 && code[i + 3] == 8) i,
  ].isNotEmpty;
  // ADD r64, [base+8] reads the field in place only while the base lasts.
  expect(adds(walk(keep: true)), isTrue);
  expect(adds(walk(keep: false)), isFalse);

  // Constant addresses pass through R10, which the link load reuses.
  final f = WordBuilder(Declaration(library: 'test', name: 'sums')),
      b = f.block();
  final [c, a, n] = [
    for (final k in [1, 2, 3]) b.number(k << 16),
  ];
  final total = b.add(LoadWord(c, .word, 0));
  final field = b.add(LoadWord(a, .word, 8));
  final link = b.add(LoadReference(n, 16));
  final sum = b.add(AddI64(total, field));
  b.end = Return(b.add(AddI64(sum, link)));
  final code = compileFunction(f.finish(), 'sums', (d) => d.name).code;
  expect([
    for (var i = 0; i + 3 < code.length; i++)
      if (code[i] == 0x49 && code[i + 1] == 0x03 && code[i + 3] == 8) i,
  ], isEmpty);
}

void _liveProduct() {
  const fn = Declaration(library: 'test', name: 'product');
  final f = WordBuilder(fn), b = f.block(1);
  final p = b.parameters.single;
  final x = b.add(LoadWord(p, .word, 8));
  final y = b.add(LoadWord(p, .word, 16));
  b.end = Return(b.add(AddI64(b.add(MulI64(x, y)), y)));

  const result = X64Assembler.rax, base = X64Assembler.rdi;
  final expected = X64Assembler()
    ..load(result, const Memory(base, offset: 8))
    ..load(base, const Memory(base, offset: 16))
    ..imul(result, base)
    ..binary(.add, result, base)
    ..ret();
  final code = compileFunction(f.finish(), fn.name, (d) => d.name);
  expect(code.code, expected.finish().text.bytes);
}

void _liveIndex() {
  const fn = Declaration(library: 'test', name: 'field');
  final f = WordBuilder(fn), b = f.block(2);
  final [base, tag] = b.parameters;
  final at = b.add(SubProductI64(base, tag, b.number(8)));
  final field = b.add(LoadWord(at, .word, 24));
  b.end = Return(b.add(AddI64(field, tag)));

  const index = X64Assembler.r11, result = X64Assembler.rax;
  final expected = X64Assembler()
    ..mov(index, X64Assembler.rsi)
    ..neg(index)
    ..load(
      result,
      const Memory(X64Assembler.rdi, index: index, shift: 3, offset: 24),
    )
    ..binary(.add, result, X64Assembler.rsi)
    ..ret();
  final code = compileFunction(f.finish(), fn.name, (d) => d.name);
  expect(code.code, expected.finish().text.bytes);
}

void _branchRoots() {
  const fn = Declaration(library: 'test', name: 'f');
  const collect = Declaration(library: 'test', name: 'collect');
  final builder = WordBuilder(fn);
  final start = builder.block(3),
      work = builder.block(),
      skipped = builder.block();
  final [root, condition, other] = start.parameters;
  start.end = Branch(condition, skipped.edge(), work.edge());
  for (var i = 0; i < 32; i++) {
    work.add(StoreWord(root, condition, .word, 8 * i));
  }
  work.add(CallDirect(collect, const [], collects: true));
  work.end = Return(root);
  // This word's interval spans the call but the two paths are disjoint.
  skipped.end = Return(other);

  final code = compileFunction(
    builder.finish(
      signature: const CallSignature(
        references: {0, 2},
        returnsReference: true,
      ),
    ),
    fn.name,
    (d) => d.name,
  );
  final call = code.relocations.single, point = code.safepoints.single;
  expect(call.symbol, collect.name);
  expect(point.offset, call.offset + 4);
  expect(code.code[call.offset - 1], 0xe8);
  expect(point.registers, [0]);
  expect(point.saved, {0: 8});
  expect(point.slots, isEmpty);
}

void _scaled() {
  const id = Declaration(library: 'test', name: 'scale');
  final f = WordBuilder(id), b = f.block(2);
  final [x, y] = b.parameters;
  final product = b.add(MulI64(x, b.number(3)));
  b.end = Return(b.add(AddI64(product, y)));
  final code = compileFunction(f.finish(), id.name, (d) => d.name).code;
  // LEA RDI, [RDI + 2*RDI]
  expect(code.take(4), [0x48, 0x8d, 0x3c, 0x7f]);
}

void _signChoice() {
  List<int> body({bool reverse = false, bool invert = false}) {
    const id = Declaration(library: 'test', name: 'choose');
    final f = WordBuilder(id);
    final b = f.block(2);
    final [x, y] = b.parameters;
    final z = b.add(AddI64(x, y)), zero = b.number(0);
    final negative = b.add(
      reverse ? SignedLessI64(zero, z) : SignedLessI64(z, zero),
    );
    b.end = Return(b.add(SelectI64(negative, invert ? z : y, invert ? y : z)));
    return compileFunction(f.finish(), id.name, (d) => d.name).code;
  }

  // MAX + 1 is negative despite OF. MIN + (-1) is positive despite OF.
  const add = [0x48, 0x89, 0xf8, 0x48, 0x01, 0xf0];
  expect(body(), [...add, 0x48, 0x0f, 0x48, 0xc6, 0xc3]); // CMOVS
  expect(body(invert: true), [...add, 0x48, 0x0f, 0x49, 0xc6, 0xc3]); // CMOVNS
  // The opposite ordering must also distinguish equality.
  final reversed = body(reverse: true);
  expect(reversed.skip(reversed.length - 4), [0x0f, 0x4f, 0xc6, 0xc3]); // CMOVG
}

void _integerTests() {
  test('selection can use the sign of a wrapped addition', _signChoice);
  test(
    'an immediate left operand compares in reversed order',
    _reversedImmediate,
  );
  test('one division supplies a quotient and its own remainder', () {
    const id = Declaration(library: 'test', name: 'digits');
    final f = WordBuilder(id), b = f.block(1);
    final x = b.parameters.single, base = b.number(10);
    final q = b.add(UnsignedDivideI64(x, base));
    final r = b.add(SubProductI64(x, q, base));
    b.end = Return(b.add(AddI64(q, r)));
    final bytes = compileFunction(f.finish(), id.name, (d) => d.name).code;
    // DIV R11 leaves both RAX and RDX ready for ADD.
    expect(bytes.skip(bytes.length - 7), [
      0x49,
      0xf7,
      0xf3,
      0x48,
      1,
      0xd0,
      0xc3,
    ]);
  });

  test('the base and scaled index can name the same factor', _scaled);

  test('a known shift count leaves the fourth argument in RCX', () {
    const id = Declaration(library: 'test', name: 'shift');
    final f = WordBuilder(id), b = f.block(4);
    final shifted = b.add(ShiftLeftI64(b.parameters.first, b.number(66)));
    b.end = Return(b.add(XorI64(shifted, b.parameters.last)));
    final expected = X64Assembler()
      ..mov(X64Assembler.rax, X64Assembler.rdi)
      ..shiftImmediate(.shl, X64Assembler.rax, 2)
      ..binary(.xor, X64Assembler.rax, X64Assembler.rcx)
      ..ret();
    expect(
      compileFunction(f.finish(), id.name, (d) => d.name).code,
      expected.finish().text.bytes,
    );
  });

  test('a shared multiplicand and addend need only the shift', () {
    const id = Declaration(library: 'test', name: 'scaled');
    final f = WordBuilder(id), b = f.block(1);
    final x = b.parameters.single;
    final product = b.add(MulI64(x, b.number(15)));
    b.end = Return(b.add(AddI64(product, x)));
    final code = compileFunction(f.finish(), id.name, (d) => d.name);
    final expected = X64Assembler()
      ..mov(X64Assembler.rax, X64Assembler.rdi)
      ..shiftImmediate(.shl, X64Assembler.rax, 4)
      ..ret();
    expect(code.code, expected.finish().text.bytes);
  });

  test('an unobserved product and offset share a single address', () {
    const id = Declaration(library: 'test', name: 'update');
    final f = WordBuilder(id), b = f.block(1);
    final x = b.parameters.single;
    final product = b.add(MulI64(x, b.number(5)));
    final value = b.add(AddI64(product, b.number(-3)));
    b.end = Return(b.add(AndI64(value, b.number(255))));
    // LEA RAX, [RDI + 4*RDI - 3], MOVZX EAX, AL, RET.
    expect(compileFunction(f.finish(), id.name, (d) => d.name).code, [
      0x48,
      0x8d,
      0x44,
      0xbf,
      0xfd,
      0x0f,
      0xb6,
      0xc0,
      0xc3,
    ]);
  });
}

void _byteMask() {
  // REX selects DIL instead of BH. Only the 64-bit form extends
  // the sign of the 32-bit mask through the top half of the word.
  for (final (mask, instruction) in [
    (63, [0x40, 0xf6, 0xc7, 0x3f]), // TEST DIL, 63
    (256, [0xf7, 0xc7, 0, 1, 0, 0]), // TEST EDI, 256
    (-1, [0x48, 0xf7, 0xc7, 0xff, 0xff, 0xff, 0xff]), // TEST RDI, -1
  ]) {
    const id = Declaration(library: 'test', name: 'pick');
    final f = WordBuilder(id), b = f.block(2);
    final [x, y] = b.parameters;
    final zero = b.number(0);
    final bits = b.add(AndI64(x, b.number(mask)));
    final check = b.add(EqualI64(bits, zero));
    b.end = Return(b.add(SelectI64(check, zero, y)));
    final code = compileFunction(f.finish(), id.name, (d) => d.name).code;
    // XOR EAX, EAX must precede TEST. CMOVNE RAX, RSI consumes ZF.
    expect(code, [0x31, 0xc0, ...instruction, 0x48, 0x0f, 0x45, 0xc6, 0xc3]);
  }
}

void _countedChoice() {
  List<int> body({required bool zero, required bool counts}) {
    const id = Declaration(library: 'test', name: 'count');
    final f = WordBuilder(id), b = f.block(2);
    final [x, n] = b.parameters;
    final next = b.add(AddI64(n, b.number(1)));
    final test = zero ? b.add(EqualI64(x, b.number(0))) : x;
    b.end = Return(
      b.add(SelectI64(test, counts ? next : n, counts ? n : next)),
    );
    return compileFunction(f.finish(), id.name, (d) => d.name).code;
  }

  // CMP RDI, 1 borrows only for zero. MOV keeps the carry.
  const test = [0x48, 0x83, 0xff, 0x01, 0x48, 0x89, 0xf0];
  const adc = [0x48, 0x83, 0xd0, 0x00], sbb = [0x48, 0x83, 0xd8, 0xff];
  for (final zero in [true, false]) {
    for (final counts in [true, false]) {
      expect(body(zero: zero, counts: counts), [
        ...test,
        ...zero == counts ? adc : sbb,
        0xc3,
      ]);
    }
  }
}

/// The argument stays as it is, and only the last mask needs all 64 bits.
void _maskedBranch() {
  const fn = Declaration(library: 'test', name: 'flagged');
  for (final (mask, bytes) in [
    (8, [0x40, 0xf6, 0xc7, 0x08, 0x74]), // TEST DIL, 8; JE
    (0x100, [0xf7, 0xc7, 0x00, 0x01, 0x00, 0x00, 0x74]), // TEST EDI, 256; JE
    (1 << 40, [0x48, 0x0f, 0xba, 0xe7, 40, 0x73]), // BT RDI, 40; JAE
  ]) {
    for (final inverted in [false, true]) {
      final f = WordBuilder(fn), b = f.block(1), set = f.block();
      final clear = f.block(), n = b.parameters.single;
      final masked = b.add(AndI64(n, b.number(mask)));
      b.end = inverted
          ? Branch(
              b.add(EqualI64(masked, b.number(0))),
              clear.edge(),
              set.edge(),
            )
          : Branch(masked, set.edge(), clear.edge());
      set.end = Return(set.number(7));
      clear.end = Return(clear.number(9));
      final code = compileFunction(f.finish(), fn.name, (d) => d.name).code;
      expect(code.take(bytes.length), bytes);
    }
  }
}

void _reversedImmediate() {
  const fn = Declaration(library: 'test', name: 'positive');
  final f = WordBuilder(fn), b = f.block(1);
  final n = b.parameters.single;
  final above = b.add(SignedLessI64(b.number(0), n));
  b.end = Return(b.add(SelectI64(above, n, b.number(0))));
  final code = compileFunction(f.finish(), fn.name, (d) => d.name);
  const rax = X64Assembler.rax, rdi = X64Assembler.rdi;
  final expected = X64Assembler()
    ..test(rdi, rdi)
    ..moveIf(.greater, rax, rdi)
    ..ret();
  // XOR EAX, EAX clears the result before the flags are set.
  expect(code.code, [0x31, 0xc0, ...expected.finish().text.bytes]);
}

void _difference() {
  const id = Declaration(library: 'test', name: 'ratio');
  final f = WordBuilder(id);
  final b = f.block(3);
  final [x, y, z] = b.parameters;
  final difference = b.add(BinaryF64(.subtract, z, y));
  b.end = Return(b.add(BinaryF64(.divide, x, difference)));
  final body = f.finish(
    signature: const CallSignature(doubles: {0, 1, 2}, returnsDouble: true),
  );
  // SUBSD XMM2,XMM1 and DIVSD XMM0,XMM2. XMM0 stays live through SUBSD.
  final code = compileFunction(body, id.name, (d) => d.name).code;
  expect(code, [0xf2, 0xf, 0x5c, 0xd1, 0xf2, 0xf, 0x5e, 0xc2, 0xc3]);
}

void _constantFactor() {
  const id = Declaration(library: 'test', name: 'scaled');
  final f = WordBuilder(id);
  final b = f.block(1);
  final factor = b.add(ConstI64(0x3ff0000080000001));
  b.end = Return(b.add(BinaryF64(.multiply, factor, b.parameters.single)));
  final body = f.finish(
    signature: const CallSignature(doubles: {0}, returnsDouble: true),
  );
  // MULSD XMM0,[RIP+factor].
  final code = compileFunction(body, id.name, (d) => d.name);
  expect(code.code, [0xf2, 0xf, 0x59, 5, 0, 0, 0, 0, 0xc3]);
  expect(doubleConstant(code.relocations.single.symbol), [
    ...[1, 0, 0, 0x80, 0, 0, 0xf0, 0x3f],
  ]);
}
