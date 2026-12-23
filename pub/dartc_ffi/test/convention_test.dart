import 'package:dartc_ffi/dartc_ffi.dart';
import 'package:test/test.dart';

const _byte = NativeInteger(1, isSigned: false);
const _word = NativeInteger(8, isSigned: true);
const _number = NativeFloating(8);
const _single = NativeFloating(4);
final _vector = NativeCompound('Vector')
  ..define([const NativeArray(_single, 3)]);
final _choice = NativeCompound('Choice', isUnion: true)
  ..define([_number, _word]);
final _mixed = NativeCompound('Pair')..define([_number, _choice]);
final _packed = NativeCompound('Packed', packing: 1)..define([_byte, _word]);
final _large = NativeCompound('Large')..define([_mixed, _word]);

void main() {
  test('the target selects homogeneous members or merged eightbytes', () {
    final signature = NativeSignature([_vector, _packed], _mixed);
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
      ...List.filled(5, _word),
      _mixed,
      ...List.filled(8, _number),
      _large,
    ], _large);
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
      ...List.filled(8, _word),
      ...List.filled(8, _number),
      _byte,
      _byte,
      _packed,
      _byte,
      _vector,
      _byte,
    ], _word);
    List<int?> offsets(CAbi abi) => [
      for (final p in abi.classify(signature)!.arguments.skip(16)) p.stack,
    ];
    expect(offsets(CAbi.darwinArm64), [0, 1, 8, 24, 28, 40]);
    expect(offsets(CAbi.aapcs64), [0, 8, 16, 32, 40, 56]);
  });

  test('on Windows each value takes the slot of its position', _slots);
  test('Windows on ARM64 passes no variable argument as a double', _words);
}

void _slots() {
  final small = NativeCompound('Small')..define([_single, _single]);
  final signature = NativeSignature(
    [_word, _number, small, _mixed, _single],
    _large,
    fixedCount: 4,
  );
  final call = NativeTypes(.windowsX64).abi.classify(signature)!;
  expect(call.result.indirect, isTrue);
  final arguments = call.arguments;
  expect(arguments.take(3).map((p) => p.floating), [
    [false],
    [true],
    [false],
  ]);
  expect(arguments.map((p) => p.stack), [null, null, null, 32, 40]);
  expect(arguments.map((p) => p.indirect), [false, false, false, true, false]);
  expect(call.arguments.last.type.size, 8);
  expect(call.stackBytes, 48);
  final short = NativeTypes(.windowsX64).abi
      .classify(NativeSignature([_word], small))!;
  expect(short.result.floating, [false]);
  expect(short.stackBytes, 32);
}

void _words() {
  final pair = NativeCompound('Pair')..define([_number, _number]);
  final abi = NativeTypes(.windowsArm64).abi;
  expect(
    abi
        .classify(NativeSignature([_number, pair], pair))!
        .arguments
        .map((p) => p.floating),
    [
      [true],
      [true, true],
    ],
  );
  final call = abi.classify(
    NativeSignature(
      [_number, _single, pair, _large, _word, _word, _word, _number, pair],
      pair,
      fixedCount: 1,
    ),
  )!;
  expect(call.result.floating, [true, true]);
  expect(call.arguments.map((p) => p.floating.length), [
    ...[1, 1, 2, 1, 1, 1, 1],
    ...[0, 0],
  ]);
  expect(call.arguments.expand((p) => p.floating), everyElement(isFalse));
  expect(call.arguments[1].type.size, 8);
  expect(call.arguments[3].indirect, isTrue);
  expect(call.arguments.skip(7).map((p) => p.stack), [0, 8]);
  expect(call.stackBytes, 32);
  // The last register would have one half of the pair.
  final torn = [for (var i = 0; i < 7; i++) _word, pair];
  expect(abi.classify(NativeSignature(torn, _word, fixedCount: 7)), isNull);
}
