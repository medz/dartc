part of '../dartc_x86_64.dart';

extension on X64Assembler {
  /// LOCK XADD increments the counter and returns its old value in RAX.
  void _takeTicket(int base) {
    if (base == X64Assembler.rax) {
      mov(_tmp, base);
      base = _tmp;
    }
    constant(X64Assembler.rax, 1);
    _byte(0xf0);
    _memory(0x0fc1, X64Assembler.rax, Memory(base));
  }

  void _pause() {
    _byte(0xf3);
    _byte(0x90);
  }
}

extension on _Emitter {
  void _called(ValueId id, int r) {
    if (alloc.safepoints[id] case final live?) {
      _frame.safepoint(a.offset, live);
    }
    _write(id, r);
  }

  void _indirectCall(ValueId id, CallAddress site) {
    final signature = site.abi ?? const CallSignature();
    final (:target, :moves) = alloc.indirectMoves(site, _ax);
    _moveAll(moves);
    a.callRegister(target);
    _called(id, _result(signature));
    if (site.destination case final area?) {
      final offset = alloc.buffers[area]!;
      for (final (i, r) in alloc.registers.results(signature).indexed) {
        a.store(
          r >= _xmm ? r - _xmm : r,
          Memory(_sp, offset: offset + i * 8),
          float: r >= _xmm,
        );
      }
    }
  }
}
