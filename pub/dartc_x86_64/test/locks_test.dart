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

void main() {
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
