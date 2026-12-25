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
