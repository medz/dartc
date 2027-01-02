import 'dart:typed_data';

import 'package:dartc_aarch64/dartc_aarch64.dart';
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:test/test.dart';

void main() {
  const callee = Declaration(library: 'test', name: 'target');
  const v = ValueId.new;
  const b = BlockId.new;

  int callWordFor(LirFunction fn) {
    final fragment = compileFunction(fn, 'caller', (d) => d.name);
    final reloc = fragment.relocations.singleWhere((r) => r.symbol == 'target');
    return ByteData.sublistView(fragment.code).getUint32(reloc.offset, .little);
  }

  test('non-escaping StackSpace preserves direct tail call (B)', () {
    final fn = LirFunction(const Declaration(library: 'test', name: 'caller'), [
      BasicBlock(
        b(0),
        [v(0)],
        [
          (v(1), StackSpace(16)),
          (v(2), StoreWord(v(1), v(0), .word, 0)),
          (v(3), LoadWord(v(1), .word, 0)),
          (v(4), CallDirect(callee, [v(3)])),
        ],
        Return(v(4)),
      ),
    ]);
    // Unconditional B (imm26) has top 6 bits 0b000101 (0x14000000).
    expect(callWordFor(fn) & 0xfc000000, 0x14000000);
  });

  test('escaping StackSpace disables tail call (BL)', () {
    final fn = LirFunction(const Declaration(library: 'test', name: 'caller'), [
      BasicBlock(
        b(0),
        [v(0)],
        [
          (v(1), StackSpace(16)),
          (v(2), StoreWord(v(1), v(0), .word, 0)),
          (v(3), CallDirect(callee, [v(1)])),
        ],
        Return(v(3)),
      ),
    ]);
    // Unconditional BL (imm26) has top 6 bits 0b100101 (0x94000000).
    expect(callWordFor(fn) & 0xfc000000, 0x94000000);
  });

  test('storing StackSpace address into itself disables tail call (BL)', () {
    final fn = LirFunction(const Declaration(library: 'test', name: 'caller'), [
      BasicBlock(b(0), const [], [
        (v(0), StackSpace(16)),
        (v(1), StoreWord(v(0), v(0), .word, 0)),
        (v(2), CallDirect(callee, const [])),
      ], Return(v(2))),
    ]);
    expect(callWordFor(fn) & 0xfc000000, 0x94000000);
  });
}
