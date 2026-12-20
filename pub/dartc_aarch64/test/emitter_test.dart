import 'dart:typed_data';

import 'package:dartc_aarch64/assembler.dart' show arm64Exchange;
import 'package:dartc_aarch64/dartc_aarch64.dart';
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:test/test.dart';

List<int> _words(LirFunction fn, {bool lse = false}) {
  final code = compileFunction(
    fn,
    fn.declaration.name,
    (d) => d.name,
    lse: lse,
  ).code;
  return _decode(code);
}

List<int> _decode(Uint8List code) {
  final data = ByteData.sublistView(code);
  return [for (var i = 0; i < code.length; i += 4) data.getUint32(i, .little)];
}

void main() {
  test('the System V thread pointer comes from TPIDR_EL0', () {
    final id = ValueId(0);
    final fn = LirFunction(
      (library: 'test', name: 'thread'),
      [
        BasicBlock(const BlockId(0), [], [(id, ThreadPointer())], Return(id)),
      ],
    );
    expect(_words(fn), [0xd53bd040, 0xd65f03c0]);
  });

  test(
    'word exchanges return the observed value on both ARM64 baselines',
    _exchange,
  );

  test('an indirect call protects the address from argument moves', _indirect);

  test('a live sign can choose the magnitude and decide the exit', _sign);
  test('shifted operands preserve bit order and subtraction order', _shifts);

  test('a select uses the zero register and the flags of an adjacent AND', () {
    const v = ValueId.new;
    for (final mask in [63, null]) {
      final fn = LirFunction(
        (library: 'test', name: 'pick'),
        [
          BasicBlock(
            const BlockId(0),
            [v(0), if (mask == null) v(1)],
            [
              if (mask != null) (v(1), ConstI64(mask)),
              (v(2), ConstI64(0)),
              (v(3), AndI64(v(0), v(1))),
              (v(4), EqualI64(v(3), v(2))),
              (v(5), SelectI64(v(4), v(2), v(0))),
            ],
            Return(v(5)),
          ),
        ],
      );
      // ANDS X1, X0, #63 or X1, then CSEL X0, XZR, X0, EQ.
      expect(_words(fn), [
        mask == null ? 0xea010001 : 0xf2401401,
        0x9a8003e0,
        0xd65f03c0,
      ]);
    }
  });

  test('a predicted hit falls through to the walk test', _walk);

  test('a shifted sum may replace only a private product', () {
    List<int> instructions(int factor, {bool keep = false}) {
      const id = (library: 'test', name: 'scale');
      const v = ValueId.new;
      final fn = LirFunction(id, [
        BasicBlock(
          const BlockId(0),
          [v(0), v(1)],
          [
            (v(2), ConstI64(factor)),
            (v(3), MulI64(v(0), v(2))),
            (v(4), AddI64(v(3), v(1))),
            if (keep) (v(5), SubI64(v(4), v(3))),
          ],
          Return(v(keep ? 5 : 4)),
        ),
      ]);
      return _words(fn);
    }

    // SUB X17, X1, X0 and ADD X0, X17, X0, LSL #5.
    expect(instructions(31), [0xcb000031, 0x8b001620, 0xd65f03c0]);
    expect(instructions(128), [0x8b001c20, 0xd65f03c0]); // ADD X0,X1,X0,LSL #7
    expect(instructions(33).first, 0x8b001400); // ADD X0, X0, X0, LSL #5
    expect(instructions(31, keep: true), isNot(contains(0xcb000031)));
  });
}

void _exchange() {
  LirFunction operation(Declaration op, int count) {
    final args = List.generate(count, ValueId.new);
    final result = ValueId(count);
    return LirFunction(
      (library: 'test', name: 'exchange'),
      [
        BasicBlock(const BlockId(0), args, [
          (result, CallDirect(op, args)),
        ], Return(result)),
      ],
    );
  }

  void check(Declaration op, List<int> lse, List<int> exclusive) {
    final conditional = op == compareExchangeWord;
    final fn = operation(op, conditional ? 3 : 2);
    expect(_words(fn, lse: true), lse);
    final call = compileFunction(fn, 'caller', (d) => d.name);
    expect(call.relocations.single.symbol, op.name);
    final service = arm64Exchange(
      op.name,
      capabilities: 'features',
      lseMask: 1 << 8,
      conditional: conditional,
    );
    // LDR x3, [x3], AND x3, x3, #256, CBZ x3 past the LSE return.
    expect(_decode(service.code).skip(2), [
      0xf9400063,
      0x92780063,
      conditional ? 0xb4000083 : 0xb4000063,
      ...lse,
      ...exclusive,
    ]);
  }

  check(
    compareExchangeWord,
    [0xc8e1fc02, 0xaa0103e0, 0xd65f03c0],
    [
      0xc85ffc03,
      0xeb01007f,
      0x54000081,
      0xc804fc02,
      0xb5ffff84,
      0x14000002,
      0xd5033f5f,
      0xaa0303e0,
      0xd65f03c0,
    ],
  );
  check(
    exchangeWord,
    [0xf8e18000, 0xd65f03c0],
    [0xc85ffc02, 0xc803fc01, 0xb5ffffc3, 0xaa0203e0, 0xd65f03c0],
  );
}

void _shifts() {
  const v = ValueId.new;
  List<int> code(List<(ValueId, WordOp)> defs) => _words(
    LirFunction(
      (library: 'test', name: 'shift'),
      [
        BasicBlock(const BlockId(0), [v(0), v(1)], defs, Return(defs.last.$1)),
      ],
    ),
  );

  // Bit 63 shifted right by the low six bits of X0.
  expect(
    code([
      (v(2), ConstI64(1)),
      (v(3), ConstI64(63)),
      (v(4), SubI64(v(3), v(0))),
      (v(5), ShiftLeftI64(v(2), v(4))),
    ]),
    [0xb24103f0, 0x9ac02600, 0xd65f03c0],
  );
  // The addend is rematerialized alongside the scale. X0 holds both
  // the input and the result of MADD.
  expect(
    code([
      (v(2), ConstI64(13)),
      (v(3), MulI64(v(0), v(2))),
      (v(4), ConstI64(9)),
      (v(5), AddI64(v(4), v(3))),
    ]),
    [0xd28001b0, 0xd2800131, 0x9b104400, 0xd65f03c0],
  );
  for (final reverse in [false, true]) {
    final words = code([
      (v(2), ConstI64(64)),
      (v(3), UnsignedDivideI64(v(0), v(2))),
      (v(4), reverse ? SubI64(v(3), v(1)) : SubI64(v(1), v(3))),
    ]);
    // Only the second operand of SUB can take LSR #6.
    expect(words, [
      if (reverse) ...[0xd346fc00, 0xcb010000] else 0xcb401820,
      0xd65f03c0,
    ]);
  }
}

void _sign() {
  const v = ValueId.new, b = BlockId.new;
  final fn = LirFunction(
    (library: 'test', name: 'magnitude'),
    [
      BasicBlock(
        b(0),
        [v(0)],
        [
          (v(1), ConstI64(0)),
          (v(2), SignedLessI64(v(0), v(1))),
          (v(3), SubI64(v(1), v(0))),
          (v(4), SelectI64(v(2), v(3), v(0))),
        ],
        Branch(v(2), Edge(b(1)), Edge(b(2))),
      ),
      BasicBlock(b(1), [], [], Return(v(4))),
      BasicBlock(b(2), [], [], Return(v(1))),
    ],
  );
  final words = _words(fn);
  // CSNEG with GE as the non-negated condition. The following test
  // branches on bit 63 of the original input, not on the magnitude.
  expect(words[1] & ~31, 0xda80a400);
  expect(words[1] & 31, isNot(0));
  expect(words[2] & 0xff00001f, 0xb6000000);
}

/// The cold edge moves the loaded link where the cold block starts. Inline,
/// those moves would turn every predicted hit into a taken branch.
void _walk() {
  const b = BlockId.new, v = ValueId.new;
  final walk = LirFunction(
    (library: 'test', name: 'sum'),
    [
      BasicBlock(
        b(0),
        [v(0)],
        [(v(1), ConstI64(0))],
        Jump(Edge(b(1), [v(0), v(1)])),
      ),
      BasicBlock(b(2), [], [
        (v(4), LoadWord(v(2), .word, 8)),
        (v(5), LoadReference(v(2), 16)),
        (v(6), AddI64(v(3), v(4))),
        (v(7), ConstI64(-24)),
        (v(8), AddI64(v(2), v(7))),
        (v(9), EqualI64(v(5), v(8))),
      ], Branch(v(9), Edge(b(1), [v(8), v(6)]), Edge(b(4), [v(5), v(6)]))),
      BasicBlock(b(1), [v(2), v(3)], [], Branch(v(2), Edge(b(2)), Edge(b(3)))),
      BasicBlock(b(3), [], [], Return(v(3))),
      BasicBlock(
        b(4),
        [v(10), v(11)],
        [],
        Jump(Edge(b(1), [v(10), v(11)])),
        cold: true,
      ),
    ],
    signature: const CallSignature(references: {0}),
  );
  final words = _words(walk);
  final test = words.indexWhere((w) => w & 0xff000000 == 0xb5000000);
  // B.NE to the cold block, then CBNZ back to the step.
  expect(words[test - 1] & 0xff00001f, 0x54000001);
}

void _indirect() {
  List<int> call(int address) {
    const v = ValueId.new;
    return _words(
      LirFunction(
        (library: 'test', name: 'apply'),
        [
          BasicBlock(
            const BlockId(0),
            [v(0), v(1)],
            [
              (
                v(2),
                CallAddress(v(address), [
                  v(1 - address),
                ], abi: const CallSignature()),
              ),
            ],
            Return(v(2)),
          ),
        ],
      ),
    );
  }

  expect(call(1), contains(0xd63f0020)); // BLR X1
  // MOV X8, X0 before MOV X0, X1, then BLR X8.
  expect(call(0), containsAllInOrder([0xaa0003e8, 0xaa0103e0, 0xd63f0100]));
}
