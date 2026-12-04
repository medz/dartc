import 'dart:typed_data';

import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/lir.dart';
import 'package:test/test.dart';

import '../lir/support.dart';

void main() {
  void rejects(String what, LirModule module) => test('reports $what', () {
    expect(
      () => emitCode(module),
      throwsA(
        isA<EmitUnsupported>().having((e) => '$e', 'text', contains(what)),
      ),
    );
  });

  rejects(
    'e: LirType.ref',
    LirModule(externals: [LirExternal('e', LirSignature([], .ref))]),
  );

  LirModule ending(
    LirTerminator Function(LirBlock entry) end, [
    List<LirBlock> more = const [],
  ]) {
    final entry = LirBlock([.i64]);
    entry.end(end(entry));
    return LirModule(
      functions: [
        LirFunction('f', LirSignature([.i64]), [entry, ...more]),
        function('g', [], null, (_, _) => null),
      ],
    );
  }

  rejects(
    'f: no function .throw',
    ending((entry) {
      final none = entry.add(ConstNull());
      return Throw(none, none);
    }),
  );
  final normal = LirBlock([.ref])..end(Return());
  final handler = LirBlock([.ref, .ref])..end(Return());
  rejects(
    'f: no function .allocate',
    ending(
      (entry) => Invoke(
        Alloc(entry.parameters.single),
        LirEdge(normal),
        LirEdge(handler),
      ),
      [normal, handler],
    ),
  );

  test('refuses an invalid module', () {
    final module = LirModule(
      functions: [LirFunction('f', LirSignature([]), [])],
    );
    expect(() => emitCode(module), throwsA(isA<LirError>()));
  });

  test(
    'isolate loads can fold while other uses keep the address',
    _isolateLoads,
  );

  test('branches directly on equality with zero', () {
    final entry = LirBlock([.i64]), zero = LirBlock(), other = LirBlock();
    final condition = entry.add(
      Compare(.eq, entry.parameters.single, entry.add(ConstInt(0))),
    );
    entry.end(Branch(condition, LirEdge(zero), LirEdge(other)));
    zero.end(Return(zero.add(ConstInt(1))));
    other.end(Return(other.add(ConstInt(2))));
    final module = LirModule(
      functions: [
        LirFunction('f', LirSignature([.i64], .i64), [entry, zero, other]),
      ],
    );
    final arm = ByteData.sublistView(emitCode(module).text);
    expect([
      for (var i = 0; i < arm.lengthInBytes; i += 4)
        if (arm.getUint32(i, .little) & 0xfe000000 == 0xb4000000) i,
    ], hasLength(1));
    final x64 = emitCode(module, target: .linuxX64).text;
    expect([
      for (var i = 0; i + 2 < x64.length; i++)
        if (x64[i] & 0xf8 == 0x48 && x64[i + 1] == 0x85) i,
    ], hasLength(1));
  });

  test('an unchecked register-only leaf returns without a stack frame', () {
    final module = LirModule(
      functions: [
        function('leaf', [], null, (_, _) => null),
        function('frame', [], .i64, (block, _) => block.add(FrameAddress())),
      ],
    );
    final arm = emitCode(module);
    final x64 = emitCode(module, target: .linuxX64);
    expect(arm.text.take(arm.functions['frame']!), [0xc0, 0x03, 0x5f, 0xd6]);
    expect(x64.text.take(x64.functions['frame']!), [0xc3]);
    expect(arm.text.length - arm.functions['frame']!, greaterThan(8));
    expect(x64.text.length - x64.functions['frame']!, greaterThan(4));
  });
  test('checked early returns share overflow handling and defer the frame', () {
    final entry = LirBlock([.i64]), quick = LirBlock(), slow = LirBlock();
    final value = entry.parameters.single, noArgs = LirSignature([]);
    entry.end(Branch(value, LirEdge(quick), LirEdge(slow)));
    quick.end(Return(value));
    slow.add(Call('work', noArgs, []));
    slow.end(Return(value));
    final module = LirModule(
      functions: [
        LirFunction('f', LirSignature([.i64], .i64), [
          entry,
          quick,
          slow,
        ], checksStack: true),
        LirFunction('work', noArgs, [
          LirBlock()..end(Return()),
        ], checksStack: true),
        function(stackOverflowSymbol, [], null, (_, _) => null),
      ],
      statics: [LirStatic(stackLimitSymbol, List.filled(8, 0), writable: true)],
    );
    final arm = emitCode(module), x64 = emitCode(module, target: .linuxX64);
    for (final code in [arm, x64]) {
      expect(
        code.relocations.where((r) => r.symbol == stackOverflowSymbol),
        hasLength(1),
      );
    }
    // Neither entry pushes its caller's frame pointer.
    expect(arm.text.take(4), isNot([0xfd, 0x7b, 0xbf, 0xa9]));
    expect(x64.text.first, isNot(0x55));
  });
}

void _isolateLoads() {
  final module = LirModule(
    functions: [
      function('read', [], .i64, (block, _) {
        final slot = block.add(SymbolAddress('slot'));
        final word = block.add(Load(.i64, slot, offset: 8));
        block.add(Store(.i64, slot, block.add(ConstInt(0)), offset: 16));
        return word;
      }),
    ],
    data: [LirData('slot', List.filled(24, 0), isolated: true)],
  );
  final arm = ByteData.sublistView(emitCode(module).text);
  const mask = 0xffffffe0;
  expect([
    for (var i = 0; i < arm.lengthInBytes; i += 4)
      if (arm.getUint32(i, .little) & mask == 0xf9400780) i,
  ], hasLength(1));
  final x64 = emitCode(module, target: .linuxX64).text;
  expect([
    for (var i = 0; i + 3 < x64.length; i++)
      if (x64[i] & 0xfb == 0x49 &&
          x64[i + 1] == 0x8b &&
          x64[i + 2] & 0xc7 == 0x47 &&
          x64[i + 3] == 8)
        i,
  ], hasLength(1));
}
