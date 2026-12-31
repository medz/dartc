import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart';
import 'package:test/test.dart';

void _isolateSwap() {
  const id = Declaration(library: 'test', name: 'entry');
  final f = WordBuilder(id), b = f.block(1);
  final outer = b.add(SwapIsolate(b.parameters.single));
  b.add(SwapIsolate(outer));
  b.end = Return(b.number(0));
  final code = compileFunction(
    f.finish(),
    id.name,
    (d) => d.name,
    isolated: {'words': 8},
  ).code;
  // MOV RAX, R15; MOV R15, RDI; MOV R15, RAX; XOR EAX, EAX; RET. Nothing
  // reads what the second swap takes out.
  expect(code, [
    ...[0x4c, 0x89, 0xf8],
    ...[0x49, 0x89, 0xff],
    ...[0x49, 0x89, 0xc7],
    ...[0x31, 0xc0, 0xc3],
  ]);
}

/// Puts a record first in a list that threads share.
void _exchangeLoop() {
  const id = Declaration(library: 'test', name: 'push');
  final f = WordBuilder(id), b = f.block(2), again = f.block();
  final done = f.block();
  final [place, record] = b.parameters;
  b.end = Jump(again.edge());
  final first = again.add(LoadWord(place, .word));
  again.add(StoreWord(record, first, .word, 16));
  final found = again.add(CallDirect(compareExchange, [place, first, record]));
  again.end = Branch(
    again.add(EqualI64(found, first)),
    done.edge(),
    again.edge(),
  );
  done.end = Return(done.number(0));
  for (final abi in X64Abi.values) {
    final code = compileFunction(f.finish(), 'push', (d) => d.name, abi: abi);
    // LOCK CMPXCHG leaves its operands, so nothing is saved for it and there
    // is no frame: no PUSH, no POP and no store but that to the record.
    expect(code.code, abi == .systemV ? _pushed : _pushedOnWindows);
  }
}

const _pushed = [
  ...[0x48, 0x89, 0xf2], // MOV RDX, RSI
  ...[0x48, 0x8b, 0x37], // MOV RSI, [RDI]
  ...[0x48, 0x89, 0x72, 0x10], // MOV [RDX + 16], RSI
  ...[0x48, 0x89, 0xf0], // MOV RAX, RSI
  ...[0xf0, 0x48, 0x0f, 0xb1, 0x17], // LOCK CMPXCHG [RDI], RDX
  ...[0x48, 0x39, 0xf0, 0x75, 0xec], // CMP RAX, RSI; JNE
  ...[0x31, 0xc0, 0xc3], // XOR EAX, EAX; RET
];

const _pushedOnWindows = [
  ...[0x49, 0x89, 0xd0], // MOV R8, RDX
  ...[0x48, 0x8b, 0x11], // MOV RDX, [RCX]
  ...[0x49, 0x89, 0x50, 0x10], // MOV [R8 + 16], RDX
  ...[0x48, 0x89, 0xd0], // MOV RAX, RDX
  ...[0xf0, 0x4c, 0x0f, 0xb1, 0x01], // LOCK CMPXCHG [RCX], R8
  ...[0x48, 0x39, 0xd0, 0x75, 0xec], // CMP RAX, RDX; JNE
  ...[0x31, 0xc0, 0xc3], // XOR EAX, EAX; RET
];

void main() {
  test('an exchange in a loop saves no register', _exchangeLoop);
  test('an entry keeps the isolate it leaves where it is read', _isolateSwap);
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
