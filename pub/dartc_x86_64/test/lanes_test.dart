import 'package:dartc_x86_64/dartc_x86_64.dart';
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:test/test.dart';

void main() {
  test('lanes are read, combined and written at an index', () {
    // Each repeats RDX, loads from RDI plus RSI and stores there.
    for (final (operation, width, opcode) in [
      (LaneArithmetic.add, AccessWidth.byte, 0xfc),
      (LaneArithmetic.add, AccessWidth.half, 0xfd),
      (LaneArithmetic.add, AccessWidth.word32, 0xfe),
      (LaneArithmetic.add, AccessWidth.word, 0xd4),
      (LaneArithmetic.subtract, AccessWidth.byte, 0xf8),
      (LaneArithmetic.subtract, AccessWidth.half, 0xf9),
      (LaneArithmetic.subtract, AccessWidth.word32, 0xfa),
      (LaneArithmetic.subtract, AccessWidth.word, 0xfb),
      (LaneArithmetic.multiply, AccessWidth.half, 0xd5),
      (LaneArithmetic.and, AccessWidth.byte, 0xdb),
      (LaneArithmetic.or, AccessWidth.half, 0xeb),
      (LaneArithmetic.xor, AccessWidth.word32, 0xef),
      (LaneArithmetic.addFloating, AccessWidth.word, 0x58),
      (LaneArithmetic.subtractFloating, AccessWidth.word, 0x5c),
      (LaneArithmetic.multiplyFloating, AccessWidth.word, 0x59),
      (LaneArithmetic.divideFloating, AccessWidth.word, 0x5e),
      (LaneArithmetic.equal, AccessWidth.byte, 0x74),
      (LaneArithmetic.equal, AccessWidth.half, 0x75),
      (LaneArithmetic.equal, AccessWidth.word32, 0x76),
      (LaneArithmetic.greater, AccessWidth.byte, 0x64),
      (LaneArithmetic.greater, AccessWidth.half, 0x65),
      (LaneArithmetic.greater, AccessWidth.word32, 0x66),
    ]) {
      final f = WordBuilder(Declaration(library: 'test', name: 'lanes'));
      final b = f.block(3);
      final [base, by, word] = b.parameters;
      final all = b.add(RepeatLane(word, width));
      final lanes = b.add(LoadLanes(b.add(AddI64(base, by))));
      final made = b.add(BinaryLanes(operation, width, lanes, all));
      b
        ..add(StoreLanes(b.add(AddI64(base, by)), made))
        ..add(StoreLanes(base, all))
        ..end = Return(b.number(0));
      final code = compileFunction(f.finish(), 'lanes', (d) => d.name).code;
      final repeat = switch (width) {
        .byte => [0x66, 0x0f, 0x60, 0xc0, 0x66, 0x0f, 0x61, 0xc0, ..._lowest],
        .half => [0x66, 0x0f, 0x61, 0xc0, ..._lowest],
        .word32 => _lowest,
        .word => [0x66, 0x0f, 0x6c, 0xc0],
      };
      final expected = [
        ...[0x66, 0x48, 0x0f, 0x6e, 0xc2, ...repeat],
        ...[0x0f, 0x10, 0x0c, 0x37],
        ...[0x66, 0x0f, opcode, 0xc8],
        ...[0x0f, 0x11, 0x0c, 0x37],
      ];
      expect(code.take(expected.length), expected);
    }
  });

  _testProducts();
  _testCiphers();
  _testSigns();

  test('neighbours add up until there are two words', () {
    for (final (width, neighbours) in [
      (AccessWidth.byte, _bytes),
      (AccessWidth.half, _halves),
      (AccessWidth.word32, _units),
    ]) {
      final f = WordBuilder(Declaration(library: 'test', name: 'sum'));
      final b = f.block(1);
      final lanes = b.add(LoadLanes(b.parameters.single));
      b.end = Return(b.add(LaneWord(b.add(SumHalves(lanes, width)), 0)));
      final code = compileFunction(f.finish(), 'sum', (d) => d.name).code;
      final expected = [
        ...[0x0f, 0x10, 0x07],
        ...neighbours,
        ...[0x66, 0x48, 0x0f, 0x7e, 0xc0],
      ];
      expect(code.take(expected.length), expected);
    }
  });
}

void _testSigns() {
  test('one instruction takes the signs of all lanes', () {
    for (final (width, opcode) in [
      (AccessWidth.word32, [0x0f, 0x50]),
      (AccessWidth.word, [0x66, 0x0f, 0x50]),
    ]) {
      final f = WordBuilder(Declaration(library: 'test', name: 'signs'));
      final b = f.block(1);
      final lanes = b.add(LoadLanes(b.parameters.single));
      b.end = Return(b.add(LaneSigns(lanes, width)));
      final code = compileFunction(f.finish(), 'signs', (d) => d.name).code;
      final expected = [
        ...[0x0f, 0x10, 0x07],
        ...[...opcode, 0xc0],
      ];
      expect(code.take(expected.length), expected);
    }
  });
}

void _testCiphers() {
  test('instructions for ciphers have opcodes of four bytes', () {
    for (final (operation, code) in [
      (LaneArithmetic.takeBytes, [0x38, 0x00]),
      (LaneArithmetic.aesRound, [0x38, 0xdc]),
      (LaneArithmetic.aesLastRound, [0x38, 0xdd]),
      (LaneArithmetic.polynomialLow, [0x3a, 0x44]),
      (LaneArithmetic.polynomialHigh, [0x3a, 0x44]),
    ]) {
      final f = WordBuilder(Declaration(library: 'test', name: 'ciphers'));
      final b = f.block(2);
      final [at, other] = b.parameters;
      final left = b.add(LoadLanes(at)), right = b.add(LoadLanes(other));
      b
        ..add(StoreLanes(at, b.add(BinaryLanes(operation, .word, left, right))))
        ..end = Return(b.number(0));
      final made = compileFunction(f.finish(), 'ciphers', (d) => d.name).code;
      expect(made.sublist(0, 12), [
        ...[0x0f, 0x10, 0x07, 0x0f, 0x10, 0x0e],
        ...[0x66, 0x0f, ...code, 0xc1],
        switch (operation) {
          .polynomialLow => 0,
          .polynomialHigh => 0x11,
          _ => 0x0f, // The next instruction.
        },
      ]);
    }
  });
}

void _testProducts() {
  test('lanes of 32 bits are multiplied in two halves', () {
    final f = WordBuilder(Declaration(library: 'test', name: 'square'));
    final b = f.block(1), base = b.parameters.single;
    final lanes = b.add(LoadLanes(base));
    b
      ..add(
        StoreLanes(base, b.add(BinaryLanes(.multiply, .word32, lanes, lanes))),
      )
      ..end = Return(b.number(0));
    final code = compileFunction(f.finish(), 'square', (d) => d.name).code;
    final products = [
      for (var i = 0; i + 2 < code.length; i++)
        if (code[i] == 0x0f && code[i + 1] == 0xf4) i,
    ];
    expect(products, hasLength(2));
  });
}

/// PSHUFD, which repeats the lowest four bytes.
const _lowest = [0x66, 0x0f, 0x70, 0xc0, 0x00];

/// Each works on XMM0 and copies it to XMM14 first. A shift tells which part of
/// a pair goes to the other one.
const _units = [
  ...[0x44, 0x0f, 0x28, 0xf0],
  ...[0x66, 0x41, 0x0f, 0x73, 0xd6, 32],
  ...[0x66, 0x0f, 0x73, 0xf0, 32],
  ...[0x66, 0x0f, 0x73, 0xd0, 32],
  ...[0x66, 0x41, 0x0f, 0xd4, 0xc6],
];
const _halves = [
  ...[0x44, 0x0f, 0x28, 0xf0],
  ...[0x66, 0x41, 0x0f, 0x72, 0xd6, 16],
  ...[0x66, 0x0f, 0x72, 0xf0, 16],
  ...[0x66, 0x0f, 0x72, 0xd0, 16],
  ...[0x66, 0x41, 0x0f, 0xfe, 0xc6],
  ..._units,
];

/// PXOR and PSADBW.
const _bytes = [0x66, 0x45, 0x0f, 0xef, 0xf6, 0x66, 0x41, 0x0f, 0xf6, 0xc6];
