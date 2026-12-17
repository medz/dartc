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
    expect(instructions(33).first, 0x8b001400); // ADD X0, X0, X0, LSL #5
    expect(instructions(31, keep: true), isNot(contains(0xcb000031)));
  });
}
