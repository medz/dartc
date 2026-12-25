part of '../dartc_x86_64.dart';

/// Whether the processor has fused products: zero until a function asks, and
/// then one or two. Threads that ask together store the same answer.
const fusedState = 'dartc.fused';

/// The symbol of [fusedProbe].
const fusedProbeSymbol = 'dartc.fused.probe';

/// FMA instructions, named by the order in which they multiply the first two of
/// their operands and add or subtract the third.
enum _Fused(final int opcode) {
  first132(0x99),
  first213(0xa9),
  first231(0xb9),
}

extension on X64Assembler {
  void _compareToZero(Memory at, {required bool byte}) {
    final before = offset;
    _memory(byte ? 0x80 : 0x83, 7, at, wide: false, trailing: 1);
    _byte(0);
    _keep(before);
  }

  void _compareToWord(Memory at, int value, {bool narrow = true}) {
    final before = offset;
    _immediateAt(.cmp, at, value, narrow: narrow);
    _keep(before);
  }

  /// The three-byte VEX prefix for 0F38, 64-bit lanes and 0x66. It inverts all
  /// register bits.
  void _fused(_Fused op, bool subtracts, int d, int v, int rm, int index) {
    int high(int register) => ~register >> 3 & 1;
    _byte(0xc4);
    _byte(high(d) << 7 | high(index) << 6 | high(rm) << 5 | 2);
    _byte(0x80 | (~v & 15) << 3 | 1);
    _byte(op.opcode | (subtracts ? 2 : 0));
  }

  void fused(_Fused op, int d, int v, int m, {required bool subtracts}) {
    _fused(op, subtracts, d, v, m, 0);
    _byte(0xc0 | (d & 7) << 3 | m & 7);
  }

  void fusedAt(_Fused op, int d, int v, Memory m, {required bool subtracts}) {
    _fused(op, subtracts, d, v, m.base, m.index ?? 0);
    _address(d, m);
  }

  void jumpToIf(X64Condition condition, String symbol) {
    _byte(0x0f);
    _byte(0x80 | condition.bits);
    _symbol(.call32, symbol);
  }
}

extension on _Emitter {
  /// The instruction overwrites one of its operands and can read another from
  /// memory, so the order of them saves most copies and loads.
  void _product(int d, ProductF64 op) {
    var ProductF64(left: x, right: y, term: z) = op;
    bool isResult(ValueId v) =>
        alloc.constants[v] == null &&
        alloc.locations[v] == Location.inRegister(d);
    if (isResult(y) || _inMemory(x) != null && !isResult(x)) (x, y) = (y, x);
    if (!isResult(z) && !isResult(x)) {
      if (_inMemory(z) == null) {
        _into(d, z);
        return _fuse(.first231, op, d, x, y);
      }
      if (_inMemory(y) != null) (x, y) = (y, x);
      _into(d, x);
    } else if (isResult(z)) {
      return _fuse(.first231, op, d, x, y);
    }
    _inMemory(y) == null
        ? _fuse(.first213, op, d, y, z)
        : _fuse(.first132, op, d, z, y);
  }

  void _fuse(_Fused order, ProductF64 op, int d, ValueId v, ValueId last) {
    final subtracts = op.mode == .residual;
    final second = _read(v, _floatRight) - _xmm;
    void at(Memory place) =>
        a.fusedAt(order, d - _xmm, second, place, subtracts: subtracts);
    if (_inMemory(last) case final place?) return at(place);
    final register = alloc.locations[last]!.register;
    if (register < _xmm && d == _floatTemp) {
      // Both temporary registers are taken.
      a.push(register);
      at(const Memory(_sp));
      return a.lea(_sp, const Memory(_sp, offset: 8));
    }
    final third = _read(last, _floatTemp) - _xmm;
    a.fused(order, d - _xmm, second, third, subtracts: subtracts);
  }

  Memory? _inMemory(ValueId value) {
    if (alloc.constants[value] case final bits?) return _double(bits);
    final at = alloc.locations[value]!;
    return at.isRegister ? null : _slot(at);
  }
}

/// Goes to the code of a function that this processor runs best. Every call
/// takes the same one, so a result does not change while a program runs.
Fragment chooseProducts(
  String symbol, {
  required String fused,
  required String separate,
}) {
  final a = X64Assembler();
  final start = CodeLabel();
  a
    ..bind(start)
    .._compareToWord(const Memory.relative(fusedState), 1)
    ..jumpToIf(.above, fused)
    ..jumpToIf(.equal, separate)
    ..call(fusedProbeSymbol)
    ..jump(start);
  return Fragment.assembled(symbol, a.finish().text);
}

/// Writes [fusedState] and keeps every register.
Fragment fusedProbe() {
  const kept = [X64Assembler.rax, X64Assembler.rbx, X64Assembler.rcx];
  const state = X64Assembler.rdx;
  final a = X64Assembler(), no = CodeLabel(), end = CodeLabel();
  void answer(int value) {
    a
      ..constant(state, value)
      ..storeWidth(.word32, state, const .relative(fusedState));
  }

  a.push(state);
  kept.forEach(a.push);
  a.canUseWide(no: no, fused: true);
  answer(2);
  a
    ..jump(end)
    ..bind(no);
  answer(1);
  a.bind(end);
  kept.reversed.forEach(a.pop);
  a
    ..pop(state)
    ..ret();
  return Fragment.assembled(fusedProbeSymbol, a.finish().text);
}
