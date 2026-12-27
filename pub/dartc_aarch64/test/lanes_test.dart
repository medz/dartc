import 'dart:typed_data';

import 'package:dartc_aarch64/dartc_aarch64.dart';
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:test/test.dart';

void main() {
  test('lanes are read, combined and written at an index', _combined);

  test('a round of AES takes several instructions', _ciphers);

  test('a round of AES keeps the other values', _crowdedRounds);

  test('vectors are read and written at the index of an element', _indexed);

  test('lanes of 16 and 32 bits are shifted by a number', _shifts);

  test('neighbours add up until there are two words', _sums);

  test('the signs of all lanes come side by side', _signs);
  test('a choice of lanes writes over one of what it reads', _choices);

  test('a choice of units keeps the other values', _shuffles);
}

void _combined() {
  // Each repeats X2, loads from X0 plus X1 and stores there.
  for (final (operation, width, repeat, combine) in [
    (LaneArithmetic.add, AccessWidth.byte, 0x4e010c40, 0x4e208421),
    (LaneArithmetic.add, AccessWidth.half, 0x4e020c40, 0x4e608421),
    (LaneArithmetic.add, AccessWidth.word32, 0x4e040c40, 0x4ea08421),
    (LaneArithmetic.add, AccessWidth.word, 0x4e080c40, 0x4ee08421),
    (LaneArithmetic.subtract, AccessWidth.byte, 0x4e010c40, 0x6e208421),
    (LaneArithmetic.subtract, AccessWidth.half, 0x4e020c40, 0x6e608421),
    (LaneArithmetic.subtract, AccessWidth.word32, 0x4e040c40, 0x6ea08421),
    (LaneArithmetic.subtract, AccessWidth.word, 0x4e080c40, 0x6ee08421),
    (LaneArithmetic.multiply, AccessWidth.half, 0x4e020c40, 0x4e609c21),
    (LaneArithmetic.multiply, AccessWidth.word32, 0x4e040c40, 0x4ea09c21),
    (LaneArithmetic.and, AccessWidth.byte, 0x4e010c40, 0x4e201c21),
    (LaneArithmetic.or, AccessWidth.half, 0x4e020c40, 0x4ea01c21),
    (LaneArithmetic.xor, AccessWidth.word32, 0x4e040c40, 0x6e201c21),
    (LaneArithmetic.addFloating, AccessWidth.word, 0x4e080c40, 0x4e60d421),
    (LaneArithmetic.subtractFloating, AccessWidth.word, 0x4e080c40, 0x4ee0d421),
    (LaneArithmetic.multiplyFloating, AccessWidth.word, 0x4e080c40, 0x6e60dc21),
    (LaneArithmetic.divideFloating, AccessWidth.word, 0x4e080c40, 0x6e60fc21),
    (LaneArithmetic.equal, AccessWidth.word32, 0x4e040c40, 0x6ea08c21),
    (LaneArithmetic.greater, AccessWidth.word, 0x4e080c40, 0x4ee03421),
    (LaneArithmetic.greaterUnsigned, AccessWidth.byte, 0x4e010c40, 0x6e203421),
    // FCMGT and FCMGE with the operands exchanged.
    (LaneArithmetic.lessFloating, AccessWidth.word, 0x4e080c40, 0x6ee1e401),
    (
      LaneArithmetic.lessOrEqualFloating,
      AccessWidth.word,
      0x4e080c40,
      0x6e61e401,
    ),
  ]) {
    const v = ValueId.new, base = ValueId(0), by = ValueId(1);
    final block = BasicBlock<WordOp>(
      const BlockId(0),
      [base, by, v(2)],
      [
        (v(3), RepeatLane(v(2), width)),
        (v(4), AddI64(base, by)),
        (v(5), LoadLanes(v(4))),
        (v(6), BinaryLanes(operation, width, v(5), v(3))),
        (v(7), AddI64(base, by)),
        (v(8), StoreLanes(v(7), v(6))),
        (v(9), StoreLanes(base, v(3))),
      ],
      Return(by),
    );
    final f = LirFunction(Declaration(library: 'test', name: 'lanes'), [block]);
    final code = compileFunction(f, 'lanes', (d) => d.name).code;
    final words = ByteData.sublistView(code);
    expect(
      [for (var i = 0; i < 16; i += 4) words.getUint32(i, .little)],
      [repeat, 0x3ce16801, combine, 0x3ca16801],
    );
  }
}

void _ciphers() {
  for (final (operation, opcodes) in [
    (LaneArithmetic.takeBytes, [0x4e010000]), // TBL
    (LaneArithmetic.polynomialLow, [0x0ee1e000]), // PMULL
    (LaneArithmetic.polynomialHigh, [0x4ee1e000]), // PMULL2
    (LaneArithmetic.aesKeyedRound, [0x4e284820, 0x4e286800]), // AESE, AESMC
    (LaneArithmetic.aesKeyedLastRound, [0x4e284820]),
  ]) {
    const v = ValueId.new;
    final block = BasicBlock<WordOp>(
      const BlockId(0),
      [v(0), v(1)],
      [
        (v(2), LoadLanes(v(0))),
        (v(3), LoadLanes(v(1))),
        (v(4), BinaryLanes(operation, .word, v(2), v(3))),
        (v(5), StoreLanes(v(0), v(4))),
      ],
      Return(v(0)),
    );
    final f = LirFunction(Declaration(library: 'test', name: 'cipher'), [
      block,
    ]);
    final code = compileFunction(f, 'cipher', (d) => d.name).code;
    final words = ByteData.sublistView(code);
    expect([
      for (var i = 0; i < opcodes.length; i++)
        words.getUint32(8 + 4 * i, .little),
    ], opcodes);
  }
}

/// Whatever is read again later and whatever is on the stack, a round changes no
/// other value than its result.
void _crowdedRounds() {
  const v = ValueId.new;
  var spilled = 0;
  for (final count in [2, 8, 29, 30, 31, 40]) {
    for (final (left, right) in [(0, 1), (1, 0), (0, count - 1), (0, 0)]) {
      for (final unread in [
        <int>{},
        {left},
        {right},
        {left, right},
      ]) {
        final made = v(count + 1);
        final block = BasicBlock<WordOp>(
          const BlockId(0),
          [v(0)],
          [
            for (var i = 0; i < count; i++) (v(i + 1), LoadLanes(v(0), 16 * i)),
            (
              made,
              BinaryLanes(.aesKeyedRound, .word, v(left + 1), v(right + 1)),
            ),
            for (var i = 0; i < count; i++)
              if (!unread.contains(i))
                (v(count + 2 + i), StoreLanes(v(0), v(i + 1), 16 * i)),
            (v(2 * count + 2), StoreLanes(v(0), made, 16 * count)),
          ],
          Return(v(0)),
        );
        final f = LirFunction(Declaration(library: 'test', name: 'crowded'), [
          block,
        ]);
        final code = compileFunction(f, 'crowded', (d) => d.name).code;
        final view = ByteData.sublistView(code);
        final words = [
          for (var i = 0; i < code.length; i += 4) view.getUint32(i, .little),
        ];
        final at = words.indexWhere((w) => w & ~0x3ff == 0x4e284800);
        final result = words[at] & 31;
        expect(words[at + 1], 0x4e286800 | result << 5 | result);
        if (words[at] >> 5 & 31 >= 30 || result >= 30) spilled++;
        // Until something is read into its register, only the result is there.
        var isThere = true, stores = 0;
        for (final w in words.skip(at + 2)) {
          if (w & 31 != result) continue;
          if (w >> 22 == 0x3dc00000 >> 22) isThere = false;
          if (w >> 22 == 0x3d800000 >> 22 && isThere) stores++;
        }
        expect(stores, 1);
      }
    }
  }
  expect(spilled, greaterThan(0));
}

void _indexed() {
  const v = ValueId.new;
  final block = BasicBlock<WordOp>(
    const BlockId(0),
    [v(0), v(1)],
    [
      (v(2), ConstI64(-16)),
      (v(3), SubProductI64(v(0), v(1), v(2))),
      (v(4), LoadLanes(v(3))),
      (v(5), SubProductI64(v(0), v(1), v(2))),
      (v(6), StoreLanes(v(5), v(4))),
    ],
    Return(v(1)),
  );
  final f = LirFunction(Declaration(library: 'test', name: 'lanes'), [block]);
  final code = compileFunction(f, 'lanes', (d) => d.name).code;
  final words = ByteData.sublistView(code);
  // LDR and STR of a Q at [X0, X1, LSL #4].
  expect(words.getUint32(0, .little) & ~31, 0x3ce17800);
  expect(words.getUint32(4, .little) & ~31, 0x3ca17800);
}

void _shifts() {
  for (final (shift, width, opcode) in [
    (LaneShift.left, AccessWidth.half, 0x4f155400), // SHL
    (LaneShift.left, AccessWidth.word32, 0x4f255400),
    (LaneShift.right, AccessWidth.half, 0x6f1b0400), // USHR
    (LaneShift.right, AccessWidth.word32, 0x6f3b0400),
    (LaneShift.rightSigned, AccessWidth.half, 0x4f1b0400), // SSHR
    (LaneShift.rightSigned, AccessWidth.word32, 0x4f3b0400),
  ]) {
    const v = ValueId.new;
    final block = BasicBlock<WordOp>(
      const BlockId(0),
      [v(0)],
      [
        (v(1), ConstI64(5)),
        (v(2), LoadLanes(v(0))),
        (v(3), ShiftLanes(shift, v(2), v(1), width: width)),
        (v(4), StoreLanes(v(0), v(3))),
      ],
      Return(v(0)),
    );
    final f = LirFunction(Declaration(library: 'test', name: 'shift'), [block]);
    final code = compileFunction(f, 'shift', (d) => d.name).code;
    final words = ByteData.sublistView(code);
    // Apart from the two registers.
    expect(words.getUint32(4, .little) & ~0x3ff, opcode, reason: '$width');
  }
}

void _sums() {
  // UADDLP from bytes, from halves and from units.
  const all = [0x6e202800, 0x6e602800, 0x6ea02800];
  for (final (width, add) in [
    (AccessWidth.byte, all),
    (AccessWidth.half, all.skip(1)),
    (AccessWidth.word32, all.skip(2)),
  ]) {
    const v = ValueId.new;
    final block = BasicBlock<WordOp>(
      const BlockId(0),
      [v(0)],
      [
        (v(1), LoadLanes(v(0))),
        (v(2), SumHalves(v(1), width)),
        (v(3), LaneWord(v(2), 0)),
      ],
      Return(v(3)),
    );
    final f = LirFunction(Declaration(library: 'test', name: 'sum'), [block]);
    final code = compileFunction(f, 'sum', (d) => d.name).code;
    final words = ByteData.sublistView(code);
    expect(
      [
        for (var i = 0; i < code.length - 4; i += 4)
          words.getUint32(i, .little),
      ],
      [0x3dc00000, ...add, 0x4e083c00],
    );
  }
}

void _signs() {
  const v = ValueId.new;
  for (final (width, taken) in [
    // USHR, USRA, FMOV, UMOV, ORR
    (
      AccessWidth.word32,
      [0x6f21041e, 0x6f6117de, 0x1e2603c0, 0x0e143fd1, 0x2a110800],
    ),
    // USHR, FMOV, UMOV, ORR
    (AccessWidth.word, [0x6f41041e, 0x1e2603c0, 0x4e183fd1, 0x2a110400]),
  ]) {
    final block = BasicBlock<WordOp>(
      const BlockId(0),
      [v(0)],
      [(v(1), LoadLanes(v(0))), (v(2), LaneSigns(v(1), width))],
      Return(v(2)),
    );
    final f = LirFunction(Declaration(library: 'test', name: 'signs'), [block]);
    final code = compileFunction(f, 'signs', (d) => d.name).code;
    final words = ByteData.sublistView(code);
    expect(
      [
        for (var i = 0; i < code.length - 4; i += 4)
          words.getUint32(i, .little),
      ],
      [0x3dc00000, ...taken],
    );
  }
}

void _choices() {
  const v = ValueId.new;
  // The lanes are in V0, V1 and V2. What nothing reads later gives its
  // register to the result: the mask by BSL, the second arm by BIT and the
  // first one by BIF.
  for (final (again, choice) in [
    ([1, 2], 0x6e621c20),
    ([0, 1], 0x6ea01c22),
    ([0, 2], 0x6ee01c41),
  ]) {
    final block = BasicBlock<WordOp>(
      const BlockId(0),
      [v(0)],
      [
        for (final i in [0, 1, 2]) (v(i + 1), LoadLanes(v(0), 16 * i)),
        (v(4), SelectLanes(v(1), v(2), v(3))),
        (v(5), StoreLanes(v(0), v(4))),
        for (final (i, k) in again.indexed)
          (v(6 + i), StoreLanes(v(0), v(k + 1), 16 * i + 16)),
        (v(8), HighLanes(v(again.first + 1), 8)),
        (v(9), LaneWord(v(8), 0)),
      ],
      Return(v(9)),
    );
    final f = LirFunction(Declaration(library: 'test', name: 'choice'), [
      block,
    ]);
    final code = compileFunction(f, 'choice', (d) => d.name).code;
    final words = ByteData.sublistView(code);
    final all = [
      for (var i = 0; i < code.length; i += 4) words.getUint32(i, .little),
    ];
    expect(all, contains(choice));
    // EXT of the same lanes twice, by eight bytes.
    expect(all, contains(predicate<int>((w) => w & 0xffe0fc00 == 0x6e004000)));
  }
}

/// Lanes of units for each order, with so few and so many other values that
/// what it reads and writes is in registers and on the stack.
void _shuffles() {
  const v = ValueId.new;
  for (final count in [2, 8, 29, 30, 31, 40]) {
    for (final (left, right) in [(0, 1), (1, 0), (0, count - 1), (0, 0)]) {
      for (final unread in [
        <int>{},
        {left},
        {right},
        {left, right},
      ]) {
        for (var order = 0; order < 256; order++) {
          final block = BasicBlock<WordOp>(
            const BlockId(0),
            [v(0)],
            [
              for (var i = 0; i < count; i++)
                (v(i + 1), LoadLanes(v(0), 16 * i)),
              (v(count + 1), ShuffleLanes(v(left + 1), v(right + 1), order)),
              for (var i = 0; i < count; i++)
                if (!unread.contains(i))
                  (v(count + 2 + i), StoreLanes(v(0), v(i + 1), 16 * i)),
              (v(2 * count + 2), StoreLanes(v(0), v(count + 1), 16 * count)),
            ],
            Return(v(0)),
          );
          final f = LirFunction(Declaration(library: 'test', name: 'shuffle'), [
            block,
          ]);
          final code = compileFunction(f, 'shuffle', (d) => d.name).code;
          final memory = _run(ByteData.sublistView(code), count);
          for (var i = 0; i < count; i++) {
            expect(memory[i], [for (var k = 0; k < 4; k++) 4 * i + k]);
          }
          expect(memory[count], [
            for (var k = 0; k < 4; k++)
              4 * (k < 2 ? left : right) + (order >> 2 * k & 3),
          ]);
        }
      }
    }
  }
}

/// What the vectors at X0 are after [code], where each unit of the first
/// [count] has a number of its own.
List<List<int>> _run(ByteData code, int count) {
  final memory = [
    for (var i = 0; i <= count; i++) [for (var k = 0; k < 4; k++) 4 * i + k],
  ];
  final stack = <int, List<int>>{};
  final v = List.generate(32, (_) => [-1, -1, -1, -1]);
  for (var at = 0; at < code.lengthInBytes; at += 4) {
    final word = code.getUint32(at, .little);
    final d = word & 31, n = word >> 5 & 31, m = word >> 16 & 31;
    final both = [...v[n], ...v[m]];
    if (word & 0xff800000 == 0x3d800000) {
      final place = word >> 10 & 0xfff;
      if (word & 1 << 22 != 0) {
        v[d] = [...n == 0 ? memory[place] : stack[place]!];
      } else {
        n == 0 ? memory[place] = [...v[d]] : stack[place] = [...v[d]];
      }
    } else if (_orders[word & 0xffe0fc00] case final order?) {
      v[d] = [for (final i in order) both[i]];
    } else if (word & 0xffe0fc00 == 0x4ea01c00 && n == m) {
      v[d] = [...v[n]];
    } else if (word & 0xffe0fc00 == 0x4e000400) {
      v[d] = List.filled(4, v[n][word >> 19 & 3]);
    } else if (word & 0xffe08400 == 0x6e000400) {
      v[d][word >> 19 & 3] = v[n][word >> 13 & 3];
    }
  }
  return memory;
}

/// Which units of two vectors each instruction takes.
const _orders = {
  0x4e803800: [0, 4, 1, 5], // ZIP1
  0x4e807800: [2, 6, 3, 7], // ZIP2
  0x4e801800: [0, 2, 4, 6], // UZP1
  0x4e805800: [1, 3, 5, 7], // UZP2
  0x4e802800: [0, 4, 2, 6], // TRN1
  0x4e806800: [1, 5, 3, 7], // TRN2
  0x4ec03800: [0, 1, 4, 5], // ZIP1 of halves
  0x4ec07800: [2, 3, 6, 7], // ZIP2 of halves
  0x6e002000: [1, 2, 3, 4], // EXT
  0x6e004000: [2, 3, 4, 5],
  0x6e006000: [3, 4, 5, 6],
};
