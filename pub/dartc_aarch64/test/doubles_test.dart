import 'dart:typed_data';

import 'package:dartc_aarch64/dartc_aarch64.dart';
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:test/test.dart';

List<int> _words(LirFunction function) {
  final code = compileFunction(
    function,
    function.declaration.name,
    (d) => d.name,
  ).code;
  final data = ByteData.sublistView(code);
  return [for (var i = 0; i < code.length; i += 4) data.getUint32(i, .little)];
}

void main() {
  test(
    'explicit fused products preserve the sign of the third term',
    _products,
  );
  test('binary64 loads pair in the floating register bank', _floatingPair);
  test('FMOV immediate requires the exact exponent and fraction', _immediate);
  test('a double changes its sign in its own register', _signOfDouble);
  test('one instruction rounds a double in any direction', _rounding);
}

void _rounding() {
  const v = ValueId.new;
  List<int> code(WordOp op, {required bool returnsDouble}) => _words(
    LirFunction(Declaration(library: 'test', name: 'round'), [
      BasicBlock(
        const BlockId(0),
        [v(0)],
        [(v(1), LoadWord(v(0), .word)), (v(2), op)],
        Return(v(2)),
      ),
    ], signature: CallSignature(returnsDouble: returnsDouble)),
  );

  // FRINTM, FRINTP, FRINTZ and FRINTA, and FCVTMS, FCVTPS, FCVTZS and FCVTAS.
  for (final (direction, toDouble, toInt) in [
    (Rounding.down, 0x1e654000, 0x9e700000),
    (Rounding.up, 0x1e64c000, 0x9e680000),
    (Rounding.towardZero, 0x1e65c000, 0x9e780000),
    (Rounding.nearest, 0x1e664000, 0x9e640000),
  ]) {
    expect(
      code(RoundF64(direction, v(1)), returnsDouble: true),
      contains(toDouble),
    );
    expect(
      code(F64ToSignedI64(direction, v(1)), returnsDouble: false),
      contains(toInt),
    );
  }
}

void _floatingPair() {
  const v = ValueId.new;
  final f = LirFunction(Declaration(library: 'test', name: 'difference'), [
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
  ], signature: const CallSignature(returnsDouble: true));
  // LDP D0,D1,[X0,#16] and FSUB D0,D0,D1.
  expect(_words(f).take(2), [0x6d410400, 0x1e613800]);
}

void _immediate() {
  const v = ValueId(0);
  List<int> load(int bits) => _words(
    LirFunction(Declaration(library: 'test', name: 'literal'), [
      BasicBlock(const BlockId(0), [], [(v, ConstI64(bits))], Return(v)),
    ], signature: const CallSignature(returnsDouble: true)),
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

/// The larger of -|x| and x, plus x.
void _signOfDouble() {
  const v = ValueId.new;
  final words = _words(
    LirFunction(Declaration(library: 'test', name: 'sign'), [
      BasicBlock(
        const BlockId(0),
        [v(0)],
        [
          (v(1), ConstI64(~(1 << 63))),
          (v(2), AndI64(v(0), v(1))),
          (v(3), ConstI64(1 << 63)),
          (v(4), AddI64(v(2), v(3))),
          (v(5), LessF64(v(4), v(0))),
          (v(6), SelectI64(v(5), v(0), v(4))),
          (v(7), BinaryF64(.add, v(6), v(0))),
        ],
        Return(v(7)),
      ),
    ], signature: const CallSignature(doubles: {0}, returnsDouble: true)),
  );
  // FABS D1,D0, FNEG D1,D1, then FCMP, FCSEL D1,D0,D1,MI and FADD D0,D1,D0.
  expect(words, [
    0x1e60c001,
    0x1e614021,
    0x1e602020,
    0x1e614c01,
    0x1e602820,
    0xd65f03c0,
  ]);
}

void _products() {
  const v = ValueId.new;
  for (final mode in ProductMode.values) {
    final f = LirFunction(Declaration(library: 'test', name: mode.name), [
      BasicBlock(
        const BlockId(0),
        [v(0), v(1), v(2)],
        [(v(3), ProductF64(mode, v(0), v(1), v(2)))],
        Return(v(3)),
      ),
    ], signature: const CallSignature(doubles: {0, 1, 2}, returnsDouble: true));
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
