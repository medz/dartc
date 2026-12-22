import 'package:dartc_ffi/dartc_ffi.dart';
import 'package:test/test.dart';

void main() {
  const byte = NativeInteger(1, isSigned: false);
  const word = NativeInteger(8, isSigned: true);
  const number = NativeFloating(8);
  const single = NativeFloating(4);
  final vector = NativeCompound('Vector')
    ..define([const NativeArray(single, 3)]);
  final choice = NativeCompound('Choice', isUnion: true)
    ..define([number, word]);
  final mixed = NativeCompound('Pair')..define([number, choice]);
  final packed = NativeCompound('Packed', packing: 1)..define([byte, word]);
  final large = NativeCompound('Large')..define([mixed, word]);

  test('the target selects homogeneous members or merged eightbytes', () {
    final signature = NativeSignature([vector, packed], mixed);
    final sysV = NativeTypes(.linuxX64).abi.classify(signature)!;
    // The nested union merges into INTEGER, even when the double is first.
    expect(sysV.result.floating, [true, false]);
    expect(sysV.arguments.first.floating, [true, true]);
    expect(sysV.arguments.last.stack, 0);
    for (final types in [NativeTypes(.macosArm64), NativeTypes(.linuxArm64)]) {
      final arm = types.abi.classify(signature)!;
      expect(arm.result.floating, [false, false]);
      expect(arm.arguments.first.floating, [true, true, true]);
      expect(arm.arguments.first.stride, 4);
      expect(arm.arguments.last.floating, [false, false]);
    }
  });

  test('the hidden result consumes RDI or the dedicated x8', () {
    final signature = NativeSignature([
      ...List.filled(5, word),
      mixed,
      ...List.filled(8, number),
      large,
    ], large);
    final sysV = CAbi.sysvX64.classify(signature)!;
    expect(sysV.result.indirect, isTrue);
    // The failed GP assignment also releases the tentative SSE register.
    expect(sysV.arguments[5].stack, 0);
    expect(sysV.arguments[13].floating, [true]);
    expect(sysV.arguments.last.stack, 16);
    expect(sysV.stackBytes, 48);
    final arm = CAbi.aapcs64.classify(signature)!;
    expect(arm.result.indirect, isTrue);
    expect(arm.arguments.last.indirect, isTrue);
    expect(arm.stackBytes, 0);
  });

  test('AArch64 stack layout depends on the platform', () {
    final signature = NativeSignature([
      ...List.filled(8, word),
      ...List.filled(8, number),
      byte,
      byte,
      packed,
      byte,
      vector,
      byte,
    ], word);
    List<int?> offsets(CAbi abi) => [
      for (final p in abi.classify(signature)!.arguments.skip(16)) p.stack,
    ];
    expect(offsets(CAbi.darwinArm64), [0, 1, 8, 24, 28, 40]);
    expect(offsets(CAbi.aapcs64), [0, 8, 16, 32, 40, 56]);
  });

  test('on Windows each value takes the slot of its position', () {
    final small = NativeCompound('Small')..define([single, single]);
    final signature = NativeSignature(
      [word, number, small, mixed, single],
      large,
      fixedCount: 4,
    );
    final call = CAbi.windowsX64.classify(signature)!;
    expect(call.result.indirect, isTrue);
    final arguments = call.arguments;
    expect(arguments.take(3).map((p) => p.floating), [
      [false],
      [true],
      [false],
    ]);
    expect(arguments.map((p) => p.stack), [null, null, null, 32, 40]);
    expect(arguments.map((p) => p.indirect), [
      false,
      false,
      false,
      true,
      false,
    ]);
    expect(call.arguments.last.type.size, 8);
    expect(call.stackBytes, 48);
    final short = CAbi.windowsX64.classify(NativeSignature([word], small))!;
    expect(short.result.floating, [false]);
    expect(short.stackBytes, 32);
  });
}
