import 'dart:typed_data';

import 'package:dartc_aarch64/assembler.dart' show arm64CompareExchange;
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

void _floatingTests() {
  test(
    'explicit fused products preserve the sign of the third term',
    _products,
  );
  test('binary64 loads pair in the floating register bank', _floatingPair);
  test('FMOV immediate requires the exact exponent and fraction', _immediate);
}

void main() {
  test('an indexed exclusive-or in memory preserves the other bits', _toggle);
  test(
    'an acquire needs the exact address, even for a discarded word',
    _acquire,
  );
  test('the System V thread pointer comes from TPIDR_EL0', _thread);
  test('an access of any width takes its index in a register', _indexed);
  _floatingTests();

  test(
    'atomic increments return the ticket on both ARM64 baselines',
    _exchange,
  );

  test('an indirect call protects the address from argument moves', _indirect);

  test('a live sign can choose the magnitude and decide the exit', _sign);
  test('a choice takes only its own increment', _increment);
  test('shifted operands preserve bit order and subtraction order', _shifts);
  test('a register multiply-add never overwrites a live product', _sum);
  test('only a single low mask can narrow a multiply-add', _maskedProduct);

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

  test('a mask and a shift select a bit field in one operation', _fields);

  test('a shifted sum may replace only a private product', _sums);
}

void _thread() {
  final id = ValueId(0);
  final fn = LirFunction(
    (library: 'test', name: 'thread'),
    [
      BasicBlock(const BlockId(0), [], [(id, ThreadPointer())], Return(id)),
    ],
  );
  expect(_words(fn), [0xd53bd040, 0xd65f03c0]);
}

void _toggle() {
  const v = ValueId.new;
  final words = _words(
    LirFunction(
      (library: 'test', name: 'toggle'),
      [
        BasicBlock(
          const BlockId(0),
          [v(0), v(1), v(2)],
          [
            (v(3), AddI64(v(0), v(1))),
            (v(4), LoadWord(v(3), .word)),
            (v(5), XorI64(v(4), v(2))),
            (v(6), StoreWord(v(3), v(5), .word)),
          ],
          Return(v(0)),
        ),
      ],
    ),
  );
  // LDR X16, [X0, X1] / EOR X16, X16, X2 / STR X16, [X0, X1].
  expect(words.take(3), [0xf8616810, 0xca020210, 0xf8216810]);
}

void _exchange() {
  const v = ValueId.new;
  final args = [v(0), v(1), v(2)];
  final fn = LirFunction(
    (library: 'test', name: 'exchange'),
    [
      BasicBlock(const BlockId(0), args, [
        (v(3), CallDirect(compareExchange, args)),
      ], Return(v(3))),
    ],
  );
  // CASAL x1, x2, [x0], MOV x0, x1, RET
  expect(_words(fn, lse: true), [0xc8e1fc02, 0xaa0103e0, 0xd65f03c0]);
  final call = compileFunction(fn, 'caller', (d) => d.name);
  expect(call.relocations.single.symbol, compareExchange.name);
  // The loop ends once the word differs or STLXR has stored.
  expect(_decode(arm64CompareExchange(compareExchange.name).code), [
    0xc85ffc03,
    0xeb01007f,
    0x54000061,
    0xc804fc02,
    0xb5ffff84,
    0xaa0303e0,
    0xd65f03c0,
  ]);

  final release = LirFunction(
    (library: 'test', name: 'release'),
    [
      BasicBlock(
        const BlockId(0),
        [v(0)],
        [(v(1), AcquireWord(v(0))), (v(2), ReleaseWord(v(0), v(1)))],
        Return(v(0)),
      ),
    ],
  );
  // LDAR x1, [x0], STLR x1, [x0], RET
  expect(_words(release), [0xc8dffc01, 0xc89ffc01, 0xd65f03c0]);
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

void _sum() {
  const v = ValueId.new;
  List<int> code({required bool keep}) => _words(
    LirFunction(
      (library: 'test', name: 'sum'),
      [
        BasicBlock(
          const BlockId(0),
          [v(0), v(1), v(2)],
          [
            (v(3), MulI64(v(0), v(1))),
            (v(4), AddI64(v(2), v(3))),
            if (keep) (v(5), AddI64(v(4), v(3))),
          ],
          Return(v(keep ? 5 : 4)),
        ),
      ],
    ),
  );
  expect(code(keep: false), [0x9b010800, 0xd65f03c0]); // MADD X0,X0,X1,X2
  expect(code(keep: true).first, 0x9b017c00); // MUL X0,X0,X1
}

void _maskedProduct() {
  const v = ValueId.new;
  List<int> code(int mask, {bool alsoWide = false}) => _words(
    LirFunction(
      (library: 'test', name: 'mix'),
      [
        BasicBlock(
          const BlockId(0),
          [v(0)],
          [
            (v(1), ConstI64(0x23456789)),
            (v(2), MulI64(v(0), v(1))),
            (v(3), ConstI64(0x10203040)),
            (v(4), AddI64(v(2), v(3))),
            (v(5), ConstI64(mask)),
            (v(6), AndI64(v(5), v(4))),
            if (alsoWide) (v(7), SubI64(v(4), v(6))),
          ],
          Return(v(alsoWide ? 7 : 6)),
        ),
      ],
    ),
  );
  // Each constant needs two instructions. The sum returns in W0 or
  // X0 depending on whether bit 32 can still reach an observer.
  expect(code(0xffffffff)[4], 0x1b104400);
  expect(code(1 << 32)[4], 0x9b104400);
  expect(code(0xffff, alsoWide: true)[4] >> 31, 1);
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

/// An increment joins a choice that uses it, and only that one.
void _increment() {
  const v = ValueId.new;
  int choices(ValueId yes, ValueId no, ValueId result) => _words(
    LirFunction(
      (library: 'test', name: 'increment'),
      [
        BasicBlock(
          const BlockId(0),
          [v(0), v(1), v(2)],
          [
            (v(3), ConstI64(1)),
            (v(4), AddI64(v(0), v(3))),
            (v(5), SelectI64(v(2), yes, no)),
            (v(6), AddI64(v(5), result)),
          ],
          Return(v(6)),
        ),
      ],
    ),
  ).where((w) => w & 0xffe00c00 == 0x9a800400).length;
  expect(choices(v(4), v(1), v(1)), 1);
  expect(choices(v(1), v(4), v(1)), 1);
  expect(choices(v(0), v(1), v(4)), 0);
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

void _acquire() {
  const v = ValueId.new;
  final words = _words(
    LirFunction(
      (library: 'test', name: 'read'),
      [
        BasicBlock(const BlockId(0), [], [
          (v(0), DataAddress('state')),
          (v(1), LoadAcquire32(v(0))),
          (v(2), LoadAcquire32(v(0))),
        ], Return(v(2))),
      ],
    ),
  );
  // LDAR Wt, [Xn] has no displacement. Relocate the ADD after ADRP.
  expect(words[1] & 0xffc00000, 0x91000000);
  expect(words.where((w) => w & 0xfffffc00 == 0x88dffc00), hasLength(2));
}

void _indexed() {
  const v = ValueId.new;
  final all = [v(0), v(1), v(2)];
  // LDR and STR of X0 plus X1, which counts accesses where bit 12 is set.
  for (final (width, scale, load, store) in [
    (AccessWidth.half, 2, 0x78617800, 0x78217802),
    (AccessWidth.word32, 1, 0xb8616800, 0xb8216802),
    (AccessWidth.word32, 4, 0xb8617800, 0xb8217802),
    (AccessWidth.word, 1, 0xf8616800, 0xf8216802),
  ]) {
    for (final (access, word) in [
      (LoadWord(v(4), width), load),
      (StoreWord(v(4), v(2), width), store),
    ]) {
      final definitions = [
        (v(3), ConstI64(-scale)),
        (
          v(4),
          scale == 1 ? AddI64(v(0), v(1)) : SubProductI64(v(0), v(1), v(3)),
        ),
        (v(5), access),
      ];
      final result = access is LoadWord ? v(5) : v(2);
      final block = BasicBlock(
        const BlockId(0),
        all,
        definitions,
        Return(result),
      );
      final f = LirFunction((library: 'test', name: 'at'), [block]);
      expect(_words(f).first, word);
    }
  }
}

void _floatingPair() {
  const v = ValueId.new;
  final f = LirFunction(
    (library: 'test', name: 'difference'),
    [
      BasicBlock(
        const BlockId(0),
        [v(0)],
        [
          (v(1), LoadWord(v(0), .word, 16)),
          (v(2), LoadWord(v(0), .word, 24)),
          (v(3), BinaryF64(.subtract, v(1), v(2))),
        ],
        Return(v(3)),
      ),
    ],
    signature: const CallSignature(returnsDouble: true),
  );
  // LDP D0,D1,[X0,#16] and FSUB D0,D0,D1.
  expect(_words(f).take(2), [0x6d410400, 0x1e613800]);
}

void _immediate() {
  const v = ValueId(0);
  List<int> load(int bits) => _words(
    LirFunction(
      (library: 'test', name: 'literal'),
      [
        BasicBlock(const BlockId(0), [], [(v, ConstI64(bits))], Return(v)),
      ],
      signature: const CallSignature(returnsDouble: true),
    ),
  );

  // The encodable range includes 1/8 and -31 but excludes 32.
  expect(load(0x3fc0000000000000), [0x1e681000, 0xd65f03c0]);
  expect(load(0xc03f000000000000), [0x1e77f000, 0xd65f03c0]);
  expect(load(0x4040000000000000).length, greaterThan(2));
  // LDR D0,#8 reads the constant behind the return.
  expect(load(0x3ff0000000000001), [0x5c000040, 0xd65f03c0, 1, 0x3ff00000]);
  expect(load(0), [0x9e6703e0, 0xd65f03c0]);
  expect(load(1 << 63).length, greaterThan(2));
}

void _products() {
  const v = ValueId.new;
  for (final mode in ProductMode.values) {
    final f = LirFunction(
      (library: 'test', name: mode.name),
      [
        BasicBlock(
          const BlockId(0),
          [v(0), v(1), v(2)],
          [(v(3), ProductF64(mode, v(0), v(1), v(2)))],
          Return(v(3)),
        ),
      ],
      signature: const CallSignature(doubles: {0, 1, 2}, returnsDouble: true),
    );
    // FMADD and FNMSUB D0,D0,D1,D2.
    expect(_words(f), [
      switch (mode) {
        .accumulate => 0x1f410800,
        .residual => 0x1f618800,
      },
      0xd65f03c0,
    ]);
  }
}

void _fields() {
  const v = ValueId.new;
  List<int> field(List<(ValueId, WordOp)> ops) => _words(
    LirFunction(
      (library: 'test', name: 'field'),
      [
        BasicBlock(const BlockId(0), [v(0)], ops, Return(ops.last.$1)),
      ],
    ),
  );
  // UBFX X0, X0, #47, #5.
  expect(
    field([
      (v(1), ConstI64(31)),
      (v(2), ShiftRightI64(v(0), 47)),
      (v(3), AndI64(v(2), v(1))),
    ]),
    [0xd36fcc00, 0xd65f03c0],
  );
  // A count uses its low six bits. UBFX X0, X0, #0, #1.
  expect(
    field([
      (v(1), ConstI64(-1)),
      (v(2), ShiftLeftI64(v(0), v(1))),
      (v(3), ShiftRightI64(v(2), 63)),
    ]),
    [0xd3400000, 0xd65f03c0],
  );
  // UBFX X0, X0, #52, #11.
  expect(
    field([
      (v(1), ConstI64(1)),
      (v(2), ShiftLeftI64(v(0), v(1))),
      (v(3), ShiftRightI64(v(2), 53)),
    ]),
    [0xd374f800, 0xd65f03c0],
  );
}

void _sums() {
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
  // MOV X16, #40 and MADD X0, X0, X16, X1.
  expect(instructions(40), [0xd2800510, 0x9b100400, 0xd65f03c0]);
  expect(instructions(31, keep: true), isNot(contains(0xcb000031)));
}
