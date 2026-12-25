import 'dart:typed_data';

import 'package:dartc_aarch64/dartc_aarch64.dart';
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:test/test.dart';

List<int> _words(LirFunction fn) {
  final code = compileFunction(fn, fn.declaration.name, (d) => d.name).code;
  final data = ByteData.sublistView(code);
  return [for (var i = 0; i < code.length; i += 4) data.getUint32(i, .little)];
}

void main() {
  test('a sum adds the carry of the one before', _carries);
  test('a product leaves the flags to the sum that carries', () {
    const v = ValueId.new;
    final words = _words(
      LirFunction(const Declaration(library: 'test', name: 'accumulate'), [
        BasicBlock(
          const BlockId(0),
          [v(0), v(1), v(2)],
          [
            (v(3), MulI64(v(0), v(1))),
            (v(4), AddI64(v(3), v(2))),
            (v(5), MultiplyHighI64(v(0), v(1))),
            (v(6), UnsignedLessI64(v(4), v(2))),
            (v(7), AddI64(v(5), v(6))),
            (v(8), StoreWord(v(0), v(4), .word)),
          ],
          Return(v(7)),
        ),
      ]),
    );
    // MUL, UMULH, ADDS and CINC, where MADD would keep the sum waiting.
    expect(words.take(4).map((w) => w & 0xffe0fc00), [
      0x9b007c00,
      0x9bc07c00,
      0xab000000,
      0x9a803400,
    ]);
  });
  test('the upper half of a product is UMULH, or SMULH with signs', () {
    const v = ValueId.new;
    for (final (signed, word) in [(false, 0x9bc17c00), (true, 0x9b417c00)]) {
      final words = _words(
        LirFunction(const Declaration(library: 'test', name: 'high'), [
          BasicBlock(
            const BlockId(0),
            [v(0), v(1)],
            [(v(2), MultiplyHighI64(v(0), v(1), signed: signed))],
            Return(v(2)),
          ),
        ]),
      );
      expect(words, [word, 0xd65f03c0]);
    }
  });
}

void _carries() {
  const v = ValueId.new;
  List<int> add({required bool sums, bool more = false}) => _words(
    LirFunction(Declaration(library: 'test', name: 'carry'), [
      BasicBlock(
        const BlockId(0),
        [v(0), v(1), v(2), v(7)],
        [
          if (sums) (v(3), AddI64(v(0), v(1))),
          (v(4), UnsignedLessI64(sums ? v(3) : v(0), v(1))),
          (v(5), AddI64(v(2), v(4))),
          if (more) (v(8), AddI64(v(7), v(5))),
          if (sums) (v(6), StoreWord(v(more ? 8 : 5), v(3), .word)),
        ],
        Return(v(more ? 8 : 5)),
      ),
    ]),
  );
  // CMP X0, X1 and CINC X0, X2, LO.
  expect(add(sums: false), [0xeb01001f, 0x9a822440, 0xd65f03c0]);
  // ADDS X0, X0, X1 and CINC X1, X2, HS.
  expect(add(sums: true).take(2), [0xab010000, 0x9a823441]);
  // ADDS X0, X0, X1 and ADC X1, X2, X3.
  expect(add(sums: true, more: true).take(2), [0xab010000, 0x9a030041]);
  // CMP X0, X1 and CINC X16, X2, LO and ADD X0, X16, X3.
  expect(add(sums: false, more: true).take(3), [
    0xeb01001f,
    0x9a822450,
    0x8b030200,
  ]);
}
