import 'dart:typed_data';

import 'package:dartc_aarch64/dartc_aarch64.dart';
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:test/test.dart';

void main() {
  test('a branch tests a single bit without selecting it first', () {
    const v = ValueId.new, b = BlockId.new;
    for (final bit in [0, 40, 63]) {
      final code = compileFunction(
        LirFunction(Declaration(library: 'test', name: 'odd'), [
          BasicBlock(
            b(0),
            [v(0), v(1)],
            [(v(2), ConstI64(1 << bit)), (v(3), AndI64(v(0), v(2)))],
            Branch(v(3), Edge(b(1)), Edge(b(2))),
          ),
          BasicBlock(b(1), [], [], Return(v(0))),
          BasicBlock(b(2), [], [], Return(v(1))),
        ]),
        'odd',
        (d) => d.name,
      ).code;
      final word = ByteData.sublistView(code).getUint32(0, .little);
      // TBZ or TBNZ on the bit of X0.
      expect(word & 0x7e00001f, 0x36000000);
      expect(word >> 31 << 5 | word >> 19 & 31, bit);
    }
  });

  test('a branch tests the low half of a word without a mask', _half);

  test('choices by one comparison read the flags it left', _choices);

  test('an int becomes 2n+1 in two sums, and the first tells if it fits', _tag);

  test('tests that choose together take no branch', _joinedTests);

  test('a path without a call returns before the frame is built', () {
    const v = ValueId.new, b = BlockId.new;
    const other = Declaration(library: 'test', name: 'other');
    final fragment = compileFunction(
      LirFunction(Declaration(library: 'test', name: 'known'), [
        BasicBlock(
          b(0),
          [v(0)],
          [(v(1), LoadWord(v(0), .word))],
          Branch(v(1), Edge(b(2), [v(1)]), Edge(b(1))),
        ),
        BasicBlock(b(1), [], [
          (v(2), CallDirect(other, [v(0)], collects: true)),
          (v(3), StoreWord(v(0), v(2), .word)),
        ], Jump(Edge(b(2), [v(2)]))),
        BasicBlock(b(2), [v(4)], [], Return(v(4))),
      ], signature: const CallSignature(references: {0})),
      'known',
      (d) => d.name,
    );
    final data = ByteData.sublistView(fragment.code);
    final words = [
      for (var at = 0; at < fragment.code.length; at += 4)
        data.getUint32(at, .little),
    ];
    final call = fragment.relocations.single.offset;
    expect(words.indexOf(0xd65f03c0) * 4, lessThan(call));
    // ADD X29, SP, #n.
    final frame = words.indexWhere((w) => w & 0xffc003ff == 0x910003fd);
    expect(words.indexOf(0xd65f03c0), lessThan(frame));
    expect(fragment.safepoints.single.offset, call + 4);
    expect(fragment.exit, isNotNull);
  });
}

void _choices() {
  const v = ValueId.new;
  final code = compileFunction(
    LirFunction(Declaration(library: 'test', name: 'ordered'), [
      BasicBlock(
        const BlockId(0),
        [v(0), v(1)],
        [
          (v(2), SignedLessI64(v(0), v(1))),
          (v(3), SelectI64(v(2), v(0), v(1))),
          (v(4), SelectI64(v(2), v(1), v(0))),
          (v(5), SubI64(v(4), v(3))),
        ],
        Return(v(5)),
      ),
    ]),
    'ordered',
    (d) => d.name,
  ).code;
  final data = ByteData.sublistView(code);
  final compares = [
    for (var at = 0; at < code.length; at += 4)
      if (data.getUint32(at, .little) case final word
          when word & 0xff00001f == 0xeb00001f || // CMP of registers
              word & 0xff80001f == 0xf100001f) // and with a constant
        word,
  ];
  expect(compares, hasLength(1));
}

/// `value != 0 && (best == 0 || value > best) ? value : best`, of which the
/// last block has two parameters.
void _joinedTests() {
  const v = ValueId.new, b = BlockId.new;
  final code = compileFunction(
    LirFunction(Declaration(library: 'test', name: 'greater'), [
      BasicBlock(
        b(0),
        [v(0), v(1)],
        [],
        Branch(v(0), Edge(b(1)), Edge(b(4), [v(1), v(1)])),
      ),
      BasicBlock(b(1), [], [], Branch(v(1), Edge(b(2)), Edge(b(3)))),
      BasicBlock(b(2), [], [
        (v(2), SignedLessI64(v(1), v(0))),
      ], Branch(v(2), Edge(b(3)), Edge(b(4), [v(1), v(1)]))),
      BasicBlock(b(3), [], [
        (v(3), ConstI64(1)),
      ], Jump(Edge(b(4), [v(3), v(0)]))),
      BasicBlock(
        b(4),
        [v(4), v(5)],
        [(v(6), XorI64(v(4), v(5)))],
        Return(v(6)),
      ),
    ]),
    'greater',
    (d) => d.name,
  ).code;
  final data = ByteData.sublistView(code);
  final words = [
    for (var at = 0; at < code.length; at += 4) data.getUint32(at, .little),
  ];
  // CMP, CCMP of X1 and of X0 with zero, two choices, EOR and RET.
  expect(words, hasLength(7));
  expect(words.where((w) => w & 0xffe00c10 == 0xfa400800), hasLength(2));
}

void _tag() {
  const v = ValueId.new, b = BlockId.new;
  final code = compileFunction(
    LirFunction(Declaration(library: 'test', name: 'tagged'), [
      BasicBlock(
        b(0),
        [v(0), v(1)],
        [
          (v(2), AddI64(v(1), v(1))),
          (v(3), ConstI64(1)),
          (v(4), AddI64(v(2), v(3))),
          (v(5), ShiftRightI64(v(4), 1, signed: true)),
          (v(6), EqualI64(v(5), v(1))),
        ],
        Branch(v(6), Edge(b(1)), Edge(b(2))),
      ),
      BasicBlock(b(1), [], [], Return(v(4))),
      BasicBlock(b(2), [], [], Return(v(1))),
    ]),
    'tagged',
    (d) => d.name,
  ).code;
  final data = ByteData.sublistView(code);
  // ADDS X0, X1, X1 and ADD X0, X0, #1.
  expect(data.getUint32(0, .little), 0xab010020);
  expect(data.getUint32(4, .little), 0x91000400);
  // B.VC or B.VS.
  expect(data.getUint32(8, .little) & 0xff00001e, 0x54000006);
}

void _half() {
  const id = Declaration(library: 'test', name: 'half');
  const v = ValueId.new, b = BlockId.new;
  final code = compileFunction(
    LirFunction(id, [
      BasicBlock(
        b(0),
        [v(0), v(1)],
        [(v(2), ConstI64(0xffffffff)), (v(3), AndI64(v(0), v(2)))],
        Branch(v(3), Edge(b(1)), Edge(b(2))),
      ),
      BasicBlock(b(1), [], [], Return(v(0))),
      BasicBlock(b(2), [], [], Return(v(1))),
    ]),
    id.name,
    (d) => d.name,
  ).code;
  final word = ByteData.sublistView(code).getUint32(0, .little);
  // CBZ or CBNZ of W0.
  expect(word & 0xfe00001f, 0x34000000);
}
