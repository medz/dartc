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
        LirFunction(
          (library: 'test', name: 'odd'),
          [
            BasicBlock(
              b(0),
              [v(0), v(1)],
              [(v(2), ConstI64(1 << bit)), (v(3), AndI64(v(0), v(2)))],
              Branch(v(3), Edge(b(1)), Edge(b(2))),
            ),
            BasicBlock(b(1), [], [], Return(v(0))),
            BasicBlock(b(2), [], [], Return(v(1))),
          ],
        ),
        'odd',
        (d) => d.name,
      ).code;
      final word = ByteData.sublistView(code).getUint32(0, .little);
      // TBZ or TBNZ on the bit of X0.
      expect(word & 0x7e00001f, 0x36000000);
      expect(word >> 31 << 5 | word >> 19 & 31, bit);
    }
  });
}
