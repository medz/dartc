import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart';
import 'package:test/test.dart';

void main() {
  test('a double stored as a word can feed a square root', () {
    const fn = (library: 'test', name: 'root');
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
      ..floatToBits(X64Assembler.r11, 0)
      ..store(X64Assembler.r11, at)
      ..load(X64Assembler.rax, at)
      ..bitsToFloat(15, X64Assembler.rax)
      ..sse(.sqrtsd, 0, 15)
      ..ret();
    expect(code.code, expected.finish().text.bytes);
  });

  test('only a matching result register permits a tail jump', () {
    const fn = (library: 'test', name: 'forward');
    const callee = (library: 'test', name: 'callee');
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

void _branchRoots() {
  const fn = (library: 'test', name: 'f');
  const collect = (library: 'test', name: 'collect');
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
