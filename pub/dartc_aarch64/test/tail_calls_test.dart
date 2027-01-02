import 'dart:typed_data';

import 'package:dartc_aarch64/dartc_aarch64.dart';
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:test/test.dart';

const _callee = Declaration(library: 'test', name: 'target');
const _caller = Declaration(library: 'test', name: 'caller');
const _v = ValueId.new;
const _b = BlockId.new;

int _callOpcode(LirFunction fn) {
  final fragment = compileFunction(fn, 'caller', (d) => d.name);
  final reloc = fragment.relocations.singleWhere((r) => r.symbol == 'target');
  return ByteData.sublistView(fragment.code).getUint32(reloc.offset, .little) &
      0xfc000000;
}

void main() {
  test('non-escaping StackSpace preserves direct tail call (B)', () {
    final fn = LirFunction(_caller, [
      BasicBlock(
        _b(0),
        [_v(0)],
        [
          (_v(1), StackSpace(16)),
          (_v(2), StoreWord(_v(1), _v(0), .word, 0)),
          (_v(3), LoadWord(_v(1), .word, 0)),
          (_v(4), CallDirect(_callee, [_v(3)])),
        ],
        Return(_v(4)),
      ),
    ]);
    // Unconditional B (imm26) has top 6 bits 0b000101 (0x14000000).
    expect(_callOpcode(fn), 0x14000000);
  });

  test('escaping StackSpace disables tail call (BL)', () {
    final fn = LirFunction(_caller, [
      BasicBlock(
        _b(0),
        [_v(0)],
        [
          (_v(1), StackSpace(16)),
          (_v(2), StoreWord(_v(1), _v(0), .word, 0)),
          (_v(3), CallDirect(_callee, [_v(1)])),
        ],
        Return(_v(3)),
      ),
    ]);
    // Unconditional BL (imm26) has top 6 bits 0b100101 (0x94000000).
    expect(_callOpcode(fn), 0x94000000);
  });

  test('storing StackSpace into itself or another disables tail call', () {
    final selfStore = LirFunction(_caller, [
      BasicBlock(_b(0), const [], [
        (_v(0), StackSpace(16)),
        (_v(1), StoreWord(_v(0), _v(0), .word, 0)),
        (_v(2), CallDirect(_callee, const [])),
      ], Return(_v(2))),
    ]);
    final crossStore = LirFunction(_caller, [
      BasicBlock(_b(0), const [], [
        (_v(0), StackSpace(16)),
        (_v(1), StackSpace(16)),
        (_v(2), StoreWord(_v(0), _v(1), .word, 0)),
        (_v(3), CallDirect(_callee, const [])),
      ], Return(_v(3))),
    ]);
    expect(_callOpcode(selfStore), 0x94000000);
    expect(_callOpcode(crossStore), 0x94000000);
  });
}
