import 'dart:typed_data';

import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/src/emit/arm64/assembler.dart';
import 'package:dartc_compiler/src/emit/arm64/machine.dart';
import 'package:test/test.dart';

void main() {
  test('ARM64 dispatch calls switch forms past the backwards BL limit', () {
    const limit = 1 << 27;
    const stubs = {'stub': 4 - limit};
    final signature = LirSignature(const [.ref]);

    // Model the displacement without emitting 128 MiB of padding.
    final near = Arm64Assembler()..breakpoint();
    Arm64Machine(near, stubs).call('stub', signature);
    expect(near.offset, 8);
    expect(_words(near).skip(1), [0x94000000]);
    expect(_relocations(near), [(4, 'call26', 'stub')]);

    final far = Arm64Assembler()
      ..breakpoint()
      ..breakpoint();
    Arm64Machine(far, stubs).call('stub', signature);
    expect(far.offset, 20);
    expect(_words(far).skip(2), [0x90000008, 0x91000108, 0xd63f0100]);
    expect(_relocations(far), [
      (8, 'page21', 'stub'),
      (12, 'pageOffset12', 'stub'),
    ]);
  });

  test('dispatch stubs keep the caller return address on both targets', () {
    final signature = LirSignature(const [.ref]);
    final caller = LirBlock(signature.parameters);
    caller.add(Call('stub', signature, caller.parameters));
    caller.end(Return());
    final stub = LirBlock(signature.parameters)..end(Return());
    final module = LirModule(
      functions: [
        LirFunction('caller', signature, [caller]),
        LirFunction(
          'stub',
          signature,
          [stub],
          dispatchStub: (table: '.dispatch', row: 0, smallIntegerClass: null),
        ),
      ],
      tables: [
        LirTable('.dispatch', ['caller']),
      ],
    );

    final arm = emitCode(module), x64 = emitCode(module, target: .linuxX64);
    expect(arm.functions['stub'], lessThan(arm.functions['caller']!));
    expect(x64.functions['stub'], greaterThan(x64.functions['caller']!));
    for (final code in [arm, x64]) {
      final call = code.relocations.singleWhere((r) => r.kind.isCall);
      expect(call.symbol, 'stub');
      expect(code.stackMaps.single.returnOffset, call.offset + 4);
    }
  });
}

List<int> _words(Arm64Assembler assembler) {
  final bytes = ByteData.sublistView(assembler.finish());
  return [
    for (var at = 0; at < bytes.lengthInBytes; at += 4)
      bytes.getUint32(at, .little),
  ];
}

Iterable<(int, String, String)> _relocations(Arm64Assembler assembler) =>
    assembler.relocations.map((r) => (r.offset, r.kind.name, r.symbol));
