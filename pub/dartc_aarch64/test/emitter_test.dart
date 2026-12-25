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

void main() {
  test('an indexed exclusive-or in memory preserves the other bits', _toggle);
  test(
    'an acquire needs the exact address, even for a discarded word',
    _acquire,
  );
  test('the System V thread pointer comes from TPIDR_EL0', _thread);
  test('an entry keeps the isolate it leaves where it is read', _isolateSwap);
  test('an access of any width takes its index in a register', _indexed);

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
      final fn = LirFunction(Declaration(library: 'test', name: 'pick'), [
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
      ]);
      // ANDS X1, X0, #63 or X1, then CSEL X0, XZR, X0, EQ.
      expect(_words(fn), [
        mask == null ? 0xea010001 : 0xf2401401,
        0x9a8003e0,
        0xd65f03c0,
      ]);
    }
  });

  test('a rotation of 32 bits leaves zeros above', () {
    const v = ValueId.new;
    final fn = LirFunction(Declaration(library: 'test', name: 'rotated'), [
      BasicBlock(
        const BlockId(0),
        [v(0)],
        [(v(1), RotateRightI32(v(0), 7))],
        Return(v(1)),
      ),
    ]);
    // ROR W0, W0, #7; RET.
    expect(_words(fn), [0x13801c00, 0xd65f03c0]);
  });

  test('logic turns the operand that it alone reads', _turnedOperands);

  test('a predicted hit falls through to the walk test', _walk);

  test('a mask and a shift select a bit field in one operation', _fields);

  test('a shifted sum may replace only a private product', _sums);
  test('an operation shifts the operand that it alone reads', _operands);
}

void _isolateSwap() {
  const v = ValueId.new;
  final fn = LirFunction(Declaration(library: 'test', name: 'entry'), [
    BasicBlock(
      const BlockId(0),
      [v(0)],
      [
        (v(1), SwapIsolate(v(0))),
        (v(2), SwapIsolate(v(1))),
        (v(3), ConstI64(0)),
      ],
      Return(v(3)),
    ),
  ]);
  final code = compileFunction(
    fn,
    'entry',
    (d) => d.name,
    isolated: {'words': 8},
  ).code;
  // MOV X17, X28; MOV X28, X0; MOV X0, X17; MOV X28, X0; MOV X0, #0; RET.
  // Nothing reads what the second swap takes out.
  expect(_decode(code), [
    0xaa1c03f1,
    0xaa0003fc,
    0xaa1103e0,
    0xaa0003fc,
    0xd2800000,
    0xd65f03c0,
  ]);
}

void _thread() {
  final id = ValueId(0);
  final fn = LirFunction(Declaration(library: 'test', name: 'thread'), [
    BasicBlock(const BlockId(0), [], [(id, ThreadPointer())], Return(id)),
  ]);
  expect(_words(fn), [0xd53bd040, 0xd65f03c0]);
}

void _toggle() {
  const v = ValueId.new;
  final words = _words(
    LirFunction(Declaration(library: 'test', name: 'toggle'), [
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
    ]),
  );
  // LDR X16, [X0, X1] / EOR X16, X16, X2 / STR X16, [X0, X1].
  expect(words.take(3), [0xf8616810, 0xca020210, 0xf8216810]);
}

void _exchange() {
  const v = ValueId.new;
  final args = [v(0), v(1), v(2)];
  final fn = LirFunction(Declaration(library: 'test', name: 'exchange'), [
    BasicBlock(const BlockId(0), args, [
      (v(3), CallDirect(compareExchange, args)),
    ], Return(v(3))),
  ]);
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

  final release = LirFunction(Declaration(library: 'test', name: 'release'), [
    BasicBlock(
      const BlockId(0),
      [v(0)],
      [(v(1), AcquireWord(v(0))), (v(2), ReleaseWord(v(0), v(1)))],
      Return(v(0)),
    ),
  ]);
  // LDAR x1, [x0], STLR x1, [x0], RET
  expect(_words(release), [0xc8dffc01, 0xc89ffc01, 0xd65f03c0]);
}

void _shifts() {
  const v = ValueId.new;
  List<int> code(List<(ValueId, WordOp)> defs) => _words(
    LirFunction(Declaration(library: 'test', name: 'shift'), [
      BasicBlock(const BlockId(0), [v(0), v(1)], defs, Return(defs.last.$1)),
    ]),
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
    LirFunction(Declaration(library: 'test', name: 'sum'), [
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
    ]),
  );
  expect(code(keep: false), [0x9b010800, 0xd65f03c0]); // MADD X0,X0,X1,X2
  expect(code(keep: true).first, 0x9b017c00); // MUL X0,X0,X1
}

void _maskedProduct() {
  const v = ValueId.new;
  List<int> code(int mask, {bool alsoWide = false}) => _words(
    LirFunction(Declaration(library: 'test', name: 'mix'), [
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
    ]),
  );
  // Each constant needs two instructions. The sum returns in W0 or
  // X0 depending on whether bit 32 can still reach an observer.
  expect(code(0xffffffff)[4], 0x1b104400);
  expect(code(1 << 32)[4], 0x9b104400);
  expect(code(0xffff, alsoWide: true)[4] >> 31, 1);
}

void _sign() {
  const v = ValueId.new, b = BlockId.new;
  final fn = LirFunction(Declaration(library: 'test', name: 'magnitude'), [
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
  ]);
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
    LirFunction(Declaration(library: 'test', name: 'increment'), [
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
    ]),
  ).where((w) => w & 0xffe00c00 == 0x9a800400).length;
  expect(choices(v(4), v(1), v(1)), 1);
  expect(choices(v(1), v(4), v(1)), 1);
  expect(choices(v(0), v(1), v(4)), 0);
}

/// The cold edge moves the loaded link where the cold block starts. Inline,
/// those moves would turn every predicted hit into a taken branch.
void _walk() {
  const b = BlockId.new, v = ValueId.new;
  final walk = LirFunction(Declaration(library: 'test', name: 'sum'), [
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
  ], signature: const CallSignature(references: {0}));
  final words = _words(walk);
  final test = words.indexWhere((w) => w & 0xff000000 == 0xb5000000);
  // B.NE to the cold block, then CBNZ back to the step.
  expect(words[test - 1] & 0xff00001f, 0x54000001);
}

void _indirect() {
  List<int> call(int address) {
    const v = ValueId.new;
    return _words(
      LirFunction(Declaration(library: 'test', name: 'apply'), [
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
      ]),
    );
  }

  // Nothing follows the call, so a jump takes its place: BR X1.
  expect(call(1), [0xd61f0020]);
  // MOV X8, X0 before MOV X0, X1, then BR X8.
  expect(call(0), [0xaa0003e8, 0xaa0103e0, 0xd61f0100]);
}

void _acquire() {
  const v = ValueId.new;
  final words = _words(
    LirFunction(Declaration(library: 'test', name: 'read'), [
      BasicBlock(const BlockId(0), [], [
        (v(0), DataAddress('state')),
        (v(1), LoadAcquire32(v(0))),
        (v(2), LoadAcquire32(v(0))),
      ], Return(v(2))),
    ]),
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
      final f = LirFunction(Declaration(library: 'test', name: 'at'), [block]);
      expect(_words(f).first, word);
    }
  }
}

void _fields() {
  const v = ValueId.new;
  List<int> field(List<(ValueId, WordOp)> ops) => _words(
    LirFunction(Declaration(library: 'test', name: 'field'), [
      BasicBlock(const BlockId(0), [v(0)], ops, Return(ops.last.$1)),
    ]),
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
  // UBFIZ X0, X0, #22, #10.
  expect(
    field([
      (v(1), ConstI64(54)),
      (v(2), ShiftLeftI64(v(0), v(1))),
      (v(3), ShiftRightI64(v(2), 32)),
    ]),
    [0xd36a2400, 0xd65f03c0],
  );
}

void _operands() {
  const v = ValueId.new;
  List<int> made(WordOp first, WordOp then, {bool keep = false}) => _words(
    LirFunction(Declaration(library: 'test', name: 'operand'), [
      BasicBlock(
        const BlockId(0),
        [v(0), v(1)],
        [
          (v(2), ConstI64(3)),
          (v(3), first),
          (v(4), then),
          if (keep) (v(5), OrI64(v(4), v(3))),
        ],
        Return(v(keep ? 5 : 4)),
      ),
    ]),
  );
  final left = ShiftLeftI64(v(0), v(2));
  final right = ShiftRightI64(v(0), 3, signed: true);
  final half = SignExtendI32(v(0));
  // Each reads X1 and then X0 shifted: EOR LSL #3, ORR ASR #3, ADD SXTW.
  expect(made(left, XorI64(v(3), v(1))).first, 0xca000c20);
  expect(made(right, OrI64(v(1), v(3))).first, 0xaa800c20);
  expect(made(half, AddI64(v(3), v(1))).first, 0x8b20c020);
  // CMP X1, X0, ASR #3 and CSET with the operands in the other order.
  expect(made(right, SignedLessI64(v(3), v(1))).take(2), [
    0xeb800c3f,
    0x9a9fd7e0,
  ]);
  // Logic cannot extend a half, and what another instruction reads stays.
  expect(made(half, XorI64(v(3), v(1))), hasLength(3));
  expect(made(left, XorI64(v(3), v(1)), keep: true), hasLength(4));
}

void _turnedOperands() {
  const v = ValueId.new;
  List<int> made(List<(ValueId, WordOp)> definitions) => _words(
    LirFunction(Declaration(library: 'test', name: 'turned'), [
      BasicBlock(
        const BlockId(0),
        [v(0), v(1)],
        definitions,
        Return(definitions.last.$1),
      ),
    ]),
  );
  // EOR X0, X1, X0, ROR #7, but no ADD does that.
  final turned = (v(2), RotateRightI64(v(0), 7));
  expect(made([turned, (v(3), XorI64(v(2), v(1)))]), [0xcac01c20, 0xd65f03c0]);
  expect(made([turned, (v(3), AddI64(v(2), v(1)))]), hasLength(3));
  // Low halves turn where the other operand is one that was turned as well:
  // ROR W1, W0, #2; EOR W1, W1, W0, ROR #13; EOR W0, W1, W0, ROR #22.
  final low = [
    (v(2), RotateRightI32(v(0), 2)),
    (v(3), RotateRightI32(v(0), 13)),
  ];
  expect(
    made([
      ...low,
      (v(4), XorI64(v(2), v(3))),
      (v(5), RotateRightI32(v(0), 22)),
      (v(6), XorI64(v(4), v(5))),
    ]),
    [0x13800801, 0x4ac03421, 0x4ac05820, 0xd65f03c0],
  );
  // The high half of X1 has to stay, and AND also sets flags.
  expect(made([low.last, (v(4), XorI64(v(1), v(3)))]), hasLength(3));
  expect(made([...low, (v(4), AndI64(v(2), v(3)))]), hasLength(4));
}

void _sums() {
  List<int> instructions(int n, {bool keep = false, bool shift = false}) {
    const id = Declaration(library: 'test', name: 'scale');
    const v = ValueId.new;
    final fn = LirFunction(id, [
      BasicBlock(
        const BlockId(0),
        [v(0), v(1)],
        [
          (v(2), ConstI64(n)),
          (v(3), shift ? ShiftLeftI64(v(0), v(2)) : MulI64(v(0), v(2))),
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
  expect(instructions(7, shift: true), instructions(128));
  expect(instructions(33).first, 0x8b001400); // ADD X0, X0, X0, LSL #5
  // MOV X16, #40 and MADD X0, X0, X16, X1.
  expect(instructions(40), [0xd2800510, 0x9b100400, 0xd65f03c0]);
  expect(instructions(31, keep: true), isNot(contains(0xcb000031)));
}
